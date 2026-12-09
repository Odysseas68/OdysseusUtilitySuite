# OUS development tools

Run these commands from the dedicated OUS development checkout. Use Python 3.9 or later. The tools below use the Python standard library. The timing tool also requires a Lua 5.1 compiler such as luac5.1 on PATH, or an explicit --luac path.

## Release packaging

Run python -B Tools/package_release.py --dry-run to review the production inventory. Run python -B Tools/package_release.py only during authorized release preparation to create the staged addon and manifest under release/staging/. The staging command replaces its fixed staging outputs and does not create a ZIP. production_assets.txt lists approved runtime artwork. The packager also selects TOC and transitive XML dependencies and approved legal files. Follow the [OUS Release Manager](../.github/skills/ous-release-manager/SKILL.md) for archive preparation and publication gates.

Run python -B -m unittest discover -s Tools -p test_package_release.py for the packager's temporary-fixture tests.

## Retail flight times

### Windows console

Double-click **Retail Flight Times.bat** in Tools. The launcher prefers PowerShell 7 when pwsh.exe is on PATH and falls back to Windows PowerShell 5.1 only when it is unavailable. It uses the selected host's execution policy and does not retry in another host after a script error. You can also run the script directly from the repository root in PowerShell:

    & '.\Tools\retail_flight_times.ps1'

The launcher respects the current execution policy. If script execution is blocked, consult the administrator or use the direct Python commands below. The console uses Python 3.9+ on PATH and needs a Lua 5.1 compiler on PATH for generation, promotion, and the regression suite.

- **Generate** accepts filenames from the input directory and absolute paths inside it, with or without surrounding quotes. Enter OPEN to create or open the input directory. Build and locale are optional. Type RETAIL only after confirming the export contains exclusively Retail measurements.
- **Review existing candidates** lists candidate directories, report counts, and hashes. Select an entry to open its folder or review report. Read the report and inspect the candidate before approving promotion.
- **Promote reviewed candidate** requires explicit selection and two confirmations, YES and PROMOTE. The launcher passes the report hashes to Python. Python remains responsible for validating the candidate and baseline, backing up the current database, and replacing it atomically.
- **Open backup directory** opens it if one exists. **Run regression tests** runs the existing synthetic suite. **Help** explains the workflow and offers the underlying Python CLI help. **Exit** closes the console.

At file and selection prompts, Enter cancels. At build and locale prompts, blank means unknown and CANCEL returns to the menu. A declined or incorrect promotion confirmation leaves production untouched. Completed and failed operations return to the menu.

### Operator acceptance

The operator accepted the Midnight Arcane console when running the PowerShell script directly in PowerShell 7.7.0 under RemoteSigned. All six synthetic fixture checks passed, covering generation from a quoted filename, selection and JSON review, cancelled promotion, successful promotion, backup integrity, and final database integrity. All 11 Python regressions also passed from the menu. The final fixture contained the expected 195, 240 and 120 second timings. The promoted file matched its expected SHA-256, the sole backup matched the original baseline, and the export was unchanged.

BAT validation was limited to locating the script in a path containing spaces and reporting and preserving the startup error code when Windows PowerShell 5.1 blocked script execution. Full interactive acceptance applies to the direct PowerShell 7.7.0 launch.

The operator later confirmed that Retail Flight Times.bat launched successfully through Total Commander after the launcher began preferring PowerShell 7.

### First Retail data promotion

The operator generated, reviewed and promoted the first real Retail export through the interactive manager. The reviewed update grew the database from 15,605 to 15,642 timings, with 42 additions, three updated durations, five obsolete short-name aliases removed in favor of their full-name routes, and no ambiguous names. The promoted file matched the reviewed candidate byte-for-byte. The backup matched the original database and the export retained its original hash. The Git diff matched the reviewed record changes and the renderer's removal of the old comment header.

### Direct Python commands

The operator identifies the existing FlightData.lua as a database of Retail measurements. Export timings via OUS2 Flight Master on Retail and save a copy of the input under tmp/ous-data/retail-flight-times/inputs/. Keep the original export. The tool leaves both the input and production database intact during generation.

    python -B Tools/update_retail_flight_times.py generate --client retail --input tmp/ous-data/retail-flight-times/inputs/export.txt

--client retail is an explicit declaration that all measurements are from Retail. Optionally add --build and --locale to document known values. The report records these as operator declarations, or unknown if omitted. The export format cannot verify provenance or detect mixed-client inputs. The tool rejects an explicitly declared Forever input. Use a fresh, known Retail-only export when the provenance of an existing capture is unclear.

Review the generated FlightData.candidate.lua and review.json under tmp/ous-data/retail-flight-times/candidates/. The report lists additions, changed durations, removals, transfers, duplicate rows and ambiguous names. Identical duplicates collapse. Zero durations do not replace measured times. Unambiguous legacy transfers and cleanup are retained, and ambiguous measured timings stay in the candidate for review.

After explicit operator approval, use the candidate path and the two SHA-256 values from the reviewed report:

    python -B Tools/update_retail_flight_times.py promote --candidate <candidate-path> --candidate-sha256 <candidate-hash> --baseline-sha256 <baseline-hash> --confirm-production

Promotion verifies the reviewed hashes and the current baseline, checks Lua syntax, creates and verifies a uniquely named backup under tmp/ous-data/retail-flight-times/backups/, and atomically replaces FlightData.lua in the development checkout. Review the resulting database diff before any release or deployment. Local inputs, reports, candidates and backups are ignored by Git. Run python -B -m unittest discover -s Tools -p test_update_retail_flight_times.py for the synthetic-fixture tests.

The current shared Flight Master and Flight Routing consumers can still fall back to bundled Retail timings on Forever. That runtime concern is outside this tool's scope. Future work needs to investigate a separate Forever timing store, Legacy perk-dependent durations, and client-specific database selection. Keep the two data sets separate and collect Forever measurements directly when that workflow is authorized.
