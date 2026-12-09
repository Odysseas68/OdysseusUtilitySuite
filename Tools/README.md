# OUS development tools

Run these commands from the dedicated OUS development checkout. Use Python 3.9 or later. The tools below use the Python standard library. The timing tool also requires a Lua 5.1 compiler such as luac5.1 on PATH, or an explicit --luac path.

## Release packaging

Run python -B Tools/package_release.py --dry-run to review the production inventory. Run python -B Tools/package_release.py only during authorized release preparation to create the staged addon and manifest under release/staging/. The staging command replaces its fixed staging outputs and does not create a ZIP. production_assets.txt lists approved runtime artwork. The packager also selects TOC and transitive XML dependencies and approved legal files. Follow the [OUS Release Manager](../.github/skills/ous-release-manager/SKILL.md) for archive preparation and publication gates.

Run python -B -m unittest discover -s Tools -p test_package_release.py for the packager's temporary-fixture tests.

## Retail flight times

The operator identifies the existing FlightData.lua as a database of Retail measurements. Export timings via OUS2 Flight Master on Retail and save a copy of the input under tmp/ous-data/retail-flight-times/inputs/. Keep the original export. The tool leaves both the input and production database intact during generation.

    python -B Tools/update_retail_flight_times.py generate --client retail --input tmp/ous-data/retail-flight-times/inputs/export.txt

--client retail is an explicit declaration that all measurements are from Retail. Optionally add --build and --locale to document known values. The report records these as operator declarations, or unknown if omitted. The export format cannot verify provenance or detect mixed-client inputs. The tool rejects an explicitly declared Forever input. Use a fresh, known Retail-only export when the provenance of an existing capture is unclear.

Review the generated FlightData.candidate.lua and review.json under tmp/ous-data/retail-flight-times/candidates/. The report lists additions, changed durations, removals, transfers, duplicate rows and ambiguous names. Identical duplicates collapse. Zero durations do not replace measured times. Unambiguous legacy transfers and cleanup are retained, and ambiguous measured timings stay in the candidate for review.

After explicit operator approval, use the candidate path and the two SHA-256 values from the reviewed report:

    python -B Tools/update_retail_flight_times.py promote --candidate <candidate-path> --candidate-sha256 <candidate-hash> --baseline-sha256 <baseline-hash> --confirm-production

Promotion verifies the reviewed hashes and the current baseline, checks Lua syntax, creates and verifies a uniquely named backup under tmp/ous-data/retail-flight-times/backups/, and atomically replaces FlightData.lua in the development checkout. Review the resulting database diff before any release or deployment. Local inputs, reports, candidates and backups are ignored by Git. Run python -B -m unittest discover -s Tools -p test_update_retail_flight_times.py for the synthetic-fixture tests.

The current shared Flight Master and Flight Routing consumers can still fall back to bundled Retail timings on Forever. That runtime concern is outside this tool's scope. Future work needs to investigate a separate Forever timing store, Legacy perk-dependent durations, and client-specific database selection. Keep the two data sets separate and collect Forever measurements directly when that workflow is authorized.
