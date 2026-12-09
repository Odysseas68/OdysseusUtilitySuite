"""Maintain OUS's bundled Retail flight durations from an OUS2 Flight Master export.

Generate reads a pasted UTF-8 export from tmp/ous-data/retail-flight-times/inputs/
and the repository's FlightData.lua. It leaves both intact and writes a Lua
candidate and JSON review report under that workspace's candidates/ directory.
The operator declares Retail provenance. The export cannot verify client, build,
locale, or mixed-client contents. Forever timings and perk adjustments are excluded.

Promote requires explicit approval and the reviewed candidate and baseline
SHA-256 hashes. It validates the candidate, verifies a unique backup under
backups/, and atomically replaces FlightData.lua in this development checkout.

Requires Python 3.9+ (standard library) and a Lua 5.1 compiler on PATH or supplied
via --luac. Run from the repository root, for example:

  python -B Tools/update_retail_flight_times.py generate --client retail --input tmp/ous-data/retail-flight-times/inputs/export.txt
  python -B Tools/update_retail_flight_times.py promote --candidate <candidate-path> --candidate-sha256 <hash> --baseline-sha256 <hash> --confirm-production
"""

import argparse
from collections import defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent.parent
PRODUCTION = ROOT / "FlightData.lua"
WORKSPACE = ROOT / "tmp" / "ous-data" / "retail-flight-times"
CANDIDATE_NAME = "FlightData.candidate.lua"
REPORT_NAME = "review.json"
IGNORED = re.compile(r"(?:[ \t\r\n]+|--(?!\[=*\[)[^\r\n]*)*")
TOKEN = re.compile(r'SFT_FlightData\b|"(?:[^"\\\x00-\x1f]|\\["\\])*"|[0-9]+|[][={},]')
CLIENT_HEADER = re.compile(r"^\s*--\s*(?:client(?:\s+(?:type|product))?|product|game(?:\s*type)?)\s*[:=]\s*(.+)$", re.I)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def safe_path(path):
    """Reject symlinks and reparse points along paths used by the tool."""
    path = Path(os.path.abspath(path))
    for component in (*reversed(path.parents), path):
        if component.is_symlink() or (
            component.exists() and getattr(component.lstat(), "st_file_attributes", 0)
            & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)
        ):
            raise ValueError(f"Link or reparse point is not allowed: {component}")
    return path


def local_path(path, directory):
    path = safe_path(path)
    if not path.is_relative_to(safe_path(directory)):
        raise ValueError(f"Path must be inside {directory}: {path}")
    return path


def parse_timings(data, *, wrapped):
    """Consume the entire supported Lua table or export fragment without executing it."""
    text = data.decode("utf-8-sig")
    offset = 0

    def peek():
        nonlocal offset
        offset = IGNORED.match(text, offset).end()
        return TOKEN.match(text, offset)

    def take(expected):
        nonlocal offset
        match = peek()
        if not match or not re.fullmatch(expected, match[0]):
            line = text.count("\n", 0, offset) + 1
            raise ValueError(f"Malformed or incomplete timing data at line {line}: expected {expected}")
        offset = match.end()
        return match[0]

    def key():
        take(r"\[")
        name = re.sub(r'\\(["\\])', r'\1', take(r'".*"')[1:-1])
        take(r"\]")
        take("=")
        if not name.strip():
            raise ValueError("Flight names must not be blank")
        return name

    def separator_or_end(end):
        match = peek()
        if match and match[0] == ",":
            take(",")
        elif (match[0] if match else None) != end or (not match and offset != len(text)):
            take(",")

    match = peek()
    has_wrapper = bool(match and match[0] == "SFT_FlightData")
    if wrapped or has_wrapper:
        take("SFT_FlightData")
        take("=")
        take(r"\{")
        end = "}"
    else:
        end = None

    routes = {}
    duplicates = 0
    while True:
        match = peek()
        if (match[0] if match else None) == end and (match or offset == len(text)):
            break
        start = key()
        take(r"\{")
        match = peek()
        while match and match[0] != "}":
            destination = key()
            duration = int(take("[0-9]+"))
            if duration > 2**53 - 1:
                raise ValueError(f"Duration exceeds Lua's exact integer range: {start} -> {destination}")
            route = (start, destination)
            if route in routes:
                if routes[route] != duration:
                    raise ValueError(f"Conflicting duplicate timing: {start} -> {destination}")
                duplicates += 1
            routes[route] = duration
            separator_or_end("}")
            match = peek()
        take(r"\}")
        separator_or_end(end)
    if end:
        take(r"\}")
    if peek() or offset != len(text) or not routes:
        raise ValueError("Timing data is empty or has unexpected trailing content")
    return routes, duplicates


def retail_provenance(data, client, build, locale):
    """Record operator declarations and reject conflicting client labels in comments."""
    if client != "retail":
        raise ValueError("Explicit Retail provenance is required. Forever exports are excluded.")
    for line in data.decode("utf-8-sig").splitlines():
        header = CLIENT_HEADER.match(line)
        if (header and header[1].strip().lower() not in ("retail", "mainline", "standard", "wow retail")) or re.match(
            r"^\s*--\s*exported (?:from|on)\s+(?:wow\s+|world of warcraft\s+)?(?:forever|camelot)\b", line, re.I
        ):
            raise ValueError("Export contains a non-Retail client declaration")
    return {
        "client": "Retail", "source": "operator-declared", "independently_verified": False,
        "build": build or "unknown", "locale": locale or "unknown",
        "mixed_client_detection": "unavailable in this export format",
    }


def short_name(name):
    return name.split(",", 1)[0].strip()


def merge_timings(baseline, updates):
    """Keep positive measured updates and normalize only unambiguous legacy matches."""
    merged = dict(baseline)
    for route, duration in updates.items():
        if duration or route not in merged:
            merged[route] = duration

    modern_starts = defaultdict(set)
    modern_routes = defaultdict(list)
    for start, destination in merged:
        if "," in start:
            modern_starts[short_name(start)].add(start)
            modern_routes[(short_name(start), short_name(destination))].append((start, destination))

    proposals = defaultdict(list)
    ambiguous = []
    for legacy, duration in sorted(merged.items()):
        start, destination = legacy
        if "," in start or not duration:
            continue
        key = (short_name(start), short_name(destination))
        targets = sorted(modern_routes[key])
        if not targets:
            continue
        if len(modern_starts[key[0]]) > 1 or len(targets) > 1:
            ambiguous.append({"legacy": legacy, "targets": targets, "reason": "multiple full-name matches"})
        else:
            proposals[targets[0]].append(legacy)

    transfers = []
    for target, sources in sorted(proposals.items()):
        if len(sources) > 1:
            ambiguous.append({"legacy_routes": sources, "target": target, "reason": "multiple legacy routes"})
            continue
        legacy = sources[0]
        if merged[target] == 0:
            merged[target] = merged[legacy]
            transfers.append({"from": legacy, "to": target, "seconds": merged[legacy]})
        del merged[legacy]
    return {route: duration for route, duration in merged.items() if duration}, ambiguous, transfers


def render_timings(routes):
    """Emit the existing name-keyed Lua schema in stable order."""
    def quote(name):
        return '"' + name.replace("\\", "\\\\").replace('"', '\\"') + '"'

    lines = ["SFT_FlightData = {"]
    previous = None
    for (start, destination), duration in sorted(routes.items()):
        if start != previous:
            if previous is not None:
                lines.append("    },")
            lines.append(f"    [{quote(start)}] = {{")
            previous = start
        lines.append(f"        [{quote(destination)}] = {duration},")
    return ("\n".join([*lines, "    },", "}", ""])).encode("utf-8")


def change_report(before, after):
    def row(route, **values):
        return {"start": route[0], "destination": route[1], **values}

    return {
        "added": [row(route, seconds=after[route]) for route in sorted(after.keys() - before.keys())],
        "updated": [row(route, before=before[route], after=after[route])
                    for route in sorted(before.keys() & after.keys()) if before[route] != after[route]],
        "removed": [row(route, seconds=before[route]) for route in sorted(before.keys() - after.keys())],
    }


def validate_lua(path, compiler):
    """Require Lua 5.1 syntax validation without executing the candidate."""
    if not compiler:
        raise ValueError("A Lua 5.1 compiler is required. Supply --luac.")
    version = subprocess.run([compiler, "-v"], capture_output=True, text=True, check=True)
    if not re.search(r"\bLua 5\.1(?:\.\d+)?\b", version.stdout + version.stderr):
        raise ValueError("The configured Lua compiler must be Lua 5.1")
    result = subprocess.run([compiler, "-p", str(path)], capture_output=True, text=True)
    if result.returncode:
        raise ValueError(f"Lua 5.1 syntax validation failed: {result.stderr.strip()}")


def verified_temp(directory, prefix, data):
    """Write unique, flushed temporary bytes and verify them before returning."""
    handle, filename = tempfile.mkstemp(dir=directory, prefix=prefix)
    path = Path(filename)
    try:
        with os.fdopen(handle, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if path.read_bytes() != data:
            raise ValueError("Written bytes failed verification")
    except BaseException:
        path.unlink()
        raise
    return path


def generate(args):
    input_path = local_path(args.input, WORKSPACE / "inputs")
    raw = input_path.read_bytes()
    provenance = retail_provenance(raw, args.client, args.build, args.locale)
    updates, duplicate_updates = parse_timings(raw, wrapped=False)
    baseline_bytes = safe_path(PRODUCTION).read_bytes()
    baseline, duplicate_baseline = parse_timings(baseline_bytes, wrapped=True)
    merged, ambiguous, transfers = merge_timings(baseline, updates)
    if not merged:
        raise ValueError("Refusing to generate an empty timing database")
    data = render_timings(merged)
    if parse_timings(data, wrapped=True) != (merged, 0):
        raise ValueError("Candidate round-trip validation failed")

    parent = safe_path(WORKSPACE / "candidates")
    parent.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(dir=parent, prefix="review-"))
    candidate = directory / CANDIDATE_NAME
    report_path = directory / REPORT_NAME
    report = {
        "provenance": provenance, "input": str(input_path), "input_sha256": sha256(raw),
        "baseline_sha256": sha256(baseline_bytes), "candidate_sha256": sha256(data),
        "duplicate_export_rows": duplicate_updates, "duplicate_baseline_rows": duplicate_baseline,
        "zero_duration_export_rows": sum(duration == 0 for duration in updates.values()),
        "timings_before": len(baseline), "timings_after": len(merged),
        "changes": change_report(baseline, merged), "ambiguous_short_names": ambiguous,
        "legacy_transfers": transfers,
    }
    try:
        candidate.write_bytes(data)
        if candidate.read_bytes() != data:
            raise ValueError("Candidate byte verification failed")
        validate_lua(candidate, args.luac)
        report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    except BaseException:
        report_path.unlink(missing_ok=True)
        candidate.unlink(missing_ok=True)
        directory.rmdir()
        raise
    print(f"Candidate: {candidate}\nReview: {report_path}")
    print(f"Candidate SHA-256: {report['candidate_sha256']}\nBaseline SHA-256: {report['baseline_sha256']}")


def promote(args):
    if not args.confirm_production:
        raise ValueError("Promotion requires explicit --confirm-production approval")
    candidate = local_path(args.candidate, WORKSPACE / "candidates")
    if candidate.name != CANDIDATE_NAME:
        raise ValueError(f"Expected a generated {CANDIDATE_NAME}")
    data = candidate.read_bytes()
    report = json.loads(safe_path(candidate.with_name(REPORT_NAME)).read_bytes())
    if report["provenance"]["client"] != "Retail" or (
        args.candidate_sha256 != sha256(data) or args.candidate_sha256 != report["candidate_sha256"]
        or args.baseline_sha256 != report["baseline_sha256"]
    ):
        raise ValueError("Reviewed hashes or Retail provenance do not match the candidate report")

    target = safe_path(PRODUCTION)
    lock = safe_path(WORKSPACE / "promotion.lock")
    with lock.open("xb"):
        pass
    try:
        baseline = target.read_bytes()
        if args.baseline_sha256 != sha256(baseline):
            raise ValueError("Production baseline changed since review")
        routes, duplicates = parse_timings(data, wrapped=True)
        if duplicates or not all(routes.values()):
            raise ValueError("Candidate contains duplicates or zero durations")
        temp = verified_temp(target.parent, ".FlightData-promotion-", data)
        try:
            validate_lua(temp, args.luac)
            backups = safe_path(WORKSPACE / "backups")
            backups.mkdir(parents=True, exist_ok=True)
            backup = verified_temp(backups, "FlightData.lua.bak-", baseline)
            if target.read_bytes() != baseline:
                raise ValueError("Production changed during promotion preparation")
            os.replace(temp, target)
        finally:
            temp.unlink(missing_ok=True)
    finally:
        lock.unlink()
    print(f"Promoted {candidate}\nVerified backup: {backup}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Review and promote Retail-only OUS flight timing updates.")
    commands = parser.add_subparsers(dest="command", required=True)
    generation = commands.add_parser("generate", help="Create a candidate and report without changing production")
    generation.add_argument("--input", type=Path, required=True, help="UTF-8 export under the ignored inputs/ directory")
    generation.add_argument("--client", choices=("retail",), required=True, help="Explicit declaration that all measurements are Retail")
    generation.add_argument("--build", help="Operator-declared client build, if known")
    generation.add_argument("--locale", help="Operator-declared export locale, if known")
    promotion = commands.add_parser("promote", help="Replace FlightData.lua using the approved candidate and baseline hashes")
    promotion.add_argument("--candidate", type=Path, required=True, help="Path to a generated Lua candidate next to its review.json")
    promotion.add_argument("--candidate-sha256", required=True, help="Reviewed candidate SHA-256")
    promotion.add_argument("--baseline-sha256", required=True, help="Reviewed production baseline SHA-256")
    promotion.add_argument("--confirm-production", action="store_true", help="Approve replacement of the development database")
    for command in (generation, promotion):
        command.add_argument("--luac", default=shutil.which("luac5.1") or shutil.which("luac"),
                             help="Path to the Lua 5.1 compiler if it is not on PATH")
    args = parser.parse_args(argv)
    try:
        action = generate if args.command == "generate" else promote
        action(args)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
