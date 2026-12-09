"""Offline regression tests for the Retail flight timing candidate workflow."""

from argparse import Namespace
from contextlib import redirect_stdout, redirect_stderr
import io
import json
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
        merged, ambiguous, transfers = tool.merge_timings(baseline, updates)
        self.assertEqual(merged, {("A, Area", "B, Place"): 20, ("A", "C"): 23,
                                  ("D", "E"): 30, ("D", "F"): 10})
        self.assertFalse(ambiguous)
        self.assertEqual(len(transfers), 1)
        self.assertEqual(len(tool.change_report(baseline, merged)["removed"]), 2)
        self.assertEqual(tool.parse_timings(tool.render_timings(merged), wrapped=True), (merged, 0))

    def test_legacy_duplicate_leaves_measured_modern_duration(self):
        timings = {("A", "B"): 20, ("A, Area", "B, Place"): 40}
        self.assertEqual(tool.merge_timings(timings, {}), ({("A, Area", "B, Place"): 40}, [], []))

    def test_ambiguous_starts_destinations_and_legacy_aliases(self):
        for other in (("A, Other", "C, Place"), ("A, Area", "B, Other"), ("A", "B, Other")):
            with self.subTest(other=other):
                timings = {("A", "B"): 30, ("A, Area", "B, Place"): 10, other: 20}
                merged, ambiguous, transfers = tool.merge_timings(timings, {})
                self.assertEqual(merged, timings)
                self.assertTrue(ambiguous)
                self.assertFalse(transfers)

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
        self.production = root / "FlightData.lua"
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
        with redirect_stdout(io.StringIO()):
            tool.generate(Namespace(**{**args, **overrides}))
        report_path, = self.workspace.glob("candidates/*/review.json")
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

    def test_validation_backup_and_replace_failures_leave_database_intact(self):
        args = self.approval()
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


if __name__ == "__main__":
    unittest.main()
