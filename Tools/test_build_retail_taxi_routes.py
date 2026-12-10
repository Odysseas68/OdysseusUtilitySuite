"""Run the Retail taxi routing workflow with disposable CSV and Lua fixtures."""
import argparse
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
from types import SimpleNamespace
import shutil
import tempfile
import unittest
from unittest.mock import patch

import build_retail_taxi_routes as routes


COMPILER = shutil.which("luac5.1") or (str(routes.LUAC) if routes.LUAC.is_file() else shutil.which("luac"))
NODES = 'ID;Name_lang\n1;North, Region\n2;"O\'Brien ""Quay"" \\ West"\n3300;Labyrinth, Room One\n4;QA Flight\n'
EDGES = 'ID;FromTaxiNode;ToTaxiNode;Cost\n10;1;2;0\n11;2;3300;5\n12;1;4;1\n13;0;2;1\n'
EXPECTED = ({1: "North", 2: 'O\'Brien "Quay" \\ West', 3300: "Labyrinth, Room One"}, {(1, 2): 0, (2, 3300): 5})
BASELINE = ({1: "North Old", 2: EXPECTED[0][2], 7: "Retired"}, {(1, 2): 9, (7, 1): 3})
DATE = "2026.12.10"


class RoutingTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.target = self.root / routes.PRODUCTION_LUA.relative_to(routes.ROOT)
        self.target.parent.mkdir()
        self.workspace = self.root / "working"
        state = patch.multiple(routes, PRODUCTION_LUA=self.target, WORKSPACE=self.workspace)
        state.start()
        self.addCleanup(state.stop)
        self.nodes = self.root / "Taxi Nodes.csv"
        self.paths = self.root / "Taxi Paths.csv"
        self.nodes.write_text(NODES, encoding="utf-8")
        self.paths.write_text(EDGES, encoding="utf-8")
        self.baseline = routes.render_lua(*BASELINE, DATE)
        self.target.write_bytes(self.baseline)
        self.log = io.StringIO()
        self.errors = io.StringIO()
        for redirect in (redirect_stdout(self.log), redirect_stderr(self.errors)):
            redirect.__enter__()
            self.addCleanup(redirect.__exit__, None, None, None)

    def inputs(self):
        return routes.parse_inputs(self.nodes, self.paths)

    def generate(self, date=DATE):
        if not COMPILER:
            self.skipTest("Lua 5.1 compiler unavailable")
        root = self.workspace / "candidates"
        before = set(root.iterdir()) if root.exists() else set()
        report = routes.generate(argparse.Namespace(
            client="retail", nodes=self.nodes, paths=self.paths, build=None, locale=None,
            export_version=None, export_date=None, date=date, luac=COMPILER,
        ))
        directory, = set(root.iterdir()) - before
        return directory, report

    def promotion(self, directory, report, **overrides):
        args = dict(candidate=directory / routes.CANDIDATE_NAME, luac=COMPILER, confirm_production=True,
                    approve_existing_changes=True, baseline_sha256=report["baseline_sha256"],
                    candidate_sha256=report["candidate_sha256"])
        args.update(overrides)
        return routes.promote(argparse.Namespace(**args))

    def test_graph_filters_id_direction_zero_cost_and_labyrinth(self):
        nodes, edges, details = self.inputs()
        self.assertEqual((nodes, edges), EXPECTED)
        self.assertNotIn((2, 1), edges)
        self.assertEqual(details["filtered_nodes"], [{"id": 4, "name": "QA Flight"}])
        self.assertEqual(details["filtered_endpoint_rows"], 1)
        self.assertEqual(details["zero_endpoint_path_ids"], [13])

    def test_duplicate_rows_collapse(self):
        with self.nodes.open("a", encoding="utf-8") as file:
            file.write("1;North, Region\n")
        with self.paths.open("a", encoding="utf-8") as file:
            file.write("10;1;2;0\n14;1;2;0\n")
        nodes, edges, details = self.inputs()
        self.assertEqual((nodes, edges), EXPECTED)
        self.assertEqual(details["identical_node_duplicates"], 1)
        self.assertEqual(details["identical_path_id_duplicates"], 1)
        self.assertEqual(details["identical_directed_edge_duplicates"], 1)

    def test_conflicting_duplicates_and_malformed_nodes(self):
        for row, error in (("1;Wrong\n", "conflicting node"), ("5;\n", "blank name"),
                           ("5;Extra;field\n", "wrong field count"), ("F;Name\n", "expected an integer")):
            with self.subTest(row=row):
                self.nodes.write_text(NODES + row, encoding="utf-8")
                with self.assertRaisesRegex(routes.ValidationError, error):
                    self.inputs()

    def test_invalid_missing_endpoints_and_conflicting_costs(self):
        for row, error in (("14;2;999;1\n", "missing positive endpoint"), ("14;-1;2;0\n", "expected an integer"),
                           ("14;1;2;5\n", "conflicting edge cost"), ("10;2;1;0\n", "conflicting path ID"),
                           ("15;1;2;-1\n", "expected an integer")):
            with self.subTest(row=row):
                self.paths.write_text(EDGES + row, encoding="utf-8")
                with self.assertRaisesRegex(routes.ValidationError, error):
                    self.inputs()
        self.assertFalse(self.workspace.exists())

    def test_roundtrip_escaping_and_deterministic_order(self):
        nodes, edges = EXPECTED
        graph = (nodes.copy(), edges.copy())
        graph[0][2] = '"Café\\\t\n' + chr(1) + '7'
        encoded = routes.render_lua(*graph, DATE)
        self.assertIn(b"\\0017", encoded)
        self.assertEqual(routes.parse_lua(encoded), graph)
        self.assertEqual(encoded, routes.render_lua(dict(reversed(list(graph[0].items()))),
                                                   dict(reversed(list(edges.items()))), DATE))

    def test_generation_provenance_and_semantic_diff(self):
        directory, report = self.generate()
        self.assertEqual(self.target.read_bytes(), self.baseline)
        self.assertEqual(report["inputs"]["nodes_input"]["sha256"], routes.sha256(self.nodes.read_bytes()))
        self.assertEqual(report["inputs"]["paths_input"]["sha256"], routes.sha256(self.paths.read_bytes()))
        self.assertEqual(report["provenance"]["build"], "unknown")
        self.assertIn("filesystem_modified", report["inputs"]["nodes_input"])
        self.assertEqual(report["provenance"]["source"], "operator-declared")
        self.assertEqual(report["baseline_sha256"], routes.sha256(self.baseline))
        data = (directory / routes.CANDIDATE_NAME).read_bytes()
        self.assertEqual(report["candidate_sha256"], routes.sha256(data))
        self.assertEqual(routes.parse_lua(data), EXPECTED)
        for group in ("nodes", "connections"):
            self.assertEqual(report["counts"][group], dict(original=3 if group == "nodes" else 2,
                candidate=3 if group == "nodes" else 2, added=1, updated=1, removed=1, net_growth=0))
        self.assertEqual(report["changes"]["changed_costs"], [{"from": 1, "to": 2, "old": 9, "new": 0}])
        self.assertEqual(report["changes"]["changed_names"], [{"id": 1, "old": "North Old", "new": "North"}])
        self.assertEqual(json.loads((directory / routes.REPORT_NAME).read_bytes()), report)

    def test_formatting_only_is_explicit(self):
        self.target.write_bytes(routes.render_lua(*EXPECTED, DATE).replace(b"\n", b"\r\n"))
        _, report = self.generate()
        self.assertTrue(report["formatting_only"])
        self.assertFalse(report["identical_to_baseline"])
        self.assertFalse(any(report["changes"].values()))

    def test_review_approval_and_stale_or_modified_candidate(self):
        directory, report = self.generate()
        for options, message in (
            ({"confirm_production": False}, "explicit"),
            ({"candidate_sha256": "0" * 64}, "Reviewed hashes"),
            ({"baseline_sha256": "0" * 64}, "Reviewed hashes"),
            ({"approve_existing_changes": False}, "approve-existing-changes"),
        ):
            with self.subTest(options=options), self.assertRaisesRegex(routes.ValidationError, message):
                self.promotion(directory, report, **options)
        self.target.write_bytes(self.baseline + b"\n")
        with self.assertRaisesRegex(routes.ValidationError, "baseline changed"):
            self.promotion(directory, report)
        self.target.write_bytes(self.baseline)
        with (directory / routes.CANDIDATE_NAME).open("ab") as file:
            file.write(b"\n")
        with self.assertRaisesRegex(routes.ValidationError, "match the reviewed report"):
            self.promotion(directory, report)
        self.assertEqual(self.target.read_bytes(), self.baseline)
        self.assertFalse((self.workspace / "backups").exists())

    def test_changed_promotion_creates_verified_backup(self):
        directory, report = self.generate()
        self.promotion(directory, report)
        backup, = (self.workspace / "backups").iterdir()
        self.assertEqual(backup.read_bytes(), self.baseline)
        self.assertIn(report["baseline_sha256"], backup.name)
        self.assertEqual(self.target.read_bytes(), (directory / routes.CANDIDATE_NAME).read_bytes())

    def test_historical_pair_can_be_promoted_with_original_reviewed_hashes(self):
        directory, report = self.generate()
        new_candidate = directory / routes.CANDIDATE_NAME
        candidate = new_candidate.rename(directory / routes.HISTORICAL_CANDIDATE_NAME)
        data = candidate.read_bytes().replace(b"-- File    : FlightRoutingDB.lua",
                                              b"-- File    : Odysseus_RoutingDB.lua")
        candidate.write_bytes(data)
        report["candidate_sha256"] = routes.sha256(data)
        review = directory / routes.REPORT_NAME
        review.write_text(json.dumps(report), encoding="utf-8")
        reviewed = review.read_bytes()

        with self.assertRaisesRegex(ValueError, "Unexpected candidate directory contents"):
            routes.inspect_candidate(directory)
        with self.assertRaisesRegex(routes.ValidationError, "Reviewed hashes"):
            self.promotion(directory, report, candidate=candidate, candidate_sha256="0" * 64)
        candidate.write_bytes(data + b"\n")
        with self.assertRaisesRegex(routes.ValidationError, "match the reviewed report"):
            self.promotion(directory, report, candidate=candidate)
        candidate.write_bytes(data)
        self.promotion(directory, report, candidate=candidate)
        self.assertEqual(self.target.read_bytes(), data)
        self.assertEqual(candidate.read_bytes(), data)
        self.assertEqual(review.read_bytes(), reviewed)

    def test_atomic_failure_keeps_baseline_backup_and_candidates(self):
        directory, report = self.generate()
        with patch.object(routes.os, "replace", side_effect=OSError("replacement blocked")), \
                patch.object(routes, "prune_candidates") as prune_candidates, \
                patch.object(routes, "prune_backups") as prune_backups:
            with self.assertRaisesRegex(OSError, "replacement blocked"):
                self.promotion(directory, report)
        prune_candidates.assert_not_called()
        prune_backups.assert_not_called()
        self.assertEqual(self.target.read_bytes(), self.baseline)
        backup, = (self.workspace / "backups").iterdir()
        self.assertEqual(backup.read_bytes(), self.baseline)
        self.assertEqual(list(self.target.parent.glob(".taxi-routes-promotion-*")), [])
        self.assertTrue(directory.is_dir())
        self.assertFalse((self.workspace / "promotion.lock").exists())

    def test_no_change_keeps_database_and_backups(self):
        self.target.write_bytes(routes.render_lua(*EXPECTED, DATE))
        before = self.target.stat().st_mtime_ns
        backups = self.workspace / "backups"
        backups.mkdir(parents=True)
        for index in range(5):
            self.backup(backups, index)
        previous = set(backups.iterdir())
        directory, report = self.generate()
        with patch.object(routes, "prune_candidates", wraps=routes.prune_candidates) as prune:
            self.promotion(directory, report)
        prune.assert_called_once()
        self.assertIn("NO CHANGE", self.log.getvalue())
        self.assertEqual(before, self.target.stat().st_mtime_ns)
        self.assertEqual(set(backups.iterdir()), previous)

    def backup(self, root, index, verified=True):
        content = str(index).encode()
        digest = routes.sha256(content) if verified else "0" * 64
        path = root / f"FlightRoutingDB.lua.bak-sha256-{digest}-{index:08d}"
        path.write_bytes(content)
        os.utime(path, (1000 + index, 1000 + index))
        return path

    def test_backup_retention_runs_after_changed_promotion(self):
        backups = self.workspace / "backups"
        backups.mkdir(parents=True)
        old = [self.backup(backups, index) for index in range(4)]
        invalid = self.backup(backups, 4, verified=False)
        unrelated = backups / "manual.bak"
        unrelated.write_bytes(b"keep")
        historical = backups / f"Odysseus_RoutingDB.lua.bak-sha256-{routes.sha256(b'legacy')}-12345678"
        historical.write_bytes(b"legacy")
        directory, report = self.generate()
        self.promotion(directory, report)
        self.assertEqual([path.exists() for path in old], [False, False, True, True])
        self.assertTrue(invalid.exists() and unrelated.exists() and historical.exists())

    def test_candidate_retention_verified_pairs_ties_and_safety_exceptions(self):
        self.target.write_bytes(routes.render_lua(*EXPECTED, DATE))
        self.nodes.write_text(NODES + "91;Alternate Quay\n", encoding="utf-8")
        actionable, _ = self.generate()
        self.nodes.write_text(NODES, encoding="utf-8")
        selected, report = self.generate()
        generated = [self.generate()[0] for _ in range(7)]
        eligible = generated[:4]
        malformed, tampered, extra = generated[4:]
        (malformed / routes.REPORT_NAME).write_text('{"schema":"bogus"}', encoding="utf-8")
        with (tampered / routes.CANDIDATE_NAME).open("ab") as file:
            file.write(b"\n")
        (extra / "keep.txt").touch()
        unrelated = selected.parent / "notes"
        unrelated.mkdir()
        for path in eligible:
            os.utime(path / routes.REPORT_NAME, (2000, 2000))
        for path in (selected, actionable):
            os.utime(path / routes.REPORT_NAME, (1000, 1000))
        self.assertTrue(all(path.exists() for path in generated))
        self.promotion(selected, report)
        self.assertEqual(sorted(path for path in eligible if path.exists()), sorted(eligible)[-3:])
        self.assertTrue(all(path.exists() for path in (selected, actionable, malformed, tampered, extra, unrelated)))

    def test_retention_failures_do_not_fail_promotion(self):
        for _ in range(4):
            self.generate()
        directory, report = self.generate()
        with patch.object(routes, "retire_candidate", side_effect=OSError("cleanup blocked")):
            self.promotion(directory, report)
        self.assertIn("Candidate retention could not remove", self.errors.getvalue())
        self.assertIn("cleanup blocked", self.errors.getvalue())
        self.assertEqual(routes.parse_lua(self.target.read_bytes()), EXPECTED)

    def test_unsafe_paths(self):
        directory, report = self.generate()
        with self.assertRaisesRegex(routes.ValidationError, "under"):
            self.promotion(directory, report, candidate=self.root / routes.CANDIDATE_NAME)
        original_lstat = Path.lstat
        candidate = directory / routes.CANDIDATE_NAME

        def hardlink_stat(path):
            result = original_lstat(path)
            if path == candidate:
                return SimpleNamespace(st_mode=result.st_mode, st_nlink=2)
            return result

        with patch.object(Path, "lstat", hardlink_stat), self.assertRaisesRegex(ValueError, "regular unlinked"):
            self.promotion(directory, report)

        def reparse_stat(path):
            result = original_lstat(path)
            if path == self.nodes:
                return SimpleNamespace(st_mode=result.st_mode, st_file_attributes=0x400)
            return result

        with patch.object(Path, "lstat", reparse_stat), self.assertRaisesRegex(routes.ValidationError, "Symlink/reparse point"):
            self.inputs()

    def test_invalid_compiler_cannot_publish_candidate(self):
        if not COMPILER:
            self.skipTest("Lua 5.1 compiler unavailable")
        args = argparse.Namespace(client="retail", nodes=self.nodes, paths=self.paths, build=None, locale=None,
                                  export_version=None, export_date=None, date=DATE, luac=Path("missing-luac-fixture"))
        with self.assertRaises(OSError):
            routes.generate(args)
        self.assertEqual(list((self.workspace / "candidates").iterdir()), [])
        self.assertEqual(self.target.read_bytes(), self.baseline)


if __name__ == "__main__":
    unittest.main()
