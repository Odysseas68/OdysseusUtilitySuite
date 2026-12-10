"""Build reviewed Retail taxi routes from UTF-8 TaxiNodes and TaxiPath CSVs.

Python 3.9+ and a Lua 5.1 compiler are required. Generate reads both CSVs
and Data/FlightRoutingDB.lua and writes only a new pair under the ignored
Retail taxi routes workspace. Promote requires the reviewed hashes and
explicit approval, validates the graph, and backs up before atomic replacement.
Client and export provenance are operator declarations.

Usage: python -B Tools/build_retail_taxi_routes.py generate --client retail
See --help and promote --help for options.
"""
import argparse
import csv
from datetime import date, datetime
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

SCRIPT_DIR = Path(__file__).resolve().parent
ROOT = SCRIPT_DIR.parent
NODE_CSV = Path(r"D:\Wow.export.data\TaxiNodes.csv")
PATH_CSV = Path(r"D:\Wow.export.data\TaxiPath.csv")
PRODUCTION_LUA = ROOT / "Data" / "FlightRoutingDB.lua"
WORKSPACE = ROOT / "tmp" / "ous-data" / "retail-taxi-routes"
CANDIDATE_NAME = "FlightRoutingDB.candidate.lua"
HISTORICAL_CANDIDATE_NAME = "Odysseus_RoutingDB.candidate.lua"
REPORT_NAME = "review.json"
CANDIDATE_DIRECTORY_NAME = re.compile(r"review-[a-z0-9_]{8}")
VERIFIED_BACKUP = re.compile(r"FlightRoutingDB\.lua\.bak-sha256-([a-f0-9]{64})-[a-z0-9_]{8}")
SHA256_TEXT = re.compile(r"[a-f0-9]{64}")
BACKUP_LIMIT = 3
CANDIDATE_LIMIT = 3
REVIEW_SCHEMA = "ous-retail-taxi-routes-v1"
LUAC = Path(r"C:\Tools\Lua51\luac5.1.exe")
# Keep established Labyrinth chamber labels distinct without changing node selection.
LABYRINTH_FULL_NAME_IDS = frozenset({
    3300, 3301, 3304, 3305, 3306, 3307, 3308, 3309, 3310, 3311,
    3312, 3313, 3314, 3315, 3316, 3317, 3318, 3319, 3329,
})
PATCH_REGEX = re.compile(r'\b\d{2}\.\d\b')
INVALID_KEYWORDS = (
    "QUEST", "QA ", " QA", "TEST", "SCENARIO",
    "INTRO FLIGHT", "DEBUG", "UNUSED", "BAT RIDE",
    "TELEPORT", "BASE", "TOP", "INTERNAL", "DEV ONLY"
)


class ValidationError(ValueError):
    """A failed gate must never authorize a production write."""


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def safe_path(path):
    """Reject aliases and reparse points before reading or replacing files."""
    path = Path(os.path.abspath(path))
    for item in [*reversed(path.parents), path]:
        try:
            info = item.lstat()
        except FileNotFoundError:
            continue
        if (stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) &
                getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)):
            raise ValidationError(f"Symlink/reparse point not allowed: {item}")
    return path


def integer(value, label, minimum=1):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]+", value):
        raise ValidationError(f"{label}: expected an integer, got {value!r}")
    number = int(value)
    if not minimum <= number <= 2**53 - 1:
        raise ValidationError(f"{label}: outside the Lua-exact nonnegative integer range")
    return number


def read_csv(path, required):
    """Accept only unambiguous exact headers, well-shaped rows and UTF-8 data."""
    path = safe_path(path)
    with path.open("rb") as stream:
        raw = stream.read()
        modified = os.fstat(stream.fileno()).st_mtime
    text = raw.decode("utf-8-sig")
    matches = []
    for delimiter in (";", ",", "\t"):
        try:
            header = next(csv.reader(io.StringIO(text, newline=""), delimiter=delimiter, strict=True), [])
        except csv.Error:
            continue
        if set(required) <= set(header):
            matches.append((delimiter, header))
    if len(matches) != 1:
        raise ValidationError(f"{path}: missing/ambiguous required columns {required}")
    delimiter, header = matches[0]
    if len(set(header)) != len(header) or any(not name for name in header):
        raise ValidationError(f"{path}: duplicate or empty column names")
    reader = csv.DictReader(io.StringIO(text, newline=""), delimiter=delimiter, strict=True)
    rows = list(reader)
    if not rows:
        raise ValidationError(f"{path}: empty/header-only input")
    for line, row in enumerate(rows, 2):
        if None in row or any(value is None for value in row.values()):
            raise ValidationError(f"{path}:{line}: wrong field count")
    return rows, {"path": str(path), "sha256": sha256(raw), "headers": header,
                  "delimiter": repr(delimiter), "encoding": "UTF-8" + (" with BOM" if raw.startswith(b"\xef\xbb\xbf") else ""),
                  "rows": len(rows), "bytes": len(raw),
                  "filesystem_modified": datetime.fromtimestamp(modified).astimezone().isoformat()}


def clean_node_name(raw_name):
    return raw_name.split(',')[0].strip()


def is_valid_node(name):
    upper_name = name.upper()
    return not PATCH_REGEX.search(upper_name) and not any(k in upper_name for k in INVALID_KEYWORDS)


def parse_inputs(nodes_path, paths_path):
    """Preserve old selection semantics while making rejected data explicit."""
    rows, node_info = read_csv(nodes_path, ("ID", "Name_lang"))
    nodes, raw_nodes, filtered = {}, {}, []
    duplicate_nodes = 0
    for line, row in enumerate(rows, 2):
        nid = integer(row["ID"], f"node row {line} ID")
        if not row["Name_lang"] or not clean_node_name(row["Name_lang"]):
            raise ValidationError(f"node {nid}: missing/blank name")
        if nid in raw_nodes:
            if raw_nodes[nid] != row:
                raise ValidationError(f"conflicting node ID {nid}")
            duplicate_nodes += 1
            continue
        raw_nodes[nid] = row
        name = clean_node_name(row["Name_lang"])
        if is_valid_node(name):
            nodes[nid] = row["Name_lang"].strip() if nid in LABYRINTH_FULL_NAME_IDS else name
        else:
            filtered.append({"id": nid, "name": name})
    if not nodes:
        raise ValidationError("No nodes survived the unchanged filters")
    rows, path_info = read_csv(paths_path, ("ID", "FromTaxiNode", "ToTaxiNode", "Cost"))
    paths, all_edges, routes = {}, {}, {}
    duplicates = duplicate_edges = accepted_duplicates = 0
    zero_rows, filtered_rows = [], 0
    for line, row in enumerate(rows, 2):
        pid = integer(row["ID"], f"path row {line} ID")
        source = integer(row["FromTaxiNode"], f"path {pid} source", 0)
        target = integer(row["ToTaxiNode"], f"path {pid} target", 0)
        cost = integer(row["Cost"], f"path {pid} cost", 0)
        if pid in paths:
            if paths[pid] != row:
                raise ValidationError(f"conflicting path ID {pid}")
            duplicates += 1
            continue
        paths[pid] = row
        # Zero endpoints were already excluded by old node membership; never invent node 0.
        if source == 0 or target == 0:
            zero_rows.append(pid)
            continue
        if source not in raw_nodes or target not in raw_nodes:
            raise ValidationError(f"path {pid}: missing positive endpoint {source}->{target}")
        edge = (source, target)
        if edge in all_edges:
            if all_edges[edge] != cost:
                raise ValidationError(f"conflicting edge cost {source}->{target}")
            duplicate_edges += 1
        all_edges[edge] = cost
        if source not in nodes or target not in nodes:
            filtered_rows += 1
            continue
        if edge in routes:
            accepted_duplicates += 1
        routes[edge] = cost
    if not routes:
        raise ValidationError("No directed edges survived validation/filtering")
    info = {"nodes_input": node_info, "paths_input": path_info,
            "identical_node_duplicates": duplicate_nodes, "identical_path_id_duplicates": duplicates,
            "identical_directed_edge_duplicates": duplicate_edges,
            "identical_accepted_edge_duplicates": accepted_duplicates,
            "zero_endpoint_path_ids": zero_rows, "filtered_endpoint_rows": filtered_rows,
            "filtered_nodes": filtered}
    return nodes, routes, info


def lua_quote(value):
    """Escape UTF-8 text without Lua decimal escapes absorbing following digits."""
    result = []
    for char in value:
        code = ord(char)
        if char in ('\\', '"'):
            result.append('\\' + char)
        elif code < 32 or code == 127:
            result.append('\\' + f"{code:03d}")
        else:
            result.append(char)
    return '"' + ''.join(result) + '"'


def lua_unquote(value):
    """Decode only the Lua 5.1 escapes accepted by this database grammar."""
    output, i = [], 1
    while i < len(value) - 1:
        char = value[i]
        if char != "\\":
            if ord(char) < 32 or char == '"':
                raise ValidationError("Unescaped control/quote in Lua name")
            output.append(char)
            i += 1
            continue
        i += 1
        if i >= len(value) - 1:
            raise ValidationError("Unfinished Lua escape")
        char = value[i]
        if char.isdigit() and char.isascii():
            match = re.match(r"[0-9]{1,3}", value[i:])
            code = int(match[0])
            if code > 255:
                raise ValidationError("Invalid Lua decimal escape")
            output.append(chr(code))
            i += len(match[0])
        elif char in '\\\"abfnrtv':
            output.append(dict(zip('abfnrtv', '\a\b\f\n\r\t\v')).get(char, char))
            i += 1
        else:
            raise ValidationError(f"Unsupported Lua escape: {char}")
    return ''.join(output)


def validate_graph(nodes, routes):
    if not nodes or not routes:
        raise ValidationError("Empty database is not a valid candidate")
    if any(type(nid) is not int or nid <= 0 or not isinstance(name, str) or not name
           for nid, name in nodes.items()):
        raise ValidationError("Invalid node table")
    if any(a not in nodes or b not in nodes or type(cost) is not int or cost < 0
           for (a, b), cost in routes.items()):
        raise ValidationError("Invalid directed edge table")


def parse_lua(data):
    """Parse the two-table schema without executing untrusted Lua code."""
    nodes, routes, state, source = {}, {}, "namespace", None
    seen_sources = set()
    for line in data.decode("utf-8-sig").split("\n"):
        line = line.strip()
        if re.search(r"--\[=*\[", line):
            raise ValidationError("Long Lua comments are not supported by the database grammar")
        if not line or line.startswith("--"):
            continue
        if state == "namespace" and re.fullmatch(r"local (?:_|addonName), OUS = \.\.\.", line):
            state = "nodes_open"
        elif state == "nodes_open" and line == "OUS.TaxiNodes = {":
            state = "nodes"
        elif state == "nodes":
            if line == "}":
                state = "routes_open"
                continue
            match = re.fullmatch(r'\[([0-9]+)\] = ("(?:[^"\\]|\\.)*"),', line)
            if not match:
                raise ValidationError(f"Invalid node Lua: {line}")
            nid = integer(match[1], "Lua node ID")
            if nid in nodes:
                raise ValidationError(f"Duplicate Lua node {nid}")
            nodes[nid] = lua_unquote(match[2])
        elif state == "routes_open" and line == "OUS.TaxiRoutes = {":
            state = "routes"
        elif state == "routes" and line == "}":
            state = "done"
        elif state == "routes" and re.fullmatch(r"\[[0-9]+\] = \{", line):
            source = integer(re.search(r"[0-9]+", line)[0], "Lua source")
            if source in seen_sources or source not in nodes:
                raise ValidationError(f"Duplicate/missing Lua source node {source}")
            seen_sources.add(source)
            state = "edges"
        elif state == "edges" and line == "},":
            state = "routes"
        elif state == "edges":
            match = re.fullmatch(r"\[([0-9]+)\] = \{ cost = ([0-9]+) \},", line)
            if not match:
                raise ValidationError(f"Invalid edge Lua: {line}")
            target, cost = integer(match[1], "Lua target"), integer(match[2], "Lua cost", 0)
            if (source, target) in routes:
                raise ValidationError(f"Duplicate Lua edge {source}->{target}")
            routes[source, target] = cost
        else:
            raise ValidationError(f"Unexpected Lua content: {line}")
    if state != "done":
        raise ValidationError("Incomplete Lua database")
    validate_graph(nodes, routes)
    return nodes, routes


def render_lua(nodes, routes, stamp):
    validate_graph(nodes, routes)
    if not re.fullmatch(r"\d{4}\.\d{2}\.\d{2}", stamp):
        raise ValidationError("Header date must be YYYY.MM.DD")
    date.fromisoformat(stamp.replace(".", "-"))
    lines = ["-- Addon   : OdysseusUtilitySuite", "-- File    : FlightRoutingDB.lua",
             "-- Version : " + stamp, "-- Desc    : Taxi node names and route database",
             "-- ================================================", "local addonName, OUS = ...", "",
             "OUS.TaxiNodes = {"]
    lines += [f"    [{nid}] = {lua_quote(nodes[nid])}," for nid in sorted(nodes)]
    lines += ["}", "", "OUS.TaxiRoutes = {"]
    current = None
    for (source, target), cost in sorted(routes.items()):
        if source != current:
            if current is not None:
                lines.append("    },")
            lines.append(f"    [{source}] = {{")
            current = source
        lines.append(f"        [{target}] = {{ cost = {cost} }},")
    lines += ["    },", "}", ""]
    data = "\n".join(lines).encode("utf-8")
    if parse_lua(data) != (nodes, routes):
        raise ValidationError("Lua serialization round-trip failed")
    return data


def changes(old, new):
    """Make all destructive or modifying changes reviewable, not just counts."""
    a, ae = old
    b, be = new
    return {
        "added_nodes": [{"id": i, "name": b[i]} for i in sorted(b.keys() - a.keys())],
        "removed_nodes": [{"id": i, "name": a[i]} for i in sorted(a.keys() - b.keys())],
        "changed_names": [{"id": i, "old": a[i], "new": b[i]} for i in sorted(a.keys() & b.keys()) if a[i] != b[i]],
        "added_edges": [{"from": x, "to": y, "cost": be[x, y]} for x, y in sorted(be.keys() - ae.keys())],
        "removed_edges": [{"from": x, "to": y, "cost": ae[x, y]} for x, y in sorted(ae.keys() - be.keys())],
        "changed_costs": [{"from": x, "to": y, "old": ae[x, y], "new": be[x, y]} for x, y in sorted(ae.keys() & be.keys()) if ae[x, y] != be[x, y]],
    }


def validate_temp(path, data, compiler):
    if path.read_bytes() != data:
        raise ValidationError("Temporary file verification failed")
    parse_lua(data)
    version = subprocess.run([str(compiler), "-v"], capture_output=True, text=True, check=True)
    if not re.search(r"\bLua 5\.1(?:\.\d+)?\b", version.stdout + version.stderr):
        raise ValidationError("The configured Lua compiler must be Lua 5.1")
    result = subprocess.run([str(compiler), "-p", str(path)], capture_output=True, text=True)
    if result.returncode:
        raise ValidationError("Lua 5.1 syntax failed: " + result.stderr.strip())


def atomic_write(path, data, validator=None):
    """Validate closed temporary bytes before same-directory atomic replacement."""
    path = safe_path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temp = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    temp = Path(temp)
    try:
        with os.fdopen(handle, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if validator:
            validator(temp, data)
        elif temp.read_bytes() != data:
            raise ValidationError("Temporary file verification failed")
        os.replace(temp, path)
    finally:
        if temp.exists():
            temp.unlink()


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


def read_candidate_pair(directory, candidate_name=CANDIDATE_NAME):
    """Read only the two regular, unlinked files in a complete candidate directory."""
    directory = safe_path(directory)
    if not directory.is_dir() or {entry.name for entry in directory.iterdir()} != {candidate_name, REPORT_NAME}:
        raise ValueError("Unexpected candidate directory contents")
    files = {}
    for name in (candidate_name, REPORT_NAME):
        entry = safe_path(directory / name)
        info = entry.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError(f"Not a regular unlinked candidate file: {entry}")
        files[name] = entry.read_bytes()
    return files


def inspect_candidate(directory):
    """Qualify generated candidate metadata and data before considering deletion."""
    files = read_candidate_pair(directory)
    report = validate_candidate_pair(files)
    return (report["baseline_sha256"], report["candidate_sha256"], sha256(files[REPORT_NAME]))


def validate_candidate_pair(files, candidate_name=CANDIDATE_NAME):
    candidate = files[candidate_name]
    report = json.loads(files[REPORT_NAME])
    if not isinstance(report, dict) or report.get("schema") != REVIEW_SCHEMA:
        raise ValueError("Expected a candidate report object")

    for key in ("candidate_sha256", "baseline_sha256"):
        if not isinstance(report.get(key), str) or not SHA256_TEXT.fullmatch(report[key]):
            raise ValueError(f"Invalid candidate report hash: {key}")
    provenance = report.get("provenance")
    if not isinstance(provenance, dict) or provenance.get("client") != "Retail" or provenance.get("source") != "operator-declared":
        raise ValueError("Unsupported candidate report provenance")
    inputs = report.get("inputs")
    if not isinstance(inputs, dict):
        raise ValidationError("Missing CSV provenance")
    for key in ("nodes_input", "paths_input"):
        entry = inputs.get(key)
        if (not isinstance(entry, dict) or not isinstance(entry.get("path"), str)
                or not isinstance(entry.get("sha256"), str) or not SHA256_TEXT.fullmatch(entry["sha256"])):
            raise ValidationError(f"Invalid CSV provenance: {key}")
    nodes, routes = parse_lua(candidate)
    delta = report.get("changes")
    counts = report.get("counts")
    if not isinstance(delta, dict) or not isinstance(counts, dict):
        raise ValidationError("Missing candidate counts or changes")
    for table, actual, keys in (
        ("nodes", len(nodes), ("added_nodes", "changed_names", "removed_nodes")),
        ("connections", len(routes), ("added_edges", "changed_costs", "removed_edges")),
    ):
        added, updated, removed = (delta.get(key) for key in keys)
        row = counts.get(table)
        if (any(not isinstance(entries, list) for entries in (added, updated, removed))
                or not isinstance(row, dict) or type(row.get("original")) is not int or row["original"] < 1
                or row != totals(row["original"], actual, added, updated, removed)
                or row["original"] + len(added) - len(removed) != actual):
            raise ValidationError(f"Invalid {table} review counts")
    if sha256(candidate) != report["candidate_sha256"]:
        raise ValidationError("Candidate contents do not match the reviewed report")
    return report


def retire_candidate(directory, identity, current_hash):
    """Detach a verified pair together, then remove only its two known files."""
    root = safe_path(WORKSPACE / "candidates")
    directory = safe_path(directory)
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
        if sha256(safe_path(PRODUCTION_LUA).read_bytes()) != current_hash:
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



def totals(original, candidate, added, updated, removed):
    return {"original": original, "candidate": candidate, "added": len(added),
            "updated": len(updated), "removed": len(removed), "net_growth": candidate - original}


def review_warnings(delta, inputs, formatting_only):
    warnings = []
    for key in ("removed_nodes", "removed_edges", "changed_names", "changed_costs"):
        if delta[key]:
            warnings.append(f"{key.replace('_', ' ').capitalize()}: {len(delta[key])}. Review before promotion.")
    for key in ("identical_node_duplicates", "identical_path_id_duplicates",
                "identical_directed_edge_duplicates", "filtered_endpoint_rows"):
        if inputs[key]:
            warnings.append(f"{key.replace('_', ' ').capitalize()}: {inputs[key]}.")
    if inputs["filtered_nodes"]:
        warnings.append(f"Nodes excluded by the existing name filters: {len(inputs['filtered_nodes'])}.")
    if inputs["zero_endpoint_path_ids"]:
        warnings.append(f"Paths excluded for zero endpoints: {len(inputs['zero_endpoint_path_ids'])}.")
    if formatting_only:
        warnings.append("File bytes differ, but the routing graph is semantically identical.")
    return warnings


def generate(args):
    """Snapshot source bytes once and bind the graph and its baseline to the review."""
    if args.client != "retail":
        raise ValidationError("Generation requires an explicit Retail client declaration")
    nodes, routes, inputs = parse_inputs(args.nodes, args.paths)
    baseline = safe_path(PRODUCTION_LUA).read_bytes()
    old = parse_lua(baseline)
    data = render_lua(nodes, routes, args.date)
    delta = changes(old, (nodes, routes))
    identical = data == baseline
    formatting_only = not identical and not any(delta.values())
    counts = {
        "nodes": totals(len(old[0]), len(nodes), delta["added_nodes"], delta["changed_names"], delta["removed_nodes"]),
        "connections": totals(len(old[1]), len(routes), delta["added_edges"], delta["changed_costs"], delta["removed_edges"]),
    }
    report = {
        "schema": REVIEW_SCHEMA,
        "provenance": {
            "client": "Retail", "source": "operator-declared",
            "build": args.build or "unknown", "locale": args.locale or "unknown",
            "export_application": "wow.export (operator-declared)",
            "export_application_version": args.export_version or "unknown",
            "export_date": args.export_date or "unknown",
            "export_date_source": "operator-declared" if args.export_date else "unknown; see per-file filesystem timestamps",
        },
        "baseline_sha256": sha256(baseline), "candidate_sha256": sha256(data),
        "inputs": inputs, "counts": counts, "changes": delta,
        "identical_to_baseline": identical, "formatting_only": formatting_only,
        "validation": [
            "Required CSV columns, UTF-8 decoding, and record shapes passed.",
            "Node and path IDs, directed edge costs, and positive endpoint references passed.",
            "Baseline graph parsed and generated graph passed Lua serialization round-trip.",
            "Candidate bytes verified and Lua 5.1 syntax passed.",
        ],
        "warnings": review_warnings(delta, inputs, formatting_only),
    }

    root = safe_path(WORKSPACE / "candidates")
    root.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(dir=root, prefix="review-"))
    candidate, review = directory / CANDIDATE_NAME, directory / REPORT_NAME
    try:
        atomic_write(candidate, data, lambda path, content: validate_temp(path, content, args.luac))
        atomic_write(review, (json.dumps(report, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))
    except BaseException:
        review.unlink(missing_ok=True)
        candidate.unlink(missing_ok=True)
        directory.rmdir()
        raise
    print(json.dumps({"candidate": str(candidate), "report": str(review), "counts": counts,
                      "candidate_sha256": report["candidate_sha256"],
                      "baseline_sha256": report["baseline_sha256"],
                      "warnings": report["warnings"]}, indent=2, ensure_ascii=False))
    return report


def promote(args):
    """Authorize only the selected snapshot against the same production bytes."""
    if not args.confirm_production:
        raise ValidationError("Promotion requires explicit --confirm-production approval")
    root = safe_path(WORKSPACE / "candidates")
    candidate = safe_path(args.candidate)
    if (candidate.name not in (CANDIDATE_NAME, HISTORICAL_CANDIDATE_NAME) or candidate.parent.parent != root
            or not CANDIDATE_DIRECTORY_NAME.fullmatch(candidate.parent.name)):
        raise ValidationError(f"Select a generated {CANDIDATE_NAME} under {root}")

    lock = safe_path(WORKSPACE / "promotion.lock")
    with lock.open("xb"):
        pass
    try:
        # Historical pairs may be promoted under the same checks, but retention only recognizes new names.
        files = read_candidate_pair(candidate.parent, candidate.name)
        report = validate_candidate_pair(files, candidate.name)
        if (args.candidate_sha256 != report["candidate_sha256"]
                or args.baseline_sha256 != report["baseline_sha256"]):
            raise ValidationError("Reviewed hashes do not match the candidate report")

        target = safe_path(PRODUCTION_LUA)
        previous = target.read_bytes()
        if sha256(previous) != args.baseline_sha256:
            raise ValidationError("Production baseline changed since review")
        data = files[candidate.name]
        delta = changes(parse_lua(previous), parse_lua(data))
        if delta != report["changes"]:
            raise ValidationError("Reviewed semantic changes do not match the candidate and baseline")
        if (any(delta[k] for k in ("removed_nodes", "removed_edges", "changed_names", "changed_costs"))
                and not args.approve_existing_changes):
            raise ValidationError("Removed/changed existing records require --approve-existing-changes")

        if data == previous:
            validate_temp(candidate, data, args.luac)
            if read_candidate_pair(candidate.parent, candidate.name) != files or safe_path(target).read_bytes() != previous:
                raise ValidationError("Candidate or production changed during no-change verification")
            print("NO CHANGE: Reviewed candidate is byte-for-byte identical. Database and backups are unchanged.")
            prune_candidates(candidate, args.baseline_sha256)
            return

        temp = verified_temp(target.parent, ".taxi-routes-promotion-", data)
        try:
            validate_temp(temp, data, args.luac)
            if safe_path(target).read_bytes() != previous:
                raise ValidationError("Production changed during promotion preparation")
            backups = safe_path(WORKSPACE / "backups")
            backups.mkdir(parents=True, exist_ok=True)
            backup = verified_temp(backups, f"FlightRoutingDB.lua.bak-sha256-{args.baseline_sha256}-", previous)
            if read_candidate_pair(candidate.parent, candidate.name) != files or safe_path(target).read_bytes() != previous:
                raise ValidationError("Candidate or production changed during backup; refusing promotion")
            os.replace(temp, target)
        finally:
            temp.unlink(missing_ok=True)
        if safe_path(target).read_bytes() != data:
            raise ValidationError("Database replacement occurred, but final verification failed. Retention was skipped.")
        print(f"Promoted {candidate}\nVerified backup: {backup}")
        prune_backups(backup)
        prune_candidates(candidate, args.candidate_sha256)
    finally:
        lock.unlink()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    gen = commands.add_parser("generate", help="Validate Retail CSVs and create a review pair")
    gen.add_argument("--client", choices=("retail",), required=True, help="Operator declares Retail-only inputs")
    gen.add_argument("--nodes", type=Path, default=NODE_CSV, help=f"TaxiNodes CSV (default: {NODE_CSV})")
    gen.add_argument("--paths", type=Path, default=PATH_CSV, help=f"TaxiPath CSV (default: {PATH_CSV})")
    gen.add_argument("--build", help="Operator-declared game build")
    gen.add_argument("--locale", help="Operator-declared locale")
    gen.add_argument("--export-version", help="Operator-declared wow.export version")
    gen.add_argument("--export-date", help="Operator-declared export date/time")
    gen.add_argument("--date", default=date.today().strftime("%Y.%m.%d"), help="Lua header date in YYYY.MM.DD")
    gen.set_defaults(handler=generate)
    pro = commands.add_parser("promote", help="Apply a selected candidate with explicitly reviewed hashes")
    pro.add_argument("--candidate", required=True, type=Path)
    pro.add_argument("--candidate-sha256", required=True)
    pro.add_argument("--baseline-sha256", required=True)
    pro.add_argument("--confirm-production", required=True, action="store_true")
    pro.add_argument("--approve-existing-changes", action="store_true",
                     help="Explicitly approve removals and changes to existing records")
    pro.set_defaults(handler=promote)
    compiler = shutil.which("luac5.1") or (str(LUAC) if LUAC.is_file() else shutil.which("luac"))
    for command in (gen, pro):
        command.add_argument("--luac", default=compiler, help="Lua 5.1 compiler path")
    args = parser.parse_args(argv)
    try:
        if not args.luac:
            raise ValidationError("A Lua 5.1 compiler is required. Supply --luac.")
        args.handler(args)
    except (OSError, ValueError, csv.Error, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
