import hashlib
import io
import stat
import sys
import zipfile
from contextlib import redirect_stderr
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import package_release as packager


class ProductionSelectionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        assets = self.root / "Tools/production_assets.txt"
        paths = patch.multiple(packager, ROOT=self.root, ASSETS=assets, STAGING=self.root / "release/staging")
        paths.start()
        self.addCleanup(paths.stop)
        self.approved_assets = [
            "media/Textures/CoinSpin.tga",
            "media/Textures/GoblinCounting.tga",
            "media/icon/OUS_banner.tga",
            "media/icon/OUS_icon_128.tga",
        ]
        self.write("Tools/production_assets.txt", "# approved assets\n" + "\n".join(self.approved_assets))
        for path in self.approved_assets:
            self.write(path)
        for path in packager.LEGAL_DOCUMENTS:
            self.write(path, f"Fixture for {path}\n")

    def write(self, name, content=""):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        return path

    def package_fixture(self):
        names = ("Core.lua", "Data/FlightData.lua", "Data/FlightRoutingDB.lua", "Data/ReputationDB.lua")
        text = "## Version: 2.8.4\n## Interface: 120005, 16011\n## X-Build-Date: 2026.11.20\n"
        self.write(packager.TOC, text + "\n".join(names))
        for name in names:
            self.write(name, "-- fixture: " + name)
        return names

    def test_preview_reads_metadata_and_selected_files_without_output(self):
        names = self.package_fixture()
        dest = self.root / "release"
        preview = packager.preview_snapshot(packager.production_snapshot(), dest)
        self.assertEqual(preview["metadata"]["version"], "2.8.4")
        self.assertEqual(preview["metadata"]["retail_interfaces"], ["120005"])
        self.assertEqual(preview["metadata"]["forever_interfaces"], ["16011"])
        self.assertEqual(preview["databases"], list(names[1:]))
        self.assertEqual(set(preview["legal_files"]), set(packager.LEGAL_DOCUMENTS))
        self.assertEqual(preview["file_count"], len(names) + 1 + len(self.approved_assets) + len(packager.LEGAL_DOCUMENTS))
        self.assertFalse(dest.exists())

    def test_create_deterministically_and_protect_existing_archive_and_staging(self):
        self.package_fixture()
        staging = self.write("release/staging/manifest.json", "historical sentinel")
        dest = self.root / "release"
        plan = packager.preview_snapshot(packager.production_snapshot(), dest)
        with self.assertRaisesRegex(ValueError, "changed after preview"):
            packager.create_package(dest, "0" * 64)
        self.assertFalse(Path(plan["archive"]).exists())
        result = packager.create_package(dest, plan["inventory_sha256"])
        path = Path(result["archive"])
        raw = path.read_bytes()
        manifest = Path(result["manifest"])
        original_manifest = manifest.read_bytes()
        self.assertEqual(result["archive_sha256"], packager.digest(raw))
        self.assertEqual(result["manifest_sha256"], packager.digest(original_manifest))
        with zipfile.ZipFile(path) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(archive.namelist(), [f"{packager.ADDON}/{item['path']}" for item in plan["files"]])
        repeated = packager.create_package(self.root / "tmp/repeat")
        self.assertEqual(Path(repeated["archive"]).read_bytes(), raw)
        self.assertEqual(Path(repeated["manifest"]).read_bytes(), original_manifest)
        with self.assertRaisesRegex(ValueError, "already exists"):
            packager.create_package(dest)
        self.assertEqual(path.read_bytes(), raw)
        self.assertEqual(manifest.read_bytes(), original_manifest)
        self.assertEqual(staging.read_text(encoding="utf-8"), "historical sentinel")
        self.assertFalse(list(dest.glob(".ous-package-*")))

    def test_missing_manifest_and_historical_inspection_do_not_require_current_layout(self):
        self.package_fixture()
        archive = self.root / "archive.zip"
        with zipfile.ZipFile(archive, "w") as bundle:
            bundle.writestr(f"{packager.ADDON}/{packager.TOC}",
                            "## Version: 1.0.0\n## Interface: 120005\nFlightData.lua")
            bundle.writestr(f"{packager.ADDON}/FlightData.lua", "-- legacy")
        report = packager.inspect_package(archive)
        self.assertEqual(report["metadata"]["version"], "1.0.0")
        self.assertEqual(report["databases"], ["FlightData.lua"])
        self.assertIsNone(report["manifest_sha256"])
        self.assertIn("Manifest unavailable", " ".join(report["warnings"]))
        self.assertEqual(report["source_comparison"], "not performed")
        compared = packager.inspect_package(archive, compare_source=True)
        self.assertEqual(compared["source_comparison"], "different")

    def test_manifest_mismatch_and_crc_corruption_are_rejected(self):
        self.package_fixture()
        report = packager.create_package(self.root / "release")
        archive = Path(report["archive"])
        manifest = Path(report["manifest"])
        self.assertEqual(packager.inspect_package(archive, compare_source=True)["source_comparison"], "exact match")
        content = json.loads(manifest.read_bytes())
        content["files"][0]["sha256"] = "0" * 64
        manifest.write_text(json.dumps(content), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Manifest paths, sizes, or hashes"):
            packager.inspect_package(archive)

        damaged = self.root / "damaged.zip"
        payload = b"-- uncompressed identifiable payload"
        with zipfile.ZipFile(damaged, "w") as bundle:
            bundle.writestr(f"{packager.ADDON}/{packager.TOC}", (self.root / packager.TOC).read_bytes())
            for file in ("Core.lua", "Data/FlightData.lua", "Data/FlightRoutingDB.lua", "Data/ReputationDB.lua"):
                bundle.writestr(f"{packager.ADDON}/{file}", payload)
        damaged.write_bytes(damaged.read_bytes().replace(payload, b"x" + payload[1:], 1))
        with self.assertRaisesRegex(zipfile.BadZipFile, "CRC"):
            packager.inspect_package(damaged)

    def test_unsafe_and_unrelated_entries_are_rejected(self):
        self.package_fixture()
        for name, message in (
            ("../escape.lua", "Unsafe archive entry"),
            (f"{packager.ADDON}/../escape.lua", "Unsafe archive entry"),
            (f"{packager.ADDON}/Data/NUL.lua", "Unsafe archive entry"),
            (f"{packager.ADDON}/core.lua", "Duplicate archive entry"),
            (f"{packager.ADDON}/Core.lua/hiding.lua", "conflicts with a directory"),
            (f"{packager.ADDON}/Tools/dev.py", "Unexpected package entry"),
            (f"{packager.ADDON}/Symlink.lua", "Unsupported archive entry"),
        ):
            with self.subTest(name=name):
                entry = zipfile.ZipInfo(name)
                if name.endswith("/Symlink.lua"):
                    entry.create_system = 3
                    entry.external_attr = (stat.S_IFLNK | 0o777) << 16
                path = self.root / "unsafe.zip"
                with zipfile.ZipFile(path, "w") as bundle:
                    for member in packager.select_files():
                        bundle.write(self.root / member, f"{packager.ADDON}/{member}")
                    bundle.writestr(entry, "-- unexpected")
                with self.assertRaisesRegex(ValueError, message):
                    packager.inspect_package(path)

    def test_raw_backslash_entry_is_rejected(self):
        path = self.root / "backslash.zip"
        member = f"{packager.ADDON}/Untrusted.lua".encode()
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(member.decode(), "-- fixture")
        path.write_bytes(path.read_bytes().replace(member, member.replace(b"/", b"\\")))
        with self.assertRaisesRegex(ValueError, "Unsafe archive entry"):
            packager.inspect_package(path)

    def test_destination_race_preserves_competing_archive_and_cleans_owned_sidecar(self):
        self.package_fixture()
        dest = self.root / "release"
        preview = packager.preview_snapshot(packager.production_snapshot(), dest)
        publish = packager.publish_new

        def competing_archive(source, target):
            if target.suffix == ".zip":
                target.write_bytes(b"competing archive")
            publish(source, target)

        with patch.object(packager, "publish_new", side_effect=competing_archive):
            with self.assertRaises(FileExistsError):
                packager.create_package(dest)
        self.assertEqual(Path(preview["archive"]).read_bytes(), b"competing archive")
        self.assertFalse(Path(preview["manifest"]).exists())
        self.assertFalse(list(dest.glob(".ous-package-*")))

    def test_unapproved_confirmation_and_destination_are_read_only(self):
        self.package_fixture()
        for args in (["--create", "--confirm", "package"],
                     ["--create", "--confirm", "PACKAGE", "--output-dir", str(self.root / "other")]):
            with patch.object(sys, "argv", ["package_release.py", *args]), redirect_stderr(io.StringIO()):
                self.assertEqual(packager.main(), 1)
        self.assertFalse((self.root / "release").exists())
        self.assertFalse((self.root / "other").exists())

    def test_selects_both_clients_and_transitive_xml_dependencies(self):
        direct_entries = {
            "Core.lua": "",
            "Data/FlightData.lua": "",
            "Data/FlightRoutingDB.lua": "",
            "Data/ReputationDB.lua": "",
            "Libs/Library.xml": "",
            "xpbar_delves.lua": " [AllowLoadGameType standard]",
            "Config2/OUS2Page_Delves.lua": " [AllowLoadGameType standard]",
            "Forever/FlightMapForever.lua": " [AllowLoadGameType camelot]",
            "Config2/OUS2Page_FlightMapForever.lua": " [AllowLoadGameType camelot]",
        }
        toc_lines = ["## Interface: 120107, 16001", "", "# [ignored comment]"]
        for path, annotation in direct_entries.items():
            toc_lines.append(path.replace("/", "\\") + annotation)
            self.write(path)
        toc = self.root / packager.TOC
        original_toc = "\r\n".join(toc_lines).encode("utf-8")
        toc.write_bytes(original_toc)
        self.write("Libs/Library.xml", '<Ui><Include file="More.xml"/><Script file="Init.lua"/></Ui>')
        self.write("Libs/More.xml", '<Ui><Script file="Nested.lua"/></Ui>')
        self.write("Libs/Init.lua")
        self.write("Libs/Nested.lua")
        for path in ("FlightData.lua", "Odysseus_RoutingDB.lua", "xpbar_data.lua", "Data/Unreferenced.lua"):
            self.write(path, "-- Not listed in the TOC")
        self.write("Forever/Unreferenced.lua")
        self.write("Documentation/Research/Probe.lua")
        self.write("Documentation/Unapproved.md")
        self.write("Licenses/Unapproved.txt")
        self.write("Tools/test_package_release.py")
        self.write("media/Textures/Unapproved.tga")

        expected = set(direct_entries) | set(self.approved_assets) | set(packager.LEGAL_DOCUMENTS) | {
            packager.TOC, "Libs/More.xml", "Libs/Init.lua", "Libs/Nested.lua",
        }
        self.assertEqual(packager.select_files(), sorted(expected))
        self.assertEqual(toc.read_bytes(), original_toc)

    def test_requires_each_approved_legal_document(self):
        self.write(packager.TOC)
        for name in packager.LEGAL_DOCUMENTS:
            with self.subTest(name=name):
                path = self.root / name
                contents = path.read_bytes()
                path.unlink()
                try:
                    with self.assertRaisesRegex(ValueError, "Missing required file"):
                        packager.select_files()
                finally:
                    path.write_bytes(contents)

    def test_includes_legal_documents_in_fixture_manifest(self):
        self.write(packager.TOC)
        packager.stage()
        manifest_path = packager.STAGING / "manifest.json"
        manifest = json.loads(manifest_path.read_bytes())
        records = {record["path"]: record for record in manifest["files"]}
        self.assertIn("LICENSE", records)
        self.assertEqual(manifest["file_count"], len(self.approved_assets) + len(packager.LEGAL_DOCUMENTS) + 1)
        for name in packager.LEGAL_DOCUMENTS:
            with self.subTest(name=name):
                source = (self.root / name).read_bytes()
                target = packager.STAGING / packager.ADDON / name
                self.assertEqual(target.read_bytes(), source)
                self.assertEqual(records[name]["bytes"], len(source))
                self.assertEqual(records[name]["sha256"], hashlib.sha256(source).hexdigest())

    def test_requires_exact_legal_document_capitalization(self):
        self.write(packager.TOC)
        name = "THIRD_PARTY_NOTICES.md"
        temporary = (self.root / name).rename(self.root / "notice.tmp")
        temporary.rename(self.root / name.lower())
        with self.assertRaisesRegex(ValueError, "Path case mismatch|Missing required file"):
            packager.select_files()

    def test_extracts_path_with_spaces(self):
        self.assertEqual(packager.toc_source(r"Config2\Shared Page.lua"), r"Config2\Shared Page.lua")
        self.assertEqual(
            packager.toc_source("Config2\\Shared Page.lua\t[AllowLoadGameType camelot]"),
            r"Config2\Shared Page.lua",
        )

    def test_rejects_malformed_and_unsupported_annotations(self):
        self.write("Core.lua")
        for suffix in (
            " [AllowLoadGameType]",
            " [AllowLoadGameType camelot",
            " [AllowLoadGameType mainline]",
            " [OtherAnnotation standard]",
            " [AllowLoadGameType standard] [AllowLoadGameType camelot]",
            " [AllowLoadGameType standard] trailing",
            "[AllowLoadGameType standard]",
        ):
            with self.subTest(suffix=suffix):
                self.write(packager.TOC, f"Core.lua{suffix}")
                with self.assertRaisesRegex(ValueError, "Unsupported or malformed TOC annotation"):
                    packager.select_files()

    def test_rejects_missing_annotated_source(self):
        self.write(packager.TOC, "Forever/Missing.lua [AllowLoadGameType camelot]")
        with self.assertRaisesRegex(ValueError, "Missing required file: Forever/Missing.lua"):
            packager.select_files()

    def test_rejects_path_traversal_in_toc_and_xml(self):
        self.write(packager.TOC, r"Forever\..\Core.lua [AllowLoadGameType camelot]")
        with self.assertRaisesRegex(ValueError, "Unsafe relative path"):
            packager.select_files()

        self.write(packager.TOC, "Libs/Library.xml")
        self.write("Libs/Library.xml", '<Ui><Script file="../Core.lua"/></Ui>')
        with self.assertRaisesRegex(ValueError, "Unsafe relative path"):
            packager.select_files()

    def test_rejects_referenced_research(self):
        self.write("Documentation/Research/Probe.lua")
        self.write(packager.TOC, "Documentation/Research/Probe.lua [AllowLoadGameType camelot]")
        with self.assertRaisesRegex(ValueError, "Not approved production code"):
            packager.select_files()
