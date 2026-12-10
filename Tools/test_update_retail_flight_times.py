"""Offline regression tests for the Retail flight timing candidate workflow."""

from argparse import Namespace
from contextlib import redirect_stdout, redirect_stderr
import io
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import update_retail_flight_times as tool


class TimingMergeTests(unittest.TestCase):
    def test_existing_merge_new_records_and_zero_durations(self):
        baseline = {("A", "B"): 20, ("A, Area", "B, Place"): 0, ("A", "C"): 22,
                    ("D", "E"): 30, ("X", "Y"): 0}
        updates = {("D", "E"): 0, ("D", "F"): 10, ("D", "G"): 0, ("A", "C"): 23}
        merged, ambiguous, transfers, replacements = tool.merge_timings(baseline, updates)
        self.assertEqual(merged, {("A, Area", "B, Place"): 20, ("A", "C"): 23,
                                  ("D", "E"): 30, ("D", "F"): 10})
        self.assertFalse(ambiguous)
        self.assertEqual(len(transfers), 1)
        self.assertFalse(replacements)
        self.assertEqual(len(tool.change_report(baseline, merged)["removed"]), 2)
        self.assertEqual(tool.parse_timings(tool.render_timings(merged), wrapped=True), (merged, 0))

    def test_legacy_duplicate_leaves_measured_modern_duration(self):
        timings = {("A", "B"): 20, ("A, Area", "B, Place"): 40}
        merged, ambiguous, transfers, replacements = tool.merge_timings(timings, {})
        self.assertEqual(merged, {("A, Area", "B, Place"): 40})
        self.assertFalse(ambiguous or transfers)
        self.assertEqual(replacements, [{
            "legacy_start": "A", "legacy_destination": "B", "legacy_seconds": 20,
            "replacement_start": "A, Area", "replacement_destination": "B, Place", "replacement_seconds": 40,
        }])

    def test_ambiguous_starts_destinations_and_legacy_aliases(self):
        for other in (("A, Other", "C, Place"), ("A, Area", "B, Other"), ("A", "B, Other")):
            with self.subTest(other=other):
                timings = {("A", "B"): 30, ("A, Area", "B, Place"): 10, other: 20}
                merged, ambiguous, transfers, replacements = tool.merge_timings(timings, {})
                self.assertEqual(merged, timings)
                self.assertTrue(ambiguous)
                self.assertFalse(transfers or replacements)

    def test_escaped_names_and_identical_duplicates(self):
        data = br'["A\\B"] = {["C\"D"] = 17, ["C\"D"] = 17,},'
        routes, count = tool.parse_timings(data, wrapped=False)
        self.assertEqual((routes, count), ({("A\\B", 'C"D'): 17}, 1))
        self.assertEqual(tool.parse_timings(tool.render_timings(routes), wrapped=True), (routes, 0))

    def test_malformed_incomplete_duplicate_and_partial_input(self):
        for data in (b'', b'["A"] = {["B"] = 3,',
                     b'["A"] = {["B"] = 3, ["B"] = 4,},', b'["A"] = {["B"] = 3.5,},',
                     b'["A"] = {["B"] = 3,}, unexpected()', b'["A"] = {["B"] = 3 ["C"] = 4,},',
                     b'SFT_FlightData = {["A"] = {["B"] = 3,},} extra',
                     b'--[[\n["A"] = {["B"] = 3,},'):
            with self.subTest(data=data), self.assertRaises(ValueError):
                tool.parse_timings(data, wrapped=False)


class TimingWorkflowTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.production = root / tool.PRODUCTION.relative_to(tool.ROOT)
        self.production.parent.mkdir()
        self.workspace = root / "tmp" / "ous-data" / "retail-flight-times"
        self.input = self.workspace / "inputs" / "export.txt"
        self.input.parent.mkdir(parents=True)
        self.raw = b'-- Exported on 2026-12-09\n["A"] = {["B"] = 15, ["C"] = 40,},\n'
        self.baseline = b'SFT_FlightData = {["A"] = {["B"] = 5,},}\r\n'
        self.production.write_bytes(self.baseline)
        self.input.write_bytes(self.raw)
        patches = patch.multiple(tool, PRODUCTION=self.production, WORKSPACE=self.workspace)
        patches.start()
        self.addCleanup(patches.stop)
        self.compiler = shutil.which("luac5.1") or shutil.which("luac")
        if not self.compiler:
            self.fail("Tests require a Lua 5.1 compiler on PATH")

    def generate(self, **overrides):
        args = {"input": self.input, "client": "retail", "build": None, "locale": None, "luac": self.compiler}
        before = set(self.workspace.glob("candidates/*/review.json"))
        with redirect_stdout(io.StringIO()):
            tool.generate(Namespace(**{**args, **overrides}))
        report_path, = set(self.workspace.glob("candidates/*/review.json")) - before
        return report_path.with_name(tool.CANDIDATE_NAME), json.loads(report_path.read_bytes())

    def approval(self):
        candidate, report = self.generate()
        return Namespace(candidate=candidate, candidate_sha256=report["candidate_sha256"],
                         baseline_sha256=report["baseline_sha256"], luac=self.compiler,
                         confirm_production=True)

    def test_generation_preserves_inputs_and_reports_unknown_provenance(self):
        candidate, report = self.generate()
        self.assertEqual(self.input.read_bytes(), self.raw)
        self.assertEqual(self.production.read_bytes(), self.baseline)
        self.assertEqual(report["baseline_sha256"], tool.sha256(self.baseline))
        self.assertEqual(report["candidate_sha256"], tool.sha256(candidate.read_bytes()))
        self.assertEqual(report["provenance"]["source"], "operator-declared")
        self.assertFalse(report["provenance"]["independently_verified"])
        self.assertEqual((report["provenance"]["build"], report["provenance"]["locale"]), ("unknown", "unknown"))
        self.assertEqual(report["changes"]["updated"], [{"start": "A", "destination": "B", "before": 5, "after": 15}])
        self.assertEqual(report["changes"]["added"], [{"start": "A", "destination": "C", "seconds": 40}])
        self.assertFalse(report["changes"]["removed"])

    def test_generated_replacement_exists_with_reported_duration(self):
        self.input.write_bytes(b'["A, Area"] = {["B, Place"] = 15,},')
        candidate, report = self.generate()
        row, = report["legacy_replacements"]
        self.assertEqual((row["legacy_start"], row["legacy_destination"], row["legacy_seconds"]), ("A", "B", 5))
        final, _ = tool.parse_timings(candidate.read_bytes(), wrapped=True)
        self.assertEqual(final[(row["replacement_start"], row["replacement_destination"])], row["replacement_seconds"])
        self.assertEqual(row["replacement_seconds"], 15)
        self.assertFalse(report["legacy_transfers"] or report["ambiguous_short_names"])
        self.assertEqual(len(report["changes"]["added"]), 1)
        self.assertEqual(len(report["changes"]["removed"]), 1)
        self.assertFalse(report["changes"]["updated"])

    def test_declared_build_locale_and_retail_header(self):
        self.input.write_bytes(b"-- Client: Retail\n" + self.raw)
        _, report = self.generate(build="example-build", locale="enUS")
        self.assertEqual((report["provenance"]["build"], report["provenance"]["locale"]), ("example-build", "enUS"))

    def test_missing_and_forever_cli_declarations_are_rejected(self):
        for extra in ([], ["--client", "forever"]):
            with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as failure:
                tool.main(["generate", "--input", str(self.input), *extra])
            self.assertEqual(failure.exception.code, 2)
        self.input.write_bytes(b"-- Client: Forever\n" + self.raw)
        with self.assertRaisesRegex(ValueError, "non-Retail"):
            self.generate()
        self.assertEqual(self.production.read_bytes(), self.baseline)
        self.assertFalse((self.workspace / "candidates").exists())

    def test_stale_baseline_and_modified_candidate_reject(self):
        args = self.approval()
        changed = self.baseline + b"-- edited\n"
        self.production.write_bytes(changed)
        with self.assertRaisesRegex(ValueError, "baseline changed"):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), changed)
        self.production.write_bytes(self.baseline)
        args.candidate.write_bytes(args.candidate.read_bytes() + b"-- edited\n")
        with self.assertRaisesRegex(ValueError, "hashes"):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), self.baseline)
        self.assertFalse((self.workspace / "backups").exists())

    def test_promotion_requires_approval_and_replaces_atomically(self):
        args = self.approval()
        args.confirm_production = False
        with self.assertRaisesRegex(ValueError, "explicit"):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), self.baseline)
        args.confirm_production = True
        with patch.object(tool.os, "replace", wraps=tool.os.replace) as replace, redirect_stdout(io.StringIO()):
            tool.promote(args)
        replace.assert_called_once()
        temporary, target = replace.call_args.args
        self.assertEqual(temporary.parent, target.parent)
        self.assertEqual(target, self.production)
        self.assertEqual(self.production.read_bytes(), args.candidate.read_bytes())
        backup, = (self.workspace / "backups").iterdir()
        self.assertEqual(backup.read_bytes(), self.baseline)
        self.assertEqual(self.input.read_bytes(), self.raw)

    def seed_backups(self):
        directory = self.workspace / "backups"
        directory.mkdir()
        old = []
        for index in range(4):
            content = f'SFT_FlightData = {{["A"] = {{["B"] = {index + 1},}},}}'.encode()
            path = directory / f"FlightData.lua.bak-sha256-{tool.sha256(content)}-{index:08d}"
            path.write_bytes(content)
            timestamp = (1_600_000_000 + index) * 1_000_000_000
            os.utime(path, ns=(timestamp, timestamp))
            old.append(path)
        return old

    def test_keep_new_and_two_latest_verified_backups(self):
        old = self.seed_backups()
        unrelated = old[0].parent / "notes.txt"
        legacy = old[0].parent / "FlightData.lua.bak-synthetic"
        corrupt = old[0].parent / f"FlightData.lua.bak-sha256-{'0' * 64}-bad00000"
        linked = old[0].parent / f"FlightData.lua.bak-sha256-{tool.sha256(b'linked')}-link0000"
        linked.write_bytes(b"linked")
        safe_path = tool.safe_path

        def reject_reparse(path):
            if path == linked:
                raise ValueError("Synthetic reparse point")
            return safe_path(path)
        for path in (unrelated, legacy, corrupt):
            path.write_bytes(b"preserve")
        args = self.approval()
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(tool, "safe_path", side_effect=reject_reparse), redirect_stdout(stdout), redirect_stderr(stderr):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), args.candidate.read_bytes())
        self.assertEqual(stdout.getvalue().count("Removed old verified backup:"), 2)
        self.assertIn("skipped unverified file", stderr.getvalue())
        self.assertFalse(any(path.exists() for path in old[:2]))
        self.assertTrue(all(path.exists() for path in (*old[2:], unrelated, legacy, corrupt, linked)))
        current, = set(old[0].parent.iterdir()) - {*old[2:], unrelated, legacy, corrupt, linked}
        self.assertEqual(current.read_bytes(), self.baseline)
        self.assertIn("Synthetic reparse point", stderr.getvalue())

    def test_byte_identical_candidate_validates_hashes_without_replacing_or_pruning(self):
        old = self.seed_backups()
        canonical = tool.render_timings({("A", "B"): 5})
        self.production.write_bytes(canonical)
        self.input.write_bytes(b'["A"] = {["B"] = 5,},')
        argv = Namespace(input=self.input, client="retail", build=None, locale=None, luac=self.compiler)
        stdout = io.StringIO()
        with redirect_stdout(stdout):
            tool.generate(argv)
        self.assertIn("NO CHANGE: Candidate is byte-for-byte identical", stdout.getvalue())
        report_path, = self.workspace.glob("candidates/*/review.json")
        report = json.loads(report_path.read_bytes())
        self.assertTrue(report["identical_to_baseline"])
        args = Namespace(candidate=report_path.with_name(tool.CANDIDATE_NAME),
                         candidate_sha256=report["candidate_sha256"], baseline_sha256=report["baseline_sha256"],
                         luac=self.compiler, confirm_production=True)
        self.production.write_bytes(canonical + b"-- stale\n")
        with self.assertRaisesRegex(ValueError, "baseline changed"):
            tool.promote(args)
        self.production.write_bytes(canonical)
        stdout = io.StringIO()
        with patch.object(tool.os, "replace") as replace, redirect_stdout(stdout):
            tool.promote(args)
        replace.assert_not_called()
        self.assertIn("NO CHANGE: Reviewed candidate", stdout.getvalue())
        self.assertEqual(self.production.read_bytes(), canonical)
        self.assertEqual(set(old[0].parent.iterdir()), set(old))

    def test_semantically_equal_candidate_with_different_bytes_is_reported(self):
        self.input.write_bytes(b'["A"] = {["B"] = 5,},')
        args = Namespace(input=self.input, client="retail", build=None, locale=None, luac=self.compiler)
        stdout = io.StringIO()
        with redirect_stdout(stdout):
            tool.generate(args)
        self.assertIn("No timing changes, but the candidate bytes differ", stdout.getvalue())
        report_path, = self.workspace.glob("candidates/*/review.json")
        report = json.loads(report_path.read_bytes())
        self.assertFalse(report["identical_to_baseline"])
        self.assertFalse(any(report["changes"].values()))

    def test_cleanup_failure_warns_after_successful_promotion(self):
        old = self.seed_backups()
        args = self.approval()
        unlink = Path.unlink

        def fail_one(path, *args, **kwargs):
            if path == old[0]:
                raise PermissionError("locked backup")
            return unlink(path, *args, **kwargs)

        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(Path, "unlink", fail_one), redirect_stdout(stdout), redirect_stderr(stderr):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), args.candidate.read_bytes())
        self.assertIn("Promoted", stdout.getvalue())
        self.assertIn("Backup retention could not remove", stderr.getvalue())
        self.assertTrue(old[0].exists())

    def seed_candidate(self, index, *, baseline=None, data=None, stamp=None):
        baseline = self.baseline if baseline is None else baseline
        data = tool.render_timings({("A", "B"): 20 + index}) if data is None else data
        directory = self.workspace / "candidates" / f"review-{index:08d}"
        directory.mkdir(parents=True)
        candidate = directory / tool.CANDIDATE_NAME
        candidate.write_bytes(data)
        before, _ = tool.parse_timings(baseline, wrapped=True)
        after, _ = tool.parse_timings(data, wrapped=True)
        report = {
            "baseline_sha256": tool.sha256(baseline), "candidate_sha256": tool.sha256(data),
            "input_sha256": tool.sha256(self.raw), "provenance": {"client": "Retail", "source": "operator-declared"},
            "timings_before": len(before), "timings_after": len(after),
            "changes": tool.change_report(before, after), "legacy_transfers": [], "ambiguous_short_names": [],
        }
        report_path = directory / tool.REPORT_NAME
        report_path.write_text(json.dumps(report), encoding="utf-8")
        timestamp = (1_600_000_000 + (index if stamp is None else stamp)) * 1_000_000_000
        os.utime(report_path, ns=(timestamp, timestamp))
        return directory, Namespace(candidate=candidate, candidate_sha256=report["candidate_sha256"],
                                    baseline_sha256=report["baseline_sha256"], luac=self.compiler,
                                    confirm_production=True)

    def test_changed_promotion_keeps_latest_three_selected_and_actionable_candidates(self):
        selected, args = self.seed_candidate(1)
        promoted = args.candidate.read_bytes()
        actionable, _ = self.seed_candidate(2, baseline=promoted)
        stale, _ = self.seed_candidate(3)
        latest = [self.seed_candidate(index)[0] for index in range(4, 7)]
        output = io.StringIO()
        with redirect_stdout(output):
            tool.promote(args)
        expected = {*latest, selected, actionable}
        self.assertEqual(set(selected.parent.iterdir()), expected)
        self.assertFalse(stale.exists())
        self.assertIn(f"Removed old verified candidate: {stale.name}", output.getvalue())
        self.assertIn("Kept 2 additional verified candidate(s)", output.getvalue())
        self.assertEqual(self.production.read_bytes(), promoted)
        backup, = (self.workspace / "backups").iterdir()
        self.assertEqual(backup.read_bytes(), self.baseline)

    def test_no_change_retires_stale_pairs_with_deterministic_name_tiebreak(self):
        canonical = tool.render_timings({("A", "B"): 5})
        self.production.write_bytes(canonical)
        selected, args = self.seed_candidate(6, baseline=canonical, data=canonical, stamp=0)
        tied = [self.seed_candidate(index, stamp=0)[0] for index in range(1, 6)]
        backups = self.seed_backups()
        with patch.object(tool.os, "replace") as replace, redirect_stdout(io.StringIO()):
            tool.promote(args)
        replace.assert_not_called()
        self.assertEqual(set(selected.parent.iterdir()), {selected, tied[3], tied[4]})
        self.assertEqual(set(backups[0].parent.iterdir()), set(backups))
        self.assertEqual(self.production.read_bytes(), canonical)

    def test_candidate_retention_preserves_ineligible_pairs_and_rejects_unsafe_paths(self):
        args = self.approval()
        unrelated = args.candidate.parent.parent / "notes"
        unrelated.mkdir()
        malformed, _ = self.seed_candidate(1)
        (malformed / tool.REPORT_NAME).write_text("{broken", encoding="utf-8")
        modified, _ = self.seed_candidate(2)
        (modified / tool.CANDIDATE_NAME).write_bytes(b"tampered")
        unexpected, _ = self.seed_candidate(3)
        (unexpected / "notes.txt").write_text("keep", encoding="utf-8")
        incomplete, _ = self.seed_candidate(4)
        (incomplete / tool.CANDIDATE_NAME).unlink()
        linked, _ = self.seed_candidate(5)
        safe_path = tool.safe_path

        def reject_reparse(path):
            if path == linked:
                raise ValueError("Synthetic reparse point")
            return safe_path(path)

        self.seed_candidate(6)
        self.seed_candidate(7)
        stdout = io.StringIO()
        with patch.object(tool, "safe_path", side_effect=reject_reparse), redirect_stdout(stdout):
            tool.promote(args)
        self.assertIn("Left 6 unrecognized or unverified candidate entry(ies) untouched", stdout.getvalue())
        self.assertTrue(all(path.is_dir() for path in (unrelated, malformed, modified, unexpected, incomplete, linked)))
        with self.assertRaisesRegex(ValueError, "Path must be inside"):
            tool.retire_candidate(self.input.parent, ("", "", ""), "")
        self.assertEqual(self.input.read_bytes(), self.raw)

    def test_generation_and_failed_or_cancelled_promotion_do_not_retire_candidates(self):
        stale = [self.seed_candidate(index)[0] for index in range(1, 6)]
        args = self.approval()
        self.assertTrue(all(path.is_dir() for path in stale))
        args.confirm_production = False
        with self.assertRaisesRegex(ValueError, "explicit"):
            tool.promote(args)
        args.confirm_production = True
        with patch.object(tool.os, "replace", side_effect=OSError("failure")), self.assertRaisesRegex(OSError, "failure"):
            tool.promote(args)
        self.assertTrue(all(path.is_dir() for path in stale))
        self.assertEqual(self.production.read_bytes(), self.baseline)

    def test_candidate_cleanup_failure_restores_pair_and_warns_after_success(self):
        stale, _ = self.seed_candidate(1)
        original = {path.name: path.read_bytes() for path in stale.iterdir()}
        self.seed_candidate(2)
        self.seed_candidate(3)
        args = self.approval()
        original_unlink = Path.unlink

        def locked_report(path, *args, **kwargs):
            if path.name == tool.REPORT_NAME and path.parent.name == stale.name:
                raise PermissionError("locked report")
            return original_unlink(path, *args, **kwargs)

        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(Path, "unlink", locked_report), redirect_stdout(stdout), redirect_stderr(stderr):
            tool.promote(args)
        self.assertEqual(self.production.read_bytes(), args.candidate.read_bytes())
        self.assertIn("Promoted", stdout.getvalue())
        self.assertIn("Candidate retention could not remove", stderr.getvalue())
        self.assertEqual({path.name: path.read_bytes() for path in stale.iterdir()}, original)
        self.assertFalse(list(stale.parent.glob(".retired-*")))

    def test_validation_backup_and_replace_failures_leave_database_intact(self):
        args = self.approval()
        old = self.seed_backups()
        write_temp = tool.verified_temp

        def fail_backup(directory, prefix, data):
            if directory.name == "backups":
                raise OSError("failure")
            return write_temp(directory, prefix, data)

        for helper, failure in (
            ("validation", patch.object(tool, "validate_lua", side_effect=OSError("failure"))),
            ("backup", patch.object(tool, "verified_temp", side_effect=fail_backup)),
            ("replace", patch.object(tool.os, "replace", side_effect=OSError("failure"))),
        ):
            with self.subTest(helper=helper), failure:
                with self.assertRaisesRegex(OSError, "failure"):
                    tool.promote(args)
            self.assertEqual(self.production.read_bytes(), self.baseline)
            self.assertFalse((self.workspace / "promotion.lock").exists())
            self.assertFalse(list(self.production.parent.glob(".FlightData-promotion-*")))
            self.assertTrue(all(path.exists() for path in old))


if __name__ == "__main__":
    unittest.main()
