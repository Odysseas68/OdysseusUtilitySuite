"""Exercise deployment and recovery only in isolated Windows fixture directories."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import deploy_addon as deploy
import package_release as pack


TOC = b"## Version: 1.1.2\n## Interface: 120107, 16001\n## X-Build-Date: 2026.12.09\nCore.lua\nSame.lua\nData/FlightData.lua\n"
PAYLOAD = {pack.TOC: TOC, "Core.lua": b"-- new", "Same.lua": b"-- same", "Data/FlightData.lua": b"-- data"}
OLD_TOC = b"## Version: 1.1.0\n## Interface: 120107, 16001\nCore.lua\nSame.lua\nObsolete.lua\n"


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="OUS deployment fixture ")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.fixture = self.root / "tmp/ous-deploy-fixtures/workspace"
        self.state = self.root / "tmp/ous-deploy"
        self.game = self.root / "protected actual installation"
        settings = patch.multiple(deploy, ROOT=self.root, GAME=self.game)
        settings.start()
        self.addCleanup(settings.stop)
        process = patch.object(deploy, "process_names", return_value=["System", "python.exe"])
        process.start()
        self.addCleanup(process.stop)
        self.live = {}
        self.sentinels = {}
        for client, folder in deploy.CLIENTS.items():
            root = self.fixture / folder
            addons = root / "Interface/AddOns"
            addons.mkdir(parents=True)
            self.live[client] = addons / pack.ADDON
            (root / "interface.txt").write_text("120107" if client == "retail" else "16001", encoding="ascii")
            for name in ("WTF/Account/settings.lua", "Interface/AddOns/Unrelated/module.lua",
                         "Interface/client.marker"):
                marker = root / name
                marker.parent.mkdir(parents=True, exist_ok=True)
                marker.write_bytes(b"untouched")
                self.sentinels[marker] = b"untouched"
        self.archive = self.root / "example package.zip"
        self.manifest = self.archive.with_suffix(".manifest.json")
        self.save_package(PAYLOAD)
        self.addCleanup(self.assert_protected)

    def assert_protected(self):
        for path, data in self.sentinels.items():
            self.assertEqual(path.read_bytes(), data, path)
        self.assertFalse(self.game.exists())

    def save_package(self, files, extra=None):
        with zipfile.ZipFile(self.archive, "w") as archive:
            for name, data in files.items():
                archive.writestr(f"{pack.ADDON}/{name}", data)
            if extra:
                archive.writestr(extra, b"unsafe")
        self.manifest.write_bytes(pack.manifest_bytes([pack.record(name, data) for name, data in sorted(files.items())]))

    def old_install(self, client="retail", development=False):
        root = self.live[client]
        root.mkdir()
        (root / pack.TOC).write_bytes(OLD_TOC)
        (root / "Core.lua").write_bytes(b"-- old")
        (root / "Same.lua").write_bytes(PAYLOAD["Same.lua"])
        (root / "Obsolete.lua").write_bytes(b"-- old")
        if development:
            (root / ".git/objects").mkdir(parents=True)
            (root / ".git/config").write_bytes(b"synthetic config")
            (root / ".gitignore").write_bytes(b"Notes/")
            (root / "Notes").mkdir()
            (root / "Notes/ignored.txt").write_bytes(b"notes")
            (root / ".hidden").write_bytes(b"hidden")
        return deploy.inventory(root)

    def preview(self, client="retail", migration=False):
        return deploy.deploy_preview(client, self.fixture, self.archive, self.manifest, migration)[0]

    def deploy(self, plan, client="retail", migration=False, token="DEPLOY", preservation=None):
        return deploy.deploy(client, self.fixture, self.archive, self.manifest, migration, token,
                             plan["plan_sha256"], preservation)

    def first(self, result):
        self.assertEqual(result["status"], "verified", result)
        return result["targets"][0]

    def test_preview_is_read_only_and_classifies_hashes(self):
        current = self.old_install()
        plan = self.preview()
        view = plan["targets"][0]
        self.assertEqual(view["installed"], current)
        self.assertEqual(view["changes"], {"new": ["Data/FlightData.lua"], "modified": ["Core.lua", pack.TOC],
                                          "unchanged": ["Same.lua"], "obsolete": ["Obsolete.lua"], "unexpected": []})
        self.assertFalse(self.state.exists())
        self.assertTrue(view["backup_required"])

    def test_replacement_and_verified_full_backup(self):
        current = self.old_install()
        result = self.first(self.deploy(self.preview()))
        path, journal, backup = deploy.backup_report("retail", self.fixture, result["id"])
        self.assertEqual(backup["inventory"], current)
        self.assertEqual(deploy.inventory(path / "original"), current)
        self.assertEqual(journal["phase"], "verified")
        self.assertEqual((self.live["retail"] / "Core.lua").read_bytes(), PAYLOAD["Core.lua"])
        self.assertFalse((self.live["retail"] / "Obsolete.lua").exists())
        self.assertTrue(deploy.review_installed("retail", self.fixture, self.archive, self.manifest)["targets"][0]["package_match"])

    def test_fresh_install_and_approved_fresh_rollback(self):
        result = self.first(self.deploy(self.preview()))
        self.assertIsNone(result["backup_path"])
        identifier = result["id"]
        plan = deploy.rollback_preview("retail", self.fixture, identifier)
        with self.assertRaisesRegex(ValueError, "ROLLBACK"):
            deploy.rollback("retail", self.fixture, identifier, "rollback", plan["plan_sha256"])
        target = self.live["retail"]
        extra = target / "unexpected.txt"
        extra.write_bytes(b"protect me")
        plan = deploy.rollback_preview("retail", self.fixture, identifier)
        self.assertIn("requires the exact installation", " ".join(plan["blockers"]))
        extra.unlink()
        plan = deploy.rollback_preview("retail", self.fixture, identifier)
        restored = deploy.rollback("retail", self.fixture, identifier, "ROLLBACK", plan["plan_sha256"])
        self.assertEqual(restored["status"], "verified", restored)
        self.assertFalse(target.exists())
        self.assertTrue(Path(restored["backup_path"]).is_dir())

    def test_package_must_have_matching_manifest(self):
        self.manifest.unlink()
        with self.assertRaisesRegex(ValueError, "matching manifest"):
            deploy.validated_package(self.archive, None)
        self.manifest.write_bytes(pack.manifest_bytes([]))
        with self.assertRaisesRegex(ValueError, "Manifest"):
            self.preview()

    def test_unsafe_archive_and_case_collision(self):
        for name in ("../escape.lua", f"{pack.ADDON}/core.lua"):
            with self.subTest(name=name):
                self.save_package(PAYLOAD, extra=name)
                with self.assertRaisesRegex(ValueError, "Unsafe archive entry|Duplicate archive entry"):
                    self.preview()
        self.assertFalse(self.state.exists())

    def test_unsafe_fixture_paths_and_reparse_components(self):
        with self.assertRaisesRegex(ValueError, "direct fixture directory"):
            deploy.target_info("retail", self.fixture / "_retail_")
        with self.assertRaisesRegex(ValueError, "direct fixture directory"):
            deploy.target_info("retail", self.root)
        original = Path.lstat
        addons = self.live["retail"].parent

        def redirected(path):
            result = original(path)
            if path == addons:
                return type("Reparse", (), {"st_mode": result.st_mode, "st_file_attributes": 0x400})()
            return result

        with patch.object(Path, "lstat", redirected):
            with self.assertRaisesRegex(ValueError, "Redirected path"):
                self.preview()

    def test_incompatible_target_is_blocked_even_for_both(self):
        marker = self.fixture / "_forever_/interface.txt"
        marker.write_text("16002", encoding="ascii")
        plan = self.preview("both")
        self.assertIn("forever 16002", " ".join(plan["blockers"]))
        with self.assertRaisesRegex(ValueError, "does not support"):
            self.deploy(plan, client="both")
        self.assertFalse(self.live["retail"].exists())

    def test_process_running_or_uncertain_blocks_mutation(self):
        cases = (({"return_value": ["Wow.exe"]}, "running"),
                 ({"return_value": ["WowOther.exe"]}, "uncertain"),
                 ({"side_effect": OSError("access denied")}, "uncertain"))
        for behavior, status in cases:
            with self.subTest(status=status), patch.object(deploy, "process_names", **behavior):
                plan = self.preview()
                self.assertEqual(plan["running_clients"]["status"], status)
                with self.assertRaisesRegex(ValueError, "Running-client check"):
                    self.deploy(plan)
        self.assertFalse(self.state.exists())

    def test_missing_or_incorrect_confirmation_is_read_only(self):
        plan = self.preview()
        for token in ("", "deploy", "DEPLOY "):
            with self.subTest(token=token), self.assertRaisesRegex(ValueError, "exact confirmation DEPLOY"):
                self.deploy(plan, token=token)
        self.assertFalse(self.state.exists())

    def test_review_is_bound_to_archive_and_manifest(self):
        plan = self.preview()
        with zipfile.ZipFile(self.archive, "a") as archive:
            archive.comment = b"changed container bytes with identical production files"
        with self.assertRaisesRegex(ValueError, "Reviewed inputs changed"):
            self.deploy(plan)
        plan = self.preview()
        with self.manifest.open("ab") as stream:
            stream.write(b"\n")
        with self.assertRaisesRegex(ValueError, "Reviewed inputs changed"):
            self.deploy(plan)

    def test_changed_installation_refuses_previous_plan(self):
        self.old_install()
        plan = self.preview()
        (self.live["retail"] / "Core.lua").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "Reviewed inputs changed"):
            self.deploy(plan)
        self.assertFalse(self.state.exists())

    def test_backup_failure_precedes_target_mutation(self):
        before = self.old_install()
        plan = self.preview()
        with patch.object(deploy, "copy_tree", side_effect=OSError("backup blocked")):
            result = self.deploy(plan)
        self.assertEqual(result["status"], "failed")
        self.assertEqual(result["targets"][0]["recovery"], "cancelled")
        self.assertEqual(deploy.inventory(self.live["retail"]), before)

    def test_running_client_is_rechecked_after_preparation_before_mutation(self):
        before = self.old_install()
        plan = self.preview()
        copy_tree = deploy.copy_tree
        running = False

        def copy_then_start(source, destination, expected):
            nonlocal running
            copy_tree(source, destination, expected)
            running = True

        with patch.object(deploy, "copy_tree", copy_then_start), patch.object(
            deploy, "process_names", side_effect=lambda: ["Wow.exe"] if running else ["System"]
        ):
            result = self.deploy(plan)
        self.assertEqual(result["status"], "failed")
        self.assertIn("Running-client check running", result["targets"][0]["error"])
        self.assertEqual(deploy.inventory(self.live["retail"]), before)

    def test_recovery_does_not_move_an_identical_external_installation(self):
        plan = self.preview()
        target = self.live["retail"]
        prepare = deploy.prepare_package

        def external_install(stage, report):
            prepare(stage, report)
            target.mkdir()
            for name, data in PAYLOAD.items():
                path = target / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)

        with patch.object(deploy, "prepare_package", external_install):
            failed = self.deploy(plan)["targets"][0]
        self.assertEqual(failed["recovery"], "required", failed)
        self.assertTrue(target.is_dir())
        self.assertFalse(Path(failed["recovery_paths"]["displaced"]).exists())

    def test_existing_backup_transaction_directory_cannot_be_overwritten(self):
        identifier = "a" * 32
        plan = self.preview()
        directory = self.state / "retail" / identifier
        directory.mkdir(parents=True)
        (directory / "sentinel").write_bytes(b"existing")
        with patch.object(deploy.uuid, "uuid4", return_value=type("ID", (), {"hex": identifier})()):
            with self.assertRaisesRegex(OSError, "transaction.json"):
                self.deploy(plan)
        self.assertEqual((directory / "sentinel").read_bytes(), b"existing")

    def test_development_migration_requires_bound_approval_and_preserves_everything(self):
        initial = self.old_install(development=True)
        normal = self.preview()
        self.assertIn("DEVELOPMENT WORKSPACE", " ".join(normal["blockers"]))
        with self.assertRaisesRegex(ValueError, "DEVELOPMENT WORKSPACE"):
            self.deploy(normal)
        plan = self.preview(migration=True)
        with self.assertRaisesRegex(ValueError, "separate approval"):
            self.deploy(plan, migration=True, preservation="other")
        published = self.first(self.deploy(plan, migration=True, preservation=plan["plan_sha256"]))
        self.assertEqual(deploy.inventory(Path(published["backup_path"])), initial)
        self.assertEqual(deploy.inventory(Path(published["original_path"])), initial)
        self.assertEqual({p.name for p in self.live["retail"].parent.iterdir()}, {pack.ADDON, "Unrelated"})

    def test_unexpected_and_protected_data_fail_closed(self):
        self.old_install()
        unexpected = self.live["retail"] / "notes.txt"
        unexpected.write_bytes(b"do not replace")
        plan = self.preview()
        self.assertEqual(plan["targets"][0]["changes"]["unexpected"], ["notes.txt"])
        with self.assertRaisesRegex(ValueError, "Unexpected files"):
            self.deploy(plan)
        (self.live["retail"] / "SavedVariables").mkdir()
        with self.assertRaisesRegex(ValueError, "protected data"):
            self.preview()

    def test_failed_second_rename_restores_original(self):
        before = self.old_install()
        plan = self.preview()
        rename = Path.rename

        def fail_candidate(path, dst):
            if path.name == "candidate":
                raise OSError("injected replacement failure")
            return rename(path, dst)

        with patch.object(Path, "rename", fail_candidate):
            result = self.deploy(plan)
        self.assertEqual(result["status"], "failed")
        self.assertEqual(result["targets"][0]["recovery"], "recovered")
        self.assertEqual(deploy.inventory(self.live["retail"]), before)

    def test_interruption_after_original_rename_and_explicit_recovery(self):
        before = self.old_install()
        plan = self.preview()
        write_state = deploy.write_state

        def interrupt(directory, journal, phase):
            if phase == "original_preserved":
                raise KeyboardInterrupt
            return write_state(directory, journal, phase)

        with patch.object(deploy, "write_state", interrupt), self.assertRaises(KeyboardInterrupt):
            self.deploy(plan)
        self.assertFalse(self.live["retail"].exists())
        states = deploy.backups("retail", self.fixture)
        identifier = states[0]["id"]
        self.assertIn("Unfinished transaction", " ".join(self.preview()["blockers"]))
        observed = deploy.recovery_preview("retail", self.fixture, identifier)
        restored = deploy.recover("retail", self.fixture, identifier, "RECOVER", observed["plan_sha256"])
        self.assertEqual(restored["recovery"], "recovered")
        self.assertEqual(deploy.inventory(self.live["retail"]), before)

    def test_rollback_restores_existing_and_keeps_selected_backup(self):
        before = self.old_install()
        result = self.first(self.deploy(self.preview()))
        plan = deploy.rollback_preview("retail", self.fixture, result["id"])
        rolled = deploy.rollback("retail", self.fixture, result["id"], "ROLLBACK", plan["plan_sha256"])
        self.assertEqual(rolled["status"], "verified", rolled)
        self.assertEqual(deploy.inventory(self.live["retail"]), before)
        self.assertEqual(deploy.inventory(Path(result["backup_path"])), before)
        self.assertEqual((Path(rolled["backup_path"]) / "Core.lua").read_bytes(), PAYLOAD["Core.lua"])

    def test_corrupted_and_cross_target_backup_refused(self):
        self.old_install()
        row = self.first(self.deploy(self.preview()))
        with self.assertRaises(OSError):
            deploy.rollback_preview("forever", self.fixture, row["id"])
        (Path(row["backup_path"]) / "Core.lua").write_bytes(b"corrupted")
        with self.assertRaisesRegex(ValueError, "membership, sizes or hashes differ"):
            deploy.rollback_preview("retail", self.fixture, row["id"])

    def test_both_target_partial_failure_does_not_revert_first(self):
        self.old_install()
        before_forever = self.old_install("forever")
        plan = self.preview("both")
        rename = Path.rename

        def fail_forever(path, dst):
            if path.name == "candidate" and dst == self.live["forever"]:
                raise OSError("forever rename failed")
            return rename(path, dst)

        with patch.object(Path, "rename", fail_forever):
            result = self.deploy(plan, client="both")
        self.assertEqual(result["status"], "partial", result)
        self.assertEqual([row["status"] for row in result["targets"]], ["verified", "failed"])
        self.assertEqual(deploy.inventory(self.live["forever"]), before_forever)
        self.assertEqual((self.live["retail"] / "Core.lua").read_bytes(), PAYLOAD["Core.lua"])

    def test_post_install_verification_failure_preserves_candidate_and_recovers(self):
        before = self.old_install()
        plan = self.preview()
        verify = deploy.verify_tree
        target = self.live["retail"]

        def reject_after_install(path, expected):
            if path == target and (path / "Core.lua").read_bytes() == PAYLOAD["Core.lua"]:
                raise OSError("injected post-install verification failure")
            verify(path, expected)

        with patch.object(deploy, "verify_tree", reject_after_install):
            result = self.deploy(plan)
        row = result["targets"][0]
        self.assertEqual(row["recovery"], "recovered", row)
        self.assertEqual(deploy.inventory(target), before)
        self.assertTrue(Path(row["recovery_paths"]["displaced"]).is_dir())


if __name__ == "__main__":
    unittest.main()
