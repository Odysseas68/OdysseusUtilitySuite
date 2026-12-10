"""Preview, stage, package, and inspect local OUS releases using the standard library.

Requires Python 3.9+. Run with --help for operations. Only explicit ZIP creation
writes a versioned archive and its manifest. This tool never invokes Git or deploys.
"""

import argparse
from datetime import datetime
import hashlib
import json
import os
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile
import zlib


ROOT = Path(__file__).resolve().parent.parent
ADDON = "OdysseusUtilitySuite"
TOC = ADDON + ".toc"
STAGING = ROOT / "release" / "staging"
ASSETS = ROOT / "Tools" / "production_assets.txt"
LEGAL_DOCUMENTS = (
    "LICENSE",
    "THIRD_PARTY_NOTICES.md",
    "Licenses/Ace3-Style-BSD.txt",
    "Licenses/LGPL-2.1.txt",
)


def check_tree(path):
    """Reject links and Windows junctions before reading or removing owned paths."""
    path.relative_to(ROOT)
    if ROOT.is_symlink():
        raise ValueError(f"Symlink root: {ROOT}")
    current = ROOT
    for name in path.relative_to(ROOT).parts:
        current = current / name
        try:
            info = current.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
            raise ValueError(f"Symlink or reparse point: {current}")
    if not path.resolve().is_relative_to(ROOT):
        raise ValueError(f"Path escapes repository: {path}")


def source_file(raw):
    """Require safe relative paths and exact on-disk capitalization."""
    name = raw.replace("\\", "/")
    parts = name.split("/")
    if not name or PureWindowsPath(name).drive or any(
        part in ("", ".", "..") or ":" in part for part in parts
    ):
        raise ValueError(f"Unsafe relative path: {raw!r}")
    path = ROOT.joinpath(*parts)
    check_tree(path)
    if not path.is_file():
        raise ValueError(f"Missing required file: {name}")
    current = ROOT
    for part in parts:
        if part not in {item.name for item in current.iterdir()}:
            raise ValueError(f"Path case mismatch: {name}")
        current = current / part
    return path


def dependency_path(name):
    """Apply the same production dependency policy to source and archive paths."""
    name = name.replace("\\", "/")
    parts = name.split("/")
    if not name or PureWindowsPath(name).drive or any(
        part in ("", ".", "..") or ":" in part for part in parts
    ):
        raise ValueError(f"Unsafe relative path: {name!r}")
    suffix = Path(name).suffix.lower()
    if suffix not in (".lua", ".xml") or not (
        len(parts) == 1 or parts[0] in ("Config2", "Libs", "Forever")
        or (len(parts) == 2 and parts[0] == "Data" and Path(name).suffix == ".lua")
    ):
        raise ValueError(f"Not approved production code: {name}")
    return name


def toc_source(line):
    """Resolve both supported client annotations while preserving the original TOC."""
    if "[" not in line and "]" not in line:
        return line
    entry = re.fullmatch(r"([^\[\]]+?)[ \t]+\[AllowLoadGameType[ \t]+(?:standard|camelot)\]", line)
    if not entry:
        raise ValueError(f"Unsupported or malformed TOC annotation: {line!r}")
    return entry.group(1)


def toc_dependencies(toc_bytes, read_dependency):
    """Walk annotated TOC entries and relative XML references through an injected reader."""
    selected = set()

    def visit(name):
        rel = dependency_path(name)
        if rel in selected:
            return
        contents = read_dependency(rel)
        selected.add(rel)
        if Path(rel).suffix.lower() == ".xml":
            parent = rel.rpartition("/")[0]
            for element in ET.fromstring(contents).iter():
                if element.tag.rsplit("}", 1)[-1] in ("Script", "Include"):
                    entry = element.get("file")
                    if entry:
                        # Keep '..' visible so the dependency validator can reject it.
                        visit(f"{parent}/{entry}" if parent else entry)

    for line in toc_bytes.decode("utf-8-sig").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            visit(toc_source(line))
    return selected


def select_files():
    """Select TOC/XML dependencies, approved media and required legal documents."""
    def read_dependency(name):
        path = source_file(name)
        return path.read_bytes() if path.suffix.lower() == ".xml" else None

    selected = toc_dependencies(source_file(TOC).read_bytes(), read_dependency)
    selected.add(TOC)
    check_tree(ASSETS)
    for line in ASSETS.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        path = source_file(line)
        rel = path.relative_to(ROOT)
        if rel.parent.as_posix() not in ("media/Textures", "media/icon") or path.suffix != ".tga":
            raise ValueError(f"Not approved production media: {line}")
        selected.add(rel.as_posix())
    required = {
        "media/Textures/CoinSpin.tga", "media/Textures/GoblinCounting.tga",
        "media/icon/OUS_icon_128.tga", "media/icon/OUS_banner.tga",
    }
    if not required <= selected:
        raise ValueError("Required production media absent from asset allowlist")
    for name in LEGAL_DOCUMENTS:
        selected.add(source_file(name).relative_to(ROOT).as_posix())
    return sorted(selected)


def remove_owned(path):
    """Remove only fixed staging outputs after checking their full local trees."""
    if path.parent != STAGING:
        raise ValueError(f"Not an owned staging output: {path}")
    check_tree(path)
    if path.is_dir():
        for child in path.rglob("*"):
            check_tree(child)
        shutil.rmtree(path)
    elif path.exists():
        path.unlink()


def stage():
    """Invalidate old results first; publish the manifest only after complete copying."""
    check_tree(STAGING)
    STAGING.mkdir(parents=True, exist_ok=True)
    destination = STAGING / ADDON
    work = STAGING / ".working"
    manifest = STAGING / "manifest.json"
    # No recursive deletion outside these three fixed staging-owned paths.
    for path in (manifest, destination, work):
        remove_owned(path)
    try:
        files = select_files()
        work.mkdir()
        records = []
        for name in files:
            data = source_file(name).read_bytes()
            target = work / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            records.append(record(name, data))
        work.rename(destination)
        manifest.write_text(json.dumps({"addon": ADDON, "file_count": len(files),
                                        "files": records}, indent=2) + "\n", encoding="utf-8")
    except Exception:
        for path in (manifest, destination, work):
            remove_owned(path)
        raise
    print(f"Staged {len(files)} files in {destination}")
    print(f"Manifest: {manifest}")



def digest(data):
    return hashlib.sha256(data).hexdigest()


def manifest_bytes(records):
    return (json.dumps({"addon": ADDON, "file_count": len(records), "files": records},
                       indent=2) + "\n").encode("utf-8")


def record(name, data):
    return {"path": name, "bytes": len(data), "sha256": digest(data)}


def toc_metadata(contents):
    metadata = {}
    for line in contents.decode("utf-8-sig").splitlines():
        match = re.fullmatch(r"##\s*(Version|Interface|X-Build-Date)\s*:\s*(.*?)\s*", line)
        if match:
            key, value = match.groups()
            if key in metadata:
                raise ValueError(f"Duplicate TOC metadata: {key}")
            metadata[key] = value
    version = metadata.get("Version", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][A-Za-z0-9.-]+)*", version):
        raise ValueError("Missing or unsupported TOC version")
    interfaces = metadata.get("Interface", "")
    if not re.fullmatch(r"[0-9]{5,6}(?:\s*,\s*[0-9]{5,6})*", interfaces):
        raise ValueError("Missing or invalid TOC Interface metadata")
    interfaces = [value.strip() for value in interfaces.split(",")]
    retail = [value for value in interfaces if int(value) >= 100000]
    forever = [value for value in interfaces if 16000 <= int(value) < 17000]
    return {"version": version, "build_date": metadata.get("X-Build-Date") or None,
            "interfaces": interfaces, "retail_interfaces": retail, "forever_interfaces": forever,
            "unclassified_interfaces": [v for v in interfaces if v not in retail and v not in forever]}


def production_snapshot():
    """Read the selected payload once so the manifest and ZIP use the same bytes."""
    return {name: source_file(name).read_bytes() for name in select_files()}


def release_output(directory):
    if directory is None:
        directory = ROOT / "release"
    else:
        directory = Path(os.path.abspath(directory))
        if not directory.is_relative_to(ROOT / "tmp"):
            raise ValueError("An alternate output directory must be under this checkout's tmp/")
    check_tree(directory)
    return directory


def package_file_lists(names):
    historical = {"FlightData.lua", "flightdata.lua", "Odysseus_RoutingDB.lua", "xpbar_data.lua"}
    return {
        "databases": [name for name in names if name.startswith("Data/") or name in historical],
        "legal_files": [name for name in names if name in LEGAL_DOCUMENTS],
    }


def preview_snapshot(snapshot, directory):
    metadata = toc_metadata(snapshot[TOC])
    records = [record(name, data) for name, data in snapshot.items()]
    archive = directory / f"{ADDON}-{metadata['version']}.zip"
    sidecar = archive.with_suffix(".manifest.json")
    warnings = []
    if os.path.lexists(archive) or os.path.lexists(sidecar):
        warnings.append("The archive or versioned manifest already exists. Package creation will refuse to overwrite it.")
    if not metadata["build_date"]:
        warnings.append("TOC build date is unavailable. Package creation requires it.")
    if metadata["unclassified_interfaces"]:
        warnings.append("Some Interface values could not be classified as Retail or Forever.")
    return {"metadata": metadata, "archive": str(archive), "manifest": str(sidecar),
            "file_count": len(records), "uncompressed_bytes": sum(item["bytes"] for item in records),
            "inventory_sha256": digest(manifest_bytes(records)), "files": records,
            **package_file_lists(snapshot), "warnings": warnings,
            "validation": ["Production TOC, transitive XML dependencies, approved assets and required legal files verified."]}


def external_file(path):
    """Allow explicit historical input files without following filesystem aliases."""
    path = Path(os.path.abspath(path))
    for part in (*reversed(path.parents), path):
        info = part.lstat()
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
            raise ValueError(f"Link or reparse point is not supported: {part}")
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"Expected a regular file: {path}")
    return path


def archive_entries(bundle):
    """Validate the ZIP namespace and bounded resource use before reading any entry."""
    members = {}
    spelling = {}
    directories = set()
    seen = set()
    total = 0
    infos = bundle.infolist()
    if not 1 <= len(infos) <= 10000:
        raise ValueError("Archive entry count is unsupported")
    for item in infos:
        name = item.orig_filename
        parts = name.rstrip("/").split("/")
        mode = stat.S_IFMT(item.external_attr >> 16)
        kind = stat.S_IFDIR if item.is_dir() else stat.S_IFREG
        if (name != item.filename or "\\" in name or name.endswith("//")
                or parts[0] != ADDON or (len(parts) == 1 and not item.is_dir())
                or any(not part or part in (".", "..") or part.endswith((".", " "))
                       or re.search(r'[<>:"|?*\x00-\x1f]', part)
                       or re.fullmatch(r"(?i:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])", part.split(".")[0])
                       for part in parts)):
            raise ValueError(f"Unsafe archive entry: {name!r}")
        if (mode not in (0, kind) or item.external_attr & 0x400 or item.flag_bits & 1
                or item.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                or (item.is_dir() and (item.file_size or item.CRC))):
            raise ValueError(f"Unsupported archive entry: {name!r}")
        key = "/".join(parts).casefold()
        if key in seen:
            raise ValueError(f"Duplicate archive entry: {name!r}")
        seen.add(key)
        for i in range(1, len(parts) + 1):
            prefix = "/".join(parts[:i])
            folded = prefix.casefold()
            if spelling.setdefault(folded, prefix) != prefix:
                raise ValueError(f"Archive path case collision: {name!r}")
            if i < len(parts) or item.is_dir():
                directories.add(prefix)
        if not item.is_dir():
            total += item.file_size
            if item.file_size > 64 * 1024**2 or total > 256 * 1024**2:
                raise ValueError("Archive exceeds the supported uncompressed size")
            members["/".join(parts[1:])] = item
    if any(f"{ADDON}/{name}" in directories for name in members):
        raise ValueError("Archive entry conflicts with a directory")
    return members


def check_manifest(raw, records, archive_sha256):
    expected = json.loads(raw)
    if not isinstance(expected, dict) or expected.get("addon") != ADDON or expected.get("file_count") != len(records):
        raise ValueError("Manifest addon or file count does not match the archive")
    rows = expected.get("files")
    if (not isinstance(rows, list) or len(rows) != len(records)
            or any(not isinstance(row, dict) or type(row.get("bytes")) is not int
                   or not isinstance(row.get("path"), str) for row in rows)
            or sorted(rows, key=lambda row: row["path"]) != records
            or expected.get("archive_sha256", archive_sha256) != archive_sha256):
        raise ValueError("Manifest paths, sizes, or hashes do not match the archive")


def inspect_package(archive, manifest=None, compare_source=False):
    """Validate historical archives in place, independently of today's source."""
    archive = external_file(archive)
    if archive.suffix.lower() != ".zip":
        raise ValueError("Select a ZIP archive")
    warnings = []
    with archive.open("rb") as stream, zipfile.ZipFile(stream) as bundle:
        members = archive_entries(bundle)

        def read(name, contents=True):
            if name not in members:
                raise ValueError(f"Package dependency missing or has incorrect case: {name}")
            return bundle.read(members[name]) if contents else None

        toc = read(TOC)
        metadata = toc_metadata(toc)
        dependencies = toc_dependencies(toc, lambda name: read(name, name.lower().endswith(".xml")))
        extras = members.keys() - dependencies - {TOC} - set(LEGAL_DOCUMENTS)
        for name in extras:
            path = Path(name)
            if path.parent.as_posix() not in ("media/Textures", "media/icon") or path.suffix != ".tga":
                raise ValueError(f"Unexpected package entry: {name}")
        records = [record(name, read(name)) for name in sorted(members)]
        stamps = {item.date_time for item in members.values()}
        stream.seek(0)
        hasher = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
        archive_hash = hasher.hexdigest()
        archive_size = stream.tell()
    validation = ["ZIP entries read completely with CRC verification.",
                  "Archive paths, one addon root, and supported entry types verified.",
                  "Packaged TOC metadata and exact-case TOC/XML dependencies verified."]
    if manifest is None:
        sidecar = archive.with_suffix(".manifest.json")
        if os.path.lexists(sidecar):
            manifest = sidecar
    manifest_hash = None
    if manifest is not None:
        manifest = external_file(manifest)
        with manifest.open("rb") as manifest_stream:
            raw = manifest_stream.read(16 * 1024**2 + 1)
        if len(raw) > 16 * 1024**2:
            raise ValueError("Manifest exceeds the supported size")
        check_manifest(raw, records, archive_hash)
        manifest_hash = digest(raw)
        validation.append("Manifest file membership, sizes and SHA-256 hashes verified.")
    else:
        warnings.append("Manifest unavailable. No manifest verification was performed.")
    missing_legal = set(LEGAL_DOCUMENTS) - members.keys()
    if missing_legal:
        warnings.append("Current legal files absent from this package: " + ", ".join(sorted(missing_legal)))
    source_comparison = "not performed"
    if compare_source:
        current = [record(name, data) for name, data in production_snapshot().items()]
        if current == records:
            source_comparison = "exact match"
            validation.append("Exact production inventory and byte hashes match the current checkout.")
        else:
            source_comparison = "different"
            warnings.append("The package inventory or file bytes differ from the current checkout.")
    return {"metadata": metadata, "archive": str(archive), "archive_sha256": archive_hash,
            "manifest": str(manifest) if manifest is not None else None, "manifest_sha256": manifest_hash,
            "source_comparison": source_comparison,
            "entry_timestamp": "%04d-%02d-%02d %02d:%02d:%02d" % next(iter(stamps)) if len(stamps) == 1 else None,
            "compressed_bytes": archive_size, "file_count": len(records),
            "uncompressed_bytes": sum(row["bytes"] for row in records),
            "files": records, **package_file_lists(sorted(members)), "validation": validation, "warnings": warnings}


def publish_new(source, target):
    """Publish to a new name atomically, including on an existence race."""
    if os.name == "nt":
        source.rename(target)  # Windows rename refuses an existing destination.
    else:
        os.link(source, target)  # The source remains in the temporary directory until cleanup.


def create_package(directory, expected_inventory=None):
    """Build and verify a local ZIP and sidecar, leaving fixed staging untouched."""
    check_tree(directory)
    snapshot = production_snapshot()
    plan = preview_snapshot(snapshot, directory)
    if expected_inventory and expected_inventory != plan["inventory_sha256"]:
        raise ValueError("Production files changed after preview. Review the current selection again.")
    archive, manifest = Path(plan["archive"]), Path(plan["manifest"])
    if os.path.lexists(archive) or os.path.lexists(manifest):
        raise ValueError("Archive or versioned manifest already exists. Nothing was overwritten.")
    build_date = plan["metadata"]["build_date"]
    if not build_date or not re.fullmatch(r"\d{4}\.\d{2}\.\d{2}", build_date):
        raise ValueError("ZIP creation requires X-Build-Date in YYYY.MM.DD format")
    stamp = datetime.strptime(build_date, "%Y.%m.%d")
    if not 1980 <= stamp.year <= 2107:
        raise ValueError("Build date is outside the ZIP timestamp range")
    directory.mkdir(parents=True, exist_ok=True)
    check_tree(directory)
    with tempfile.TemporaryDirectory(prefix=".ous-package-", dir=directory) as work:
        candidate = Path(work) / archive.name
        sidecar = candidate.with_suffix(".manifest.json")
        with zipfile.ZipFile(candidate, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as bundle:
            for name, data in snapshot.items():
                entry = zipfile.ZipInfo(f"{ADDON}/{name}", stamp.timetuple()[:6])
                entry.create_system = 3
                entry.external_attr = (stat.S_IFREG | 0o644) << 16
                bundle.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        sidecar.write_bytes(manifest_bytes(plan["files"]))
        report = inspect_package(candidate, sidecar)
        report["source_comparison"] = "exact match to selected source snapshot"
        report["validation"].append("Archive matches the selected source snapshot byte-for-byte.")
        identity = sidecar.stat()
        publish_new(sidecar, manifest)
        try:
            publish_new(candidate, archive)
        except OSError:
            # Remove only this operation's sidecar if it still has the same file identity.
            try:
                current = manifest.lstat()
            except FileNotFoundError:
                pass
            else:
                if os.path.samestat(identity, current):
                    manifest.unlink()
            raise
    report.update(archive=str(archive), manifest=str(manifest))
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    operation = parser.add_mutually_exclusive_group()
    operation.add_argument("--dry-run", action="store_true", help="Validate/list only; do not alter staging")
    operation.add_argument("--metadata", action="store_true", help="Print source TOC metadata as JSON")
    operation.add_argument("--preview", action="store_true", help="Print the read-only production preview as JSON")
    operation.add_argument("--create", action="store_true", help="Create a validated versioned ZIP and manifest")
    operation.add_argument("--inspect", type=Path, metavar="ZIP", help="Validate an existing ZIP in place; output JSON")
    parser.add_argument("--output-dir", type=Path, help="Override release/ with a directory under the checkout's tmp/")
    parser.add_argument("--confirm", help="Exact PACKAGE token required for ZIP creation")
    parser.add_argument("--expected-inventory", help="Bind ZIP creation to the hash returned by preview")
    parser.add_argument("--manifest", type=Path, help="Explicit historical manifest for --inspect")
    parser.add_argument("--compare-source", action="store_true", help="Compare inspected archive against today's source")
    args = parser.parse_args()
    if (args.manifest or args.compare_source) and not args.inspect:
        parser.error("--manifest and --compare-source require --inspect")
    if args.output_dir and not (args.preview or args.create):
        parser.error("--output-dir requires --preview or --create")
    if (args.confirm or args.expected_inventory) and not args.create:
        parser.error("--confirm and --expected-inventory require --create")
    try:
        if args.dry_run:
            files = select_files()
            print("\n".join(files))
            print(f"Dry run: {len(files)} files; staging unchanged.")
            return 0
        if args.metadata:
            info = toc_metadata(source_file(TOC).read_bytes())
        elif args.preview:
            info = preview_snapshot(production_snapshot(), release_output(args.output_dir))
        elif args.create:
            if args.confirm != "PACKAGE":
                raise ValueError("ZIP creation requires the exact confirmation token PACKAGE")
            info = create_package(release_output(args.output_dir), args.expected_inventory)
        elif args.inspect:
            info = inspect_package(args.inspect, args.manifest, args.compare_source)
        else:
            stage()
            return 0
        print(json.dumps(info, indent=2))
    except (OSError, ValueError, ET.ParseError, zipfile.BadZipFile, zlib.error, NotImplementedError) as error:
        print(f"Packaging failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
