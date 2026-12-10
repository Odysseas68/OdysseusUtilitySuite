"""Preview, deploy and roll back verified OUS packages. Python 3.9+, Windows.

Use --help for CLI operations. Preview produces a review hash without writing.
Mutations use exact approval tokens and only target the canonical OUS directory.
All journals, verified backups and recovery directories are local and ignored.
"""
import argparse
from contextlib import contextmanager, ExitStack
from functools import lru_cache
from datetime import datetime, timezone
import ctypes
from ctypes import wintypes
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
import uuid
import xml.etree.ElementTree as ET
import zipfile
import zlib

import package_release as pack


ROOT = pack.ROOT
GAME = Path(r"D:\Program Files\Blizzard\World of Warcraft")
CLIENTS = {"retail": "_retail_", "forever": "_forever_"}
DEVELOPMENT = {".git", ".github", ".codex", ".agents", "agents.md", "documentation",
               "tools", "scripts", "release", "tmp", ".vscode", ".idea"}
PROTECTED = {"wtf", "savedvariables"}
TRANSACTION_ID = re.compile(r"[0-9a-f]{32}")
FINAL = {"verified", "recovered", "cancelled"}
IO_ERRORS = (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, zlib.error, NotImplementedError, subprocess.SubprocessError)


class DeploymentError(ValueError):
    """A deployment gate refused the operation."""


def key(value):
    """Bind approvals to canonical reviewed data without retaining transient UI fields."""
    return pack.digest(json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode())


def check_path(path):
    """Reject aliases and case mismatches at every existing path component."""
    path = Path(os.path.abspath(path))
    for component in (*reversed(path.parents), path):
        try:
            info = component.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
            raise DeploymentError(f"Redirected path is unsafe: {component}")
        if component.name and component.name not in {item.name for item in component.parent.iterdir()}:
            raise DeploymentError(f"Path case is ambiguous or incorrect: {component}")
    return path


def identity(path):
    info = path.stat()
    if not info.st_ino:
        raise DeploymentError(f"Filesystem identity unavailable: {path}")
    return [info.st_dev, info.st_ino]


def hash_file(path):
    with path.open("rb") as stream:
        hasher = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


@lru_cache(maxsize=1)
def stream_api():
    """Load native stream enumeration used to detect incomplete backup coverage."""
    class Stream(ctypes.Structure):
        _fields_ = [("size", ctypes.c_longlong), ("name", wintypes.WCHAR * 296)]

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    first, following = kernel.FindFirstStreamW, kernel.FindNextStreamW
    first.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, ctypes.POINTER(Stream), wintypes.DWORD]
    first.restype = wintypes.HANDLE
    following.argtypes, following.restype = [wintypes.HANDLE, ctypes.POINTER(Stream)], wintypes.BOOL
    close = kernel.FindClose
    close.argtypes, close.restype = [wintypes.HANDLE], wintypes.BOOL
    return Stream, first, following, close


def reject_named_streams(path):
    """Refuse NTFS data the byte inventory and portable backup cannot verify."""
    if os.name != "nt":
        return
    Stream, first, following, close = stream_api()
    entry = Stream()
    handle = first(str(path), 0, ctypes.byref(entry), 0)
    if handle in (None, ctypes.c_void_p(-1).value):
        error = ctypes.get_last_error()
        if error == 38:  # ERROR_HANDLE_EOF, including directories with no data stream
            return
        raise ctypes.WinError(error)
    try:
        while True:
            if entry.name != "::$DATA":
                raise DeploymentError(f"Named data streams cannot be safely backed up: {path}")
            if not following(handle, ctypes.byref(entry)):
                if ctypes.get_last_error() != 38:
                    raise ctypes.WinError(ctypes.get_last_error())
                return
    finally:
        close(handle)


def inventory(path):
    """Inventory the entire tree, including hidden files and empty directories."""
    path = check_path(path)
    if not path.exists():
        return None
    if not path.is_dir():
        raise DeploymentError(f"Expected an addon directory: {path}")
    files, directories = [], []
    pending = [path]
    while pending:
        directory = pending.pop()
        reject_named_streams(directory)
        seen = set()
        for item in directory.iterdir():
            rel = item.relative_to(path).as_posix()
            name = item.name.casefold()
            info = item.lstat()
            if (name in seen or name.split(".", 1)[0] in PROTECTED or item.name.endswith((" ", "."))
                    or getattr(info, "st_file_attributes", 0) & 0x400):
                raise DeploymentError(f"Unsafe collision, protected data or reparse point: {item}")
            seen.add(name)
            if stat.S_ISDIR(info.st_mode):
                directories.append(rel)
                pending.append(item)
            elif stat.S_ISREG(info.st_mode) and info.st_nlink == 1:
                reject_named_streams(item)
                files.append({"path": rel, "bytes": info.st_size, "sha256": hash_file(item)})
            else:
                raise DeploymentError(f"Unsupported linked or special file: {item}")
    return {"files": sorted(files, key=lambda row: row["path"]), "directories": sorted(directories)}


def verify_tree(path, expected):
    if inventory(path) != expected:
        raise DeploymentError(f"File membership, sizes or hashes differ: {path}")


def installed_metadata(path, installed):
    if installed and any(row["path"] == pack.TOC for row in installed["files"]):
        try:
            return pack.toc_metadata((path / pack.TOC).read_bytes())
        except ValueError:
            return None
    return None


def development_paths(installed):
    if installed is None:
        return []
    paths = installed["directories"] + [row["path"] for row in installed["files"]]
    return sorted(path for path in paths if path.split("/")[0].casefold() in DEVELOPMENT)


def process_names():
    """Enumerate Windows image names without opening or manipulating processes."""
    if os.name != "nt":
        raise DeploymentError("Windows process enumeration is unavailable")

    class Entry(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("usage", wintypes.DWORD), ("pid", wintypes.DWORD),
                    ("heap", ctypes.c_size_t), ("module", wintypes.DWORD), ("threads", wintypes.DWORD),
                    ("parent", wintypes.DWORD), ("priority", wintypes.LONG), ("flags", wintypes.DWORD),
                    ("image", wintypes.WCHAR * 260)]

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    snapshot = kernel.CreateToolhelp32Snapshot
    snapshot.argtypes, snapshot.restype = [wintypes.DWORD, wintypes.DWORD], wintypes.HANDLE
    first, following = kernel.Process32FirstW, kernel.Process32NextW
    for API in (first, following):
        API.argtypes, API.restype = [wintypes.HANDLE, ctypes.POINTER(Entry)], wintypes.BOOL
    close = kernel.CloseHandle
    close.argtypes, close.restype = [wintypes.HANDLE], wintypes.BOOL
    handle = snapshot(2, 0)  # TH32CS_SNAPPROCESS
    if handle in (None, ctypes.c_void_p(-1).value):
        raise ctypes.WinError(ctypes.get_last_error())
    entry = Entry()
    entry.size = ctypes.sizeof(entry)
    names = []
    try:
        if not first(handle, ctypes.byref(entry)):
            raise ctypes.WinError(ctypes.get_last_error())
        while True:
            if not entry.image:
                raise DeploymentError("Windows returned an unnamed process")
            names.append(entry.image)
            if not following(handle, ctypes.byref(entry)):
                if ctypes.get_last_error() != 18:  # ERROR_NO_MORE_FILES
                    raise ctypes.WinError(ctypes.get_last_error())
                return names
    finally:
        close(handle)


def running_clients():
    try:
        images = process_names()
        if not images:
            raise DeploymentError("Process enumeration returned no results")
    except (OSError, ValueError) as error:
        return {"status": "uncertain", "detail": str(error)}
    matches = sorted({image for image in images if Path(image).name.casefold().startswith("wow")})
    if matches:
        status = "running" if any(name.casefold() == "wow.exe" for name in matches) else "uncertain"
        return {"status": status, "detail": ", ".join(matches)}
    return {"status": "clear", "detail": "No Wow.exe or ambiguous Wow-prefixed image found."}


def require_idle():
    result = running_clients()
    if result["status"] != "clear":
        raise DeploymentError(f"Running-client check {result['status']}: {result['detail']}")


def client_interface(client_root, fixture):
    """Derive exact Interface from the local executable or isolated fixture declaration."""
    if fixture:
        marker = check_path(client_root / "interface.txt")
        if not marker.is_file():
            raise DeploymentError(f"Missing fixture interface declaration: {marker}")
        value = marker.read_text(encoding="ascii").strip()
        if not re.fullmatch(r"[0-9]{5,6}", value):
            raise DeploymentError(f"Invalid fixture interface: {marker}")
        return value
    image = check_path(client_root / "Wow.exe")
    if not image.is_file():
        raise DeploymentError(f"Verified client executable name is missing: {image}")
    powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    code = "(Get-Item -LiteralPath $env:OUS_DEPLOY_IMAGE -ErrorAction Stop).VersionInfo.FileVersion"
    result = subprocess.run([str(powershell), "-NoProfile", "-NonInteractive", "-Command", code],
                            env=dict(os.environ, OUS_DEPLOY_IMAGE=str(image)), capture_output=True,
                            text=True, timeout=15)
    version = re.fullmatch(r"([0-9]{1,2})\.([0-9]{1,2})\.([0-9]{1,2})\.[0-9]+", result.stdout.strip())
    if result.returncode or not version:
        raise DeploymentError(f"Could not establish client version from {image}")
    major, minor, patch = (int(value) for value in version.groups())
    return str(major * 10000 + minor * 100 + patch)


def target_info(client, fixture_root):
    """Only recognize canonical OUS directories inside known client layouts."""
    if client not in CLIENTS:
        raise DeploymentError(f"Unknown client: {client}")
    root = GAME
    if fixture_root is not None:
        root = check_path(fixture_root)
        sandbox = ROOT / "tmp" / "ous-deploy-fixtures"
        if root.parent != sandbox or not root.is_dir():
            raise DeploymentError(f"Use an existing direct fixture directory under {sandbox}")
    client_root = root / CLIENTS[client]
    addons = check_path(client_root / "Interface" / "AddOns")
    target = check_path(addons / pack.ADDON)
    if not addons.is_dir():
        raise DeploymentError(f"Missing existing AddOns directory: {addons}")
    state = check_path(ROOT / "tmp" / "ous-deploy" / client)
    existing = state
    while not existing.exists():
        existing = existing.parent
    if target.is_relative_to(state) or state.is_relative_to(target) or existing.stat().st_dev != addons.stat().st_dev:
        raise DeploymentError("Deployment state must be outside AddOns and on the same volume")
    return {"client": client, "fixture": fixture_root is not None, "path": str(target),
            "parent_identity": identity(addons), "interface": client_interface(client_root, fixture_root is not None)}


def names(client):
    return tuple(CLIENTS) if client == "both" else (client,)


def validated_package(archive, manifest):
    if pack.external_file(archive).stat().st_size > 300 * 1024**2:
        raise DeploymentError("Package exceeds the supported ZIP size")
    report = pack.inspect_package(archive, manifest)
    if not report["manifest_sha256"]:
        raise DeploymentError("Deployment requires a matching manifest")
    return report


def package_identity(report):
    return {field: report[field] for field in ("archive", "archive_sha256", "manifest", "manifest_sha256", "metadata")}


def package_inventory(report):
    dirs = set()
    for row in report["files"]:
        dirs.update(parent.as_posix() for parent in Path(row["path"]).parents if parent != Path("."))
    return {"files": report["files"], "directories": sorted(dirs)}


def differences(path, installed, desired):
    """Use a valid installed TOC as evidence for files displaced by replacement."""
    old = {row["path"]: row for row in installed["files"]} if installed else {}
    new = {row["path"]: row for row in desired["files"]} if desired else {}
    known = set()
    if pack.TOC in old:
        def read(name):
            if name not in old:
                raise DeploymentError(f"Missing installed dependency: {name}")
            return (path / name).read_bytes() if name.lower().endswith(".xml") else None

        try:
            known = pack.toc_dependencies((path / pack.TOC).read_bytes(), read)
            known.update((pack.TOC, *pack.LEGAL_DOCUMENTS))
        except (ValueError, ET.ParseError):
            pass
    shared = old.keys() & new.keys()
    old_dirs = set(installed["directories"]) if installed else set()
    new_dirs = set(desired["directories"]) if desired else set()
    occupied = {parent.as_posix() for name in old for parent in Path(name).parents}
    unexpected_dirs = [name + "/" for name in old_dirs - new_dirs - occupied]
    return {"new": sorted(new.keys() - old.keys()),
            "modified": sorted(name for name in shared if old[name] != new[name]),
            "unchanged": sorted(name for name in shared if old[name] == new[name]),
            "obsolete": sorted((old.keys() - new.keys()) & known),
            "unexpected": sorted([*(old.keys() - new.keys() - known), *unexpected_dirs])}


def target_review(target, desired):
    path = Path(target["path"])
    installed = inventory(path)
    return {"target": target, "installed": installed, "installed_metadata": installed_metadata(path, installed),
            "installation_identity": identity(path) if installed is not None else None,
            "development": development_paths(installed), "backup_required": installed is not None,
            "changes": differences(path, installed, desired) if desired is not None else None}


def require_compatible(target, source):
    family = source["metadata"][target["client"] + "_interfaces"]
    if target["interface"] not in family:
        raise DeploymentError(f"Packaged Interface does not support {target['client']} {target['interface']}")


def deploy_preview(client, fixture, archive, manifest, migration):
    report = validated_package(archive, manifest)
    desired = package_inventory(report)
    reviews = []
    blockers = []
    for name in names(client):
        target = target_info(name, fixture)
        view = target_review(target, desired)
        reviews.append(view)
        blockers.extend(f"Unfinished transaction for {name}: {i}" for i in pending(target))
        try:
            require_compatible(target, report)
        except DeploymentError as error:
            blockers.append(str(error))
        if view["installed"] is not None and not view["installed_metadata"]:
            blockers.append(f"Existing directory lacks an identifiable OUS TOC: {target['path']}")
        if view["development"] and not migration:
            blockers.append(f"DEVELOPMENT WORKSPACE detected for {name}. Review a separate migration.")
        elif not view["development"] and view["changes"]["unexpected"]:
            blockers.append(f"Unexpected files present for {name}. Resolve ownership before ordinary deployment.")
    if len(reviews) == 2:
        a, b = [view["target"] for view in reviews]
        x, y = Path(a["path"]), Path(b["path"])
        if x.is_relative_to(y) or y.is_relative_to(x) or a["parent_identity"] == b["parent_identity"]:
            blockers.append("Deployment targets overlap or share an AddOns identity.")
    if migration and not any(view["development"] for view in reviews):
        blockers.append("Migration requires verified development workspace indicators.")
    body = {"operation": "migrate" if migration else "deploy", "package": package_identity(report), "targets": reviews}
    return reviewed(body, blockers), report


def reviewed(body, blockers):
    check = running_clients()
    if check["status"] != "clear":
        blockers.append(f"Running-client check {check['status']}: {check['detail']}")
    warnings = []
    if len(body.get("targets", [])) == 2:
        warnings.append("Two-target deployment uses separate transactions and may partially succeed.")
    if body["operation"] == "migrate":
        warnings.append("Migration preserves the full original workspace outside AddOns.")
    return {**body, "plan_sha256": key(body), "blockers": blockers, "warnings": warnings, "running_clients": check}


def state_dir(client):
    return check_path(ROOT / "tmp" / "ous-deploy" / client)


def write_state(directory, journal, phase):
    """Flush before replacing the journal so interrupted operations remain discoverable."""
    journal["phase"] = phase
    temporary = directory / (".journal-" + uuid.uuid4().hex)
    try:
        with temporary.open("xb") as stream:
            stream.write((json.dumps(journal, indent=2) + "\n").encode())
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, check_path(directory / "transaction.json"))
    finally:
        temporary.unlink(missing_ok=True)


def transaction(client, identifier):
    if not TRANSACTION_ID.fullmatch(identifier):
        raise DeploymentError("Invalid transaction identifier")
    directory = check_path(state_dir(client) / identifier)
    raw = pack.external_file(directory / "transaction.json").read_bytes()
    journal = json.loads(raw)
    if (not isinstance(journal, dict) or journal.get("schema") != 1
            or journal.get("id") != identifier or not isinstance(journal.get("target"), dict)
            or journal["target"].get("client") != client
            or journal.get("phase") not in FINAL | {"preparing", "prepared", "backup_verified",
                                                   "original_preserved", "candidate_installed", "recovery_required"}
            or any(field not in journal for field in ("before", "after", "created", "source", "before_metadata", "operation"))):
        raise DeploymentError(f"Unrecognized transaction journal: {directory}")
    return directory, journal


def journals(target):
    base = state_dir(target["client"])
    if not base.exists():
        return []
    found = []
    for path in base.iterdir():
        if TRANSACTION_ID.fullmatch(path.name):
            directory, journal = transaction(target["client"], path.name)
            if journal["target"].get("path") == target["path"]:
                found.append((directory, journal))
    return sorted(found, key=lambda row: (row[1]["created"], row[1]["id"]), reverse=True)


def pending(target):
    return [journal["id"] for _, journal in journals(target) if journal["phase"] not in FINAL]


@contextmanager
def target_lock(target):
    """Prevent concurrent manager writes. The OS releases locks on interruption."""
    if os.name != "nt":
        raise DeploymentError("Windows deployment locking is unavailable")
    import msvcrt

    directory = state_dir(target["client"])
    directory.mkdir(parents=True, exist_ok=True)
    lock = check_path(directory / ".deployment.lock")
    fd = os.open(lock, os.O_CREAT | os.O_RDWR | os.O_BINARY, 0o600)
    with os.fdopen(fd, "r+b", buffering=0) as stream:
        try:
            msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as error:
            raise DeploymentError(f"Another deployment operation holds {lock}") from error
        try:
            yield
        finally:
            stream.seek(0)
            msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)


def copy_tree(source, destination, expected):
    """Copy the complete verified inventory into a new owned directory."""
    verify_tree(source, expected)
    destination.mkdir()
    for name in expected["directories"]:
        (destination / name).mkdir()
    for row in expected["files"]:
        path = check_path(source / row["path"])
        if not path.is_file() or path.lstat().st_nlink != 1:
            raise DeploymentError(f"Backup source changed: {path}")
        reject_named_streams(path)
        # Copy only reviewed members. Never enumerate or follow newly added trees while copying.
        shutil.copy2(path, destination / row["path"], follow_symlinks=False)
    verify_tree(destination, expected)


def prepare_package(stage, report):
    """Write only manifest-listed bytes from the archive identity that passed review."""
    source = pack.external_file(Path(report["archive"]))
    if source.stat().st_size != report["compressed_bytes"]:
        raise DeploymentError("Package size changed during preparation")
    with source.open("rb") as stream:
        raw = stream.read(report["compressed_bytes"] + 1)
    if pack.digest(raw) != report["archive_sha256"]:
        raise DeploymentError("Package bytes changed during preparation")
    stage.mkdir()
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        members = pack.archive_entries(archive)
        for row in report["files"]:
            name = row["path"]
            data = archive.read(members[name])
            if pack.record(name, data) != row:
                raise DeploymentError(f"Package member changed: {name}")
            path = stage / name
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as out:
                out.write(data)


def require_snapshot(view, fixture):
    original = view["target"]
    target = target_info(original["client"], fixture)
    if target != original:
        raise DeploymentError("Target path, parent or interface changed after review")
    path = Path(target["path"])
    verify_tree(path, view["installed"])
    if path.exists() and identity(path) != view["installation_identity"]:
        raise DeploymentError("Installed directory identity changed after review")


def require_package_identity(report):
    for path, digest in (("archive", "archive_sha256"), ("manifest", "manifest_sha256")):
        if hash_file(pack.external_file(Path(report[path]))) != report[digest]:
            raise DeploymentError(f"Selected {path} changed after review")


def backup_report(client, fixture, identifier):
    target = target_info(client, fixture)
    directory, journal = transaction(client, identifier)
    if journal["target"] != target:
        raise DeploymentError("Backup belongs to a different target path, parent or client interface")
    if journal["phase"] != "verified":
        raise DeploymentError("Only completed and verified transactions are eligible for rollback")
    previous = journal["before"]
    verify_tree(directory / "backup", previous)
    return directory, journal, {
        "id": identifier, "target": target, "created": journal["created"], "operation": journal["operation"],
        "backup_path": str(directory / "backup") if previous is not None else None,
        "original_path": str(directory / "original") if previous is not None else None,
        "fresh_install": previous is None, "metadata": journal["before_metadata"],
        "package": journal["source"], "inventory": previous,
        "backup_sha256": key(journal),
    }


def rollback_preview(client, fixture, identifier):
    directory, journal, backup = backup_report(client, fixture, identifier)
    view = target_review(backup["target"], backup["inventory"])
    blockers = [f"Unfinished transaction: {i}" for i in pending(view["target"])]
    if view["development"]:
        blockers.append("Current target contains development files. Review and preserve that workspace separately.")
    if journal["before"] is None and view["installed"] != journal["after"]:
        blockers.append("Fresh-install rollback requires the exact installation created by that transaction.")
    return reviewed({"operation": "rollback", "backup": backup, "targets": [view]}, blockers)


def approve(plan, expected):
    if not expected or plan["plan_sha256"] != expected:
        raise DeploymentError("Reviewed inputs changed or approval hash is missing. Run a fresh preview.")
    if plan["blockers"]:
        raise DeploymentError(" ".join(plan["blockers"]))


def recovery_view(target, journal, directory):
    path = Path(target["path"])
    missing = journal["before"] is None
    live = inventory(path)
    original = inventory(directory / "original")
    displaced = inventory(directory / "displaced")
    before_identity = journal.get("before_identity")
    candidate_identity = journal.get("candidate_identity")
    old_live = live == journal["before"] and (live is None or identity(path) == before_identity)
    new_live = (live is not None and live == journal["after"]
                and identity(path) == candidate_identity)
    original_valid = original is None or (journal["before"] is not None and original == journal["before"]
                                           and identity(directory / "original") == before_identity)
    displaced_valid = displaced is None or (displaced == journal["after"]
                                              and identity(directory / "displaced") == candidate_identity)
    if (not (old_live or new_live or live is None) or not original_valid or not displaced_valid
            or not (missing or old_live or original is not None) or (new_live and displaced is not None)):
        raise DeploymentError(f"Live or preserved files do not match {directory / 'transaction.json'}. "
                              "Manual recovery is required.")
    return {"live": live, "original": original, "displaced": displaced, "old_live": old_live}


def restore_original(target, directory, journal):
    """Recover only known states, keeping any displaced installation outside AddOns."""
    view = recovery_view(target, journal, directory)
    path = Path(target["path"])
    if view["old_live"]:
        write_state(directory, journal, "cancelled" if view["original"] is None else "recovered")
        return
    require_idle()
    if view["live"] is not None:
        path.rename(directory / "displaced")
    if view["original"] is not None:
        require_idle()
        if os.path.lexists(path):
            raise DeploymentError("Target reappeared during recovery")
        (directory / "original").rename(path)
    verify_tree(path, journal["before"])
    write_state(directory, journal, "recovered")


def perform(view, desired, fixture, operation, source, prepare, validate_source):
    """Prepare and verify the backup and candidate, then replace using same-volume renames."""
    target = view["target"]
    path = Path(target["path"])
    require_snapshot(view, fixture)
    identifier = uuid.uuid4().hex
    directory = state_dir(target["client"]) / identifier
    directory.mkdir()
    journal = {"schema": 1, "id": identifier, "target": target, "operation": operation,
               "created": datetime.now(timezone.utc).isoformat(),
               "before": view["installed"], "before_metadata": view["installed_metadata"],
               "before_identity": view["installation_identity"], "candidate_identity": None,
               "after": desired, "source": source}
    result = {"client": target["client"], "id": identifier, "target_path": str(path),
              "transaction_path": str(directory), "backup_path": None, "original_path": None}
    try:
        write_state(directory, journal, "preparing")
        stage = directory / "candidate"
        if desired is not None:
            prepare(stage)
            verify_tree(stage, desired)
            journal["candidate_identity"] = identity(stage)
        write_state(directory, journal, "prepared")
        if view["installed"] is not None:
            copy_tree(path, directory / "backup", view["installed"])
            result["backup_path"] = str(directory / "backup")
        write_state(directory, journal, "backup_verified")
        require_snapshot(view, fixture)
        verify_tree(directory / "backup", view["installed"])
        validate_source()
        require_idle()
        if view["installed"] is not None:
            path.rename(directory / "original")
            result["original_path"] = str(directory / "original")
            verify_tree(directory / "original", view["installed"])
        write_state(directory, journal, "original_preserved")
        if desired is not None:
            verify_tree(stage, desired)
            if identity(stage) != journal["candidate_identity"]:
                raise DeploymentError("Prepared candidate directory was replaced")
            require_idle()
            if os.path.lexists(path):
                raise DeploymentError("Target reappeared during replacement")
            stage.rename(path)
        write_state(directory, journal, "candidate_installed")
        verify_tree(path, desired)
        if desired is not None and identity(path) != journal["candidate_identity"]:
            raise DeploymentError("Live directory identity differs from the prepared candidate")
        write_state(directory, journal, "verified")
        return {**result, "status": "verified", "fresh_install": view["installed"] is None}
    except IO_ERRORS as error:
        result.update(status="failed", error=str(error))
        try:
            if target_info(target["client"], fixture) != target:
                raise DeploymentError("Target identity changed. Manual recovery is required.")
            restore_original(target, directory, journal)
            result["recovery"] = journal["phase"]
        except IO_ERRORS as recovery_error:
            result.update(recovery="required", recovery_error=str(recovery_error))
            try:
                write_state(directory, journal, "recovery_required")
            except IO_ERRORS as journal_error:
                result["journal_error"] = str(journal_error)
        result["recovery_paths"] = {
            name: str(directory / name) for name in ("transaction.json", "backup", "original", "candidate", "displaced")
        }
        return result


def deploy(client, fixture, archive, manifest, migration, confirmation, approval, migration_approval):
    if confirmation != "DEPLOY":
        raise DeploymentError("Deployment requires exact confirmation DEPLOY")
    if migration and (not migration_approval or migration_approval != approval):
        raise DeploymentError("Migration requires separate approval bound to the reviewed plan SHA-256")
    plan, report = deploy_preview(client, fixture, archive, manifest, migration)
    approve(plan, approval)
    with ExitStack() as locks:
        for view in plan["targets"]:
            locks.enter_context(target_lock(view["target"]))
        for view in plan["targets"]:
            require_snapshot(view, fixture)
            if pending(view["target"]):
                raise DeploymentError("Unfinished transaction. Review recovery before deployment.")
        require_package_identity(report)
        require_idle()
        results = []
        for view in plan["targets"]:
            try:
                outcome = perform(view, package_inventory(report), fixture, plan["operation"], package_identity(report),
                                  lambda stage: prepare_package(stage, report), lambda: require_package_identity(report))
            except IO_ERRORS as error:
                outcome = {"client": view["target"]["client"], "status": "failed", "error": str(error)}
            results.append(outcome)
            if outcome["status"] != "verified":
                break
    succeeded = sum(row["status"] == "verified" for row in results)
    return {"status": "verified" if succeeded == len(plan["targets"]) else ("partial" if succeeded else "failed"),
            "targets": results,
            "not_started": [item["target"]["client"] for item in plan["targets"][len(results):]]}


def rollback(client, fixture, identifier, confirmation, approval):
    if confirmation != "ROLLBACK":
        raise DeploymentError("Rollback requires exact confirmation ROLLBACK")
    view = rollback_preview(client, fixture, identifier)
    approve(view, approval)
    target = view["targets"][0]
    with target_lock(target["target"]):
        approve(rollback_preview(client, fixture, identifier), approval)
        directory, _, backup = backup_report(client, fixture, identifier)
        return perform(target, backup["inventory"], fixture, "rollback", {
            "backup_id": identifier, "backup_sha256": backup["backup_sha256"], "package": backup["package"]},
            lambda stage: copy_tree(directory / "backup", stage, backup["inventory"]),
            lambda: check_backup_identity(client, fixture, identifier, backup["backup_sha256"]))


def check_backup_identity(client, fixture, identifier, expected):
    if backup_report(client, fixture, identifier)[2]["backup_sha256"] != expected:
        raise DeploymentError("Backup identity changed after review")


def recovery_preview(client, fixture, identifier):
    target = target_info(client, fixture)
    directory, journal = transaction(client, identifier)
    if journal["target"] != target or journal["phase"] in FINAL:
        raise DeploymentError("Transaction is complete or belongs to another target")
    view = recovery_view(target, journal, directory)
    return reviewed({"operation": "recover", "target": target, "id": identifier,
                     "phase": journal["phase"], "paths": {name: str(directory / name)
                     for name in ("transaction.json", "backup", "original", "candidate", "displaced")},
                     "observations": view, "journal_sha256": key(journal)}, [])


def recover(client, fixture, identifier, confirmation, approval):
    if confirmation != "RECOVER":
        raise DeploymentError("Recovery requires exact confirmation RECOVER")
    plan = recovery_preview(client, fixture, identifier)
    approve(plan, approval)
    with target_lock(plan["target"]):
        approve(recovery_preview(client, fixture, identifier), approval)
        directory, journal = transaction(client, identifier)
        require_idle()
        try:
            restore_original(plan["target"], directory, journal)
        except IO_ERRORS as error:
            try:
                write_state(directory, journal, "recovery_required")
            except IO_ERRORS as journal_error:
                return {"status": "failed", "error": str(error), "journal_error": str(journal_error),
                        "paths": plan["paths"]}
            return {"status": "failed", "error": str(error), "paths": plan["paths"]}
    return {"status": "verified", "recovery": journal["phase"], "paths": plan["paths"]}


def review_installed(client, fixture, archive, manifest):
    package = validated_package(archive, manifest) if archive is not None else None
    desired = package_inventory(package) if package else None
    results = []
    for name in names(client):
        target = target_info(name, fixture)
        review = target_review(target, desired)
        previous = journals(target)
        if previous:
            _, last = previous[0]
            review["latest_transaction"] = {field: last[field] for field in ("id", "created", "phase", "operation")}
        if package:
            review["package_match"] = desired == review["installed"]
        results.append(review)
    return {"targets": results, "package": package_identity(package) if package else None}


def backups(client, fixture):
    target = target_info(client, fixture)
    return [{"id": j["id"], "target": j["target"], "created": j["created"], "phase": j["phase"],
             "fresh_install": j["before"] is None, "operation": j["operation"], "path": str(path)}
            for path, j in journals(target)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture-root", type=Path, help="Existing direct child of tmp/ous-deploy-fixtures/")
    sub = parser.add_subparsers(dest="command", required=True)

    def options(command, clients, **kwargs):
        cli = sub.add_parser(command, **kwargs)
        cli.add_argument("--target", required=True, choices=clients)
        return cli

    for command in ("preview", "deploy", "review"):
        cli = options(command, (*CLIENTS, "both"))
        cli.add_argument("--package", type=Path, required=command != "review")
        cli.add_argument("--manifest", type=Path)
        if command in ("preview", "deploy"):
            cli.add_argument("--migration", action="store_true", help="Separate preservation workflow for a development workspace")
        if command == "deploy":
            cli.add_argument("--plan-sha256", required=True)
            cli.add_argument("--confirm", required=True)
            cli.add_argument("--migration-plan-sha256", help="Separate explicit approval to preserve the original development tree")

    options("backups", CLIENTS)
    for command in ("verify-backup", "rollback-preview", "rollback", "recover-preview", "recover"):
        cli = options(command, CLIENTS)
        cli.add_argument("--backup-id" if command.startswith(("rollback", "verify")) else "--transaction-id", required=True)
        if command in ("rollback", "recover"):
            cli.add_argument("--plan-sha256", required=True)
            cli.add_argument("--confirm", required=True)
    sub.add_parser("metadata", help="Show development TOC metadata and configured target paths")
    args = parser.parse_args()
    command, fixture = args.command, args.fixture_root
    try:
        if command == "metadata":
            root = fixture or GAME
            report = {"metadata": pack.toc_metadata(pack.source_file(pack.TOC).read_bytes()),
                      "paths": {name: str(root / folder / "Interface" / "AddOns" / pack.ADDON)
                                for name, folder in CLIENTS.items()},
                      "fixture": fixture is not None,
                      "backup_root": str(ROOT / "tmp" / "ous-deploy")}
        elif command == "preview":
            report = deploy_preview(args.target, fixture, args.package, args.manifest, args.migration)[0]
        elif command == "deploy":
            report = deploy(args.target, fixture, args.package, args.manifest, args.migration, args.confirm,
                            args.plan_sha256, args.migration_plan_sha256)
        elif command == "review":
            if args.manifest is not None and args.package is None:
                raise DeploymentError("--manifest requires --package")
            report = review_installed(args.target, fixture, args.package, args.manifest)
        elif command == "backups":
            report = {"backups": backups(args.target, fixture)}
        elif command == "verify-backup":
            report = backup_report(args.target, fixture, args.backup_id)[2]
        elif command == "rollback-preview":
            report = rollback_preview(args.target, fixture, args.backup_id)
        elif command == "rollback":
            report = rollback(args.target, fixture, args.backup_id, args.confirm, args.plan_sha256)
        elif command == "recover-preview":
            report = recovery_preview(args.target, fixture, args.transaction_id)
        else:
            report = recover(args.target, fixture, args.transaction_id, args.confirm, args.plan_sha256)
    except IO_ERRORS as error:
        report = {"status": "error", "error": str(error)}
    print(json.dumps(report, indent=2))
    return 1 if report.get("status") in ("error", "failed", "partial") else 0


if __name__ == "__main__":
    sys.exit(main())
