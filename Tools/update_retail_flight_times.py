"""Maintain OUS's bundled Retail flight durations from an OUS2 Flight Master export.

Generate reads a pasted UTF-8 export from tmp/ous-data/retail-flight-times/inputs/
and the repository's Data/FlightData.lua. It leaves both intact and writes a Lua
candidate and JSON review report under that workspace's candidates/ directory.
The operator declares Retail provenance. The export cannot verify client, build,
locale, or mixed-client contents. Forever timings and perk adjustments are excluded.

Promote requires explicit approval and the reviewed candidate and baseline
SHA-256 hashes. It validates the candidate, verifies a unique backup under
backups/, and atomically replaces Data/FlightData.lua in this development checkout.
Only after a verified replacement, keep the newest three checksum-named,
verified backups. A byte-identical candidate leaves the database and backups intact.
Both successful outcomes retire obsolete verified candidate pairs, preserving the
latest three, the selected candidate, and candidates still usable for a change.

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
PRODUCTION = ROOT / "Data" / "FlightData.lua"
WORKSPACE = ROOT / "tmp" / "ous-data" / "retail-flight-times"
CANDIDATE_NAME = "FlightData.candidate.lua"
REPORT_NAME = "review.json"
VERIFIED_BACKUP = re.compile(r"FlightData\.lua\.bak-sha256-([a-f0-9]{64})-[a-z0-9_]{8}")
BACKUP_LIMIT = 3
CANDIDATE_LIMIT = 3
CANDIDATE_DIRECTORY_NAME = re.compile(r"review-[a-z0-9_]{8}")
SHA256_TEXT = re.compile(r"[a-f0-9]{64}")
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

    transfers, replacements = [], []
    for target, sources in sorted(proposals.items()):
        if len(sources) > 1:
            ambiguous.append({"legacy_routes": sources, "target": target, "reason": "multiple legacy routes"})
            continue
        legacy = sources[0]
        if merged[target] == 0:
            merged[target] = merged[legacy]
            transfers.append({"from": legacy, "to": target, "seconds": merged[legacy]})
        else:
            replacements.append({
                "legacy_start": legacy[0], "legacy_destination": legacy[1], "legacy_seconds": merged[legacy],
                "replacement_start": target[0], "replacement_destination": target[1],
                "replacement_seconds": merged[target],
            })
        del merged[legacy]
    return {route: duration for route, duration in merged.items() if duration}, ambiguous, transfers, replacements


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
    merged, ambiguous, transfers, replacements = merge_timings(baseline, updates)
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
        "identical_to_baseline": data == baseline_bytes,
        "changes": change_report(baseline, merged), "ambiguous_short_names": ambiguous,
        "legacy_transfers": transfers, "legacy_replacements": replacements,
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
    if data == baseline_bytes:
        print("NO CHANGE: Candidate is byte-for-byte identical. No database replacement is necessary.")
    elif merged == baseline:
        print("WARNING: No timing changes, but the candidate bytes differ from the baseline.")


def prune_backups(new_backup):
    """Prune only recognized, checksum-verified regular files after a verified promotion."""
    try:
        directory = safe_path(WORKSPACE / "backups")
        backups = []
        for path in directory.iterdir():
            match = VERIFIED_BACKUP.fullmatch(path.name)
            if path == new_backup or not match:
                continue
            try:
                entry = safe_path(path)
                info = entry.lstat()
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or sha256(entry.read_bytes()) != match[1]:
                    print(f"WARNING: Backup retention skipped unverified file: {entry.name}", file=sys.stderr)
                    continue
                backups.append((info.st_mtime_ns, entry.name, entry, match[1]))
            except (OSError, ValueError) as error:
                print(f"WARNING: Backup retention skipped {path.name}: {error}", file=sys.stderr)
        backups.sort(reverse=True)
        for _, name, path, digest in backups[BACKUP_LIMIT - 1:]:
            try:
                entry = safe_path(path)
                info = entry.lstat()
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or sha256(entry.read_bytes()) != digest:
                    raise ValueError("File no longer matches a verified backup")
                entry.unlink()
                print(f"Removed old verified backup: {name}")
            except (OSError, ValueError) as error:
                print(f"WARNING: Backup retention could not remove {name}: {error}", file=sys.stderr)
    except (OSError, ValueError) as error:
        print(f"WARNING: Backup retention could not complete: {error}", file=sys.stderr)


def read_candidate_pair(directory):
    """Read only the two regular, unlinked files in a complete candidate directory."""
    directory = safe_path(directory)
    if not directory.is_dir() or {entry.name for entry in directory.iterdir()} != {CANDIDATE_NAME, REPORT_NAME}:
        raise ValueError("Unexpected candidate directory contents")
    files = {}
    for name in (CANDIDATE_NAME, REPORT_NAME):
        entry = safe_path(directory / name)
        info = entry.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError(f"Not a regular unlinked candidate file: {entry}")
        files[name] = entry.read_bytes()
    return files


def inspect_candidate(directory):
    """Qualify generated candidate metadata and data before considering deletion."""
    files = read_candidate_pair(directory)
    candidate = files[CANDIDATE_NAME]
    report = json.loads(files[REPORT_NAME])
    if not isinstance(report, dict):
        raise ValueError("Expected a candidate report object")

    for key in ("candidate_sha256", "baseline_sha256", "input_sha256"):
        if not isinstance(report.get(key), str) or not SHA256_TEXT.fullmatch(report[key]):
            raise ValueError(f"Invalid candidate report hash: {key}")
    provenance = report.get("provenance")
    if not isinstance(provenance, dict) or provenance.get("client") != "Retail" or provenance.get("source") != "operator-declared":
        raise ValueError("Unsupported candidate report provenance")
    changes = report.get("changes")
    if not isinstance(changes, dict) or any(not isinstance(changes.get(key), list) for key in ("added", "updated", "removed")):
        raise ValueError("Invalid candidate change lists")
    for key in ("legacy_transfers", "ambiguous_short_names"):
        if not isinstance(report.get(key), list):
            raise ValueError(f"Invalid candidate report list: {key}")
    if "legacy_replacements" in report and not isinstance(report["legacy_replacements"], list):
        raise ValueError("Invalid legacy replacement list")

    routes, duplicates = parse_timings(candidate, wrapped=True)
    before, after = report.get("timings_before"), report.get("timings_after")
    if (type(before) is not int or before < 1 or type(after) is not int or after != len(routes)
            or before + len(changes["added"]) - len(changes["removed"]) != after
            or duplicates or not all(routes.values()) or sha256(candidate) != report["candidate_sha256"]):
        raise ValueError("Candidate contents do not match the reviewed report")
    return (report["baseline_sha256"], report["candidate_sha256"], sha256(files[REPORT_NAME]))


def retire_candidate(directory, identity, current_hash):
    """Detach a verified pair together, then remove only its two known files."""
    root = safe_path(WORKSPACE / "candidates")
    directory = local_path(directory, root)
    if directory.parent != root or not CANDIDATE_DIRECTORY_NAME.fullmatch(directory.name):
        raise ValueError("Unexpected candidate directory path")

    files = read_candidate_pair(directory)
    if (sha256(files[CANDIDATE_NAME]), sha256(files[REPORT_NAME])) != identity[1:]:
        raise ValueError("Candidate changed during retention review")

    quarantine = safe_path(tempfile.mkdtemp(dir=root, prefix=".retired-"))
    detached = quarantine / directory.name
    removed = []
    try:
        directory.rename(detached)
        if read_candidate_pair(detached) != files:
            raise ValueError("Candidate changed while being detached")
        if sha256(safe_path(PRODUCTION).read_bytes()) != current_hash:
            raise ValueError("Current baseline changed during retention; preserving candidate")
        for name in files:
            safe_path(detached / name).unlink()
            removed.append(name)
        detached.rmdir()
    except (OSError, ValueError):
        if detached.exists():
            try:
                # Restore any file already removed so a failed cleanup leaves a complete pair.
                for name in removed:
                    entry = safe_path(detached / name)
                    with entry.open("xb") as stream:
                        stream.write(files[name])
                if safe_path(directory).exists():
                    raise ValueError("Original candidate directory name is in use")
                safe_path(detached).rename(directory)
            except (OSError, ValueError) as error:
                raise ValueError(f"Could not restore the retired candidate at {detached}: {error}") from error
        raise
    finally:
        if not detached.exists():
            quarantine.rmdir()


def prune_candidates(selected, current_hash):
    """Keep the newest verified candidates and any still useful for a changed promotion."""
    try:
        directory = safe_path(WORKSPACE / "candidates")
        verified, unverified = [], 0
        for path in directory.iterdir():
            if not CANDIDATE_DIRECTORY_NAME.fullmatch(path.name):
                unverified += 1
                continue
            try:
                identity = inspect_candidate(path)
                stamp = safe_path(path / REPORT_NAME).stat().st_mtime_ns
                verified.append((stamp, path.name, path, identity))
            except (OSError, ValueError):
                unverified += 1
        verified.sort(reverse=True)

        preserved = 0
        for _, name, path, identity in verified[CANDIDATE_LIMIT:]:
            baseline_hash, candidate_hash, _ = identity
            if path == selected.parent or (baseline_hash == current_hash and candidate_hash != current_hash):
                preserved += 1
                continue
            try:
                retire_candidate(path, identity, current_hash)
                print(f"Removed old verified candidate: {name}")
            except (OSError, ValueError) as error:
                print(f"WARNING: Candidate retention could not remove {name}: {error}", file=sys.stderr)
        if preserved:
            print(f"Kept {preserved} additional verified candidate(s): selected or still actionable.")
        if unverified:
            print(f"Left {unverified} unrecognized or unverified candidate entry(ies) untouched.")
    except (OSError, ValueError) as error:
        print(f"WARNING: Candidate retention could not complete: {error}", file=sys.stderr)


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
        if data == baseline:
            print("NO CHANGE: Reviewed candidate is byte-for-byte identical. Database and backups are unchanged.")
            prune_candidates(candidate, args.baseline_sha256)
            return
        routes, duplicates = parse_timings(data, wrapped=True)
        if duplicates or not all(routes.values()):
            raise ValueError("Candidate contains duplicates or zero durations")
        temp = verified_temp(target.parent, ".FlightData-promotion-", data)
        try:
            validate_lua(temp, args.luac)
            backups = safe_path(WORKSPACE / "backups")
            backups.mkdir(parents=True, exist_ok=True)
            backup = verified_temp(backups, f"FlightData.lua.bak-sha256-{args.baseline_sha256}-", baseline)
            if target.read_bytes() != baseline:
                raise ValueError("Production changed during promotion preparation")
            os.replace(temp, target)
        finally:
            temp.unlink(missing_ok=True)
        if target.read_bytes() != data:
            raise ValueError("Database replacement occurred, but final verification failed. Backup retention was skipped.")
        print(f"Promoted {candidate}\nVerified backup: {backup}")
        prune_backups(backup)
        prune_candidates(candidate, args.candidate_sha256)
    finally:
        lock.unlink()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Review and promote Retail-only OUS flight timing updates.")
    commands = parser.add_subparsers(dest="command", required=True)
    generation = commands.add_parser("generate", help="Create a candidate and report without changing production")
    generation.add_argument("--input", type=Path, required=True, help="UTF-8 export under the ignored inputs/ directory")
    generation.add_argument("--client", choices=("retail",), required=True, help="Explicit declaration that all measurements are Retail")
    generation.add_argument("--build", help="Operator-declared client build, if known")
    generation.add_argument("--locale", help="Operator-declared export locale, if known")
    promotion = commands.add_parser("promote", help="Replace Data/FlightData.lua using the approved candidate and baseline hashes")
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
