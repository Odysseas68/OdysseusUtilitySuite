import hashlib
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
