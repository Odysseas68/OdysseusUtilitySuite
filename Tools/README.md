# OUS development tools

Run these commands from the dedicated OUS development checkout. Use Python 3.9 or later. The tools below use the Python standard library. The timing tool also requires a Lua 5.1 compiler such as luac5.1 on PATH, or an explicit --luac path.

## Release packaging

### Release Packager Manager

Launch **Release Packager.bat** from Tools or run the PowerShell script directly. The BAT prefers PowerShell 7 from PATH and falls back to Windows PowerShell 5.1 only when PowerShell 7 is unavailable. It respects the selected host's execution policy.

    & '.\Tools\release_packager.ps1'

- **Preview production files** reads the actual TOC and shows the version, client interfaces, selected files and byte count, database paths, legal files, and dependency checks. The file list is paginated. Preview is read-only.
- **Create release package** shows the ZIP filename, destination, and warnings before requiring the exact uppercase token PACKAGE. It binds approval to the previewed inventory. Python writes the verified ZIP and its matching versioned .manifest.json sidecar to release/. ZIP entries use the build date and sorted paths. Existing archives and their manifests are preserved, and the manager leaves release/staging/ intact.
- **Review and validate existing package** validates a selected ZIP in place. It checks the archive entry paths, CRCs, TOC metadata, and exact-case TOC/XML dependencies. A matching versioned sidecar provides a separate file membership, size, and hash check. Historical archives are evaluated against their own layout. A missing sidecar is reported as unavailable.
- **Technical details** shows the archive and manifest paths and SHA-256 values, packaged TOC metadata, ZIP entry timestamps when uniform, and whether source comparison was performed. A ZIP timestamp does not establish the creation time. The CLI can check an explicitly selected historical manifest or compare an archive to the current source checkout.
- **Open release directory**, **Run regression tests**, and **Help** are also available. This tool prepares local packages. Release metadata changes, Git publication, GitHub releases, and deployment remain separate approval steps.

For acceptance testing without touching release/, choose a fresh ignored output directory:

    $fixture = Join-Path $PWD ('tmp\packager-acceptance-' + [guid]::NewGuid().ToString('N'))
    & '.\Tools\release_packager.ps1' -OutputDirectory $fixture

Preview, cancel a creation with lowercase package, then use PACKAGE to build in the isolated directory. Review the ZIP and sidecar, open the technical details, and try creating the same version again to verify refusal.

### Task 3E acceptance

The operator accepted the Release Packager Manager after testing with an isolated output directory. The validated v1.1.2 fixture contained 120 production files, including all three Data/ databases. ZIP CRCs and manifest membership, sizes, and hashes passed. Automated PowerShell fixtures verified cancellation, package creation and review, pagination, and refusal to overwrite. All 17 packaging regressions passed, along with Windows PowerShell 5.1 syntax and BAT host-selection and exit-code checks. Existing release archives and staging evidence were preserved.

### Direct Python commands

    python -B Tools/package_release.py --preview
    python -B Tools/package_release.py --create --confirm PACKAGE --output-dir tmp/packager-acceptance
    python -B Tools/package_release.py --inspect <zip-path>
    python -B Tools/package_release.py --inspect <zip-path> --manifest <manifest-path> --compare-source

Use --expected-inventory with the inventory_sha256 from a preview to require an exact inventory match at creation. Use --output-dir to place test outputs under the checkout's tmp/. Omit it for normal local release packaging. Creation refuses an existing versioned ZIP or sidecar. Inspection accepts stored or deflated entries and rejects unsafe or unsupported archive structures without extracting them.

The existing --dry-run remains a read-only inventory listing. Running package_release.py with no operation still replaces the fixed staging outputs under release/staging/ and creates no ZIP. Use that legacy command only when replacing staging outputs is authorized. The packager selects TOC and transitive XML dependencies, assets listed in production_assets.txt, and approved legal files. Follow the [OUS Release Manager](../.github/skills/ous-release-manager/SKILL.md) for release approval and publication.

Run python -B -m unittest discover -s Tools -p test_package_release.py for the packager's temporary-fixture tests.

## OUS Deployment Manager

Launch **Deployment Manager.bat** from Tools or run **Tools/deployment_manager.ps1** from the development checkout. The BAT prefers PowerShell 7 on PATH and falls back to Windows PowerShell 5.1 when unavailable. It respects the selected host's execution policy.

For approved production deployment, prefer a standalone Windows PowerShell session outside Codex, with the working directory set to the canonical development checkout. Use the same manager and approval gates. Codex remains suitable for development, package preparation, preview analysis, documentation, and evidence review.

The manager installs an **existing validated OUS ZIP and matching manifest**. Use an adjacent .manifest.json sidecar or select an explicit historical manifest. A valid archive without a matching manifest cannot be deployed. Preview binds approval to the archive and manifest hashes, target identity, and complete current inventory. Any change requires a fresh preview, even when the version label stays the same.

Default targets are the OdysseusUtilitySuite addon directories under these two existing client layouts:

- Retail — D:\Program Files\Blizzard\World of Warcraft\_retail_\Interface\AddOns\OdysseusUtilitySuite
- Forever — D:\Program Files\Blizzard\World of Warcraft\_forever_\Interface\AddOns\OdysseusUtilitySuite

The tool checks the packaged Interface for each client against the version components of that client's local Wow.exe. Windows process snapshots block mutations when Wow.exe is present, an unexpected Wow-prefixed image is detected, or enumeration fails. Both installed clients use Wow.exe. The tool repeats this check before the directory moves. Close WoW and keep it closed until the operation finishes. Process snapshots cannot prevent a concurrent launch or establish the identity of arbitrarily renamed executables.

Preview and installed review are read-only. They identify new, changed, unchanged, obsolete, and unexpected files by content. A deployed directory is replaced rather than merged. Ordinary deployment requires **DEPLOY** and blocks unknown files and development workspace indicators. To migrate a target with development indicators, choose **MIGRATE**, review the full inventory, approve **MIGRATE** again for that plan, then confirm **DEPLOY**. The preserved workspace includes hidden and ignored files and stays outside AddOns. The manager refuses linked files, reparse points, protected-data paths, and named NTFS streams it cannot verify. Follow the [WTF and SavedVariables exclusion](../AGENTS.md#wtf-and-savedvariables-exclusion) for every operation, including read-only diagnostics and verification. Establish isolation from the manager implementation, the exact resolved OUS targets, the authorized transaction and recovery paths, and the installed addon inventory compared with the manifest. Do not inspect, enumerate, read, hash, compare, copy, or modify either client's WTF directory or any SavedVariables files without separate explicit operator authorization. Do not scan a broader path that would traverse excluded data.

### Backups, rollback, and recovery

Each operation has its own ignored directory at tmp/ous-deploy/<client>/<transaction-id>/. The manager verifies the full byte inventory in backup/ before changing an existing target. For replacement, it moves the live directory to original/ and then renames candidate/ into place. The original and its verified backup are both retained. This requires extra disk space and a shared volume for the checkout and target. The original rename preserves the original filesystem object. The backup verification covers file membership, primary data bytes, and empty directories. It does not certify ACLs or other filesystem metadata.

The transaction.json journal records preparation, backup verification, directory moves, verification, and failure or recovery state. The two renames are separate operations. An interruption can temporarily leave the active addon absent. On a replacement error the manager attempts to restore the known original and reports the result. Unfinished transactions block later writes for that target. Use **Preview or recover an interrupted transaction** and **RECOVER** after checking the reported paths. Files that cannot be matched to the journal require manual review. Backups and recovery material have no automatic retention or deletion. The [operator-managed production retention policy](../AGENTS.md#temporary-workspace-retention) retains one verified previous runtime installation snapshot per client after normal completed operations. Use verified historical ZIPs to reinstall older published releases. Rollback restores the prior installed snapshot. A historical reinstall restores the packaged version. The current manager keeps a complete verified backup and original for each replacement. One runtime-only rollback copy, identical-package no-op handling, and simplified retirement are future work. Preserve unexpected content under current safety gates. Verify dependencies and obtain exact-path operator approval before retirement.

Rollback verifies the selected backup, binds it to the original client and target identity, and preserves the current installation before applying the verified backup. Confirm with **ROLLBACK**. A fresh installation has no prior backup. Its rollback is available only while the live installation still matches the recorded deployed inventory. Rollback then moves it out of AddOns and retains it in a new transaction. Both-target deployment preflights both targets before starting. If the second fails after the first succeeds, the first remains installed. Review and roll back that target separately if required.

### Direct Python commands

The CLI emits structured JSON. A mutation that fails or partially succeeds exits nonzero and includes the target results and available recovery paths. Preview can return successfully with blockers in the JSON so the operator can review them.

    python -B Tools/deploy_addon.py preview --target both --package <zip> --manifest <manifest>
    python -B Tools/deploy_addon.py review --target retail --package <zip> --manifest <manifest>
    python -B Tools/deploy_addon.py deploy --target retail --package <zip> --manifest <manifest> --plan-sha256 <review-hash> --confirm DEPLOY
    python -B Tools/deploy_addon.py backups --target retail
    python -B Tools/deploy_addon.py verify-backup --target retail --backup-id <id>
    python -B Tools/deploy_addon.py rollback-preview --target retail --backup-id <id>
    python -B Tools/deploy_addon.py rollback --target retail --backup-id <id> --plan-sha256 <review-hash> --confirm ROLLBACK
    python -B Tools/deploy_addon.py recover-preview --target retail --transaction-id <id>
    python -B Tools/deploy_addon.py recover --target retail --transaction-id <id> --plan-sha256 <review-hash> --confirm RECOVER

Omit the ZIP and manifest from review for inventory-only output. Omit --manifest with a package only if its versioned sidecar is adjacent. Preview a migration using --migration. To execute it, also include --migration and --migration-plan-sha256 with the same reviewed migration hash. Submit mutation commands only after the operator has approved that exact plan and target.

### Isolated operator acceptance

Use an existing verified ZIP and matching manifest with the expected fixture interfaces. Create a fresh fixture with this PowerShell setup from the development checkout:

    $fixture = Join-Path $PWD ('tmp\ous-deploy-fixtures\acceptance-' + [guid]::NewGuid().ToString('N'))
    foreach ($client in @('_retail_', '_forever_')) {
        $root = Join-Path $fixture $client
        New-Item -ItemType Directory -Path (Join-Path $root 'Interface\AddOns') -Force | Out-Null
        $interface = if ($client -eq '_retail_') { '120107' } else { '16001' }
        Set-Content -LiteralPath (Join-Path $root 'interface.txt') -Encoding Ascii -Value $interface
    }
    & '.\Tools\deployment_manager.ps1' -FixtureRoot $fixture

Confirm the title shows **ISOLATED FIXTURE**. Preview both targets, cancel a Retail deployment with lowercase deploy, then approve DEPLOY to the fixture. Review the installed files against the same ZIP, then use the backup manager to preview and approve the fresh-install ROLLBACK. Confirm the fixture addon directory was removed from fixture AddOns and the rollback transaction retained its backup. For a CLI-only preview of the same fixture:

    python -B Tools/deploy_addon.py --fixture-root "$fixture" preview --target both --package <zip> --manifest <manifest>

Run python -B -m unittest discover -s Tools -p test_deploy_addon.py for disposable coverage, including synthetic migration, process refusal, rollback, interrupted replacement, and preservation of protected files. Real installation mutation and operator acceptance were outside automated validation.

### Task 3F and 3F.1 acceptance

The operator passed all nine isolated acceptance checks, including fresh deployment and fresh-install rollback, replacement and rollback, ordinary deployment refusal for a development workspace, and explicit synthetic workspace migration. The operator reran all 23 deployment regressions successfully. The migration preserved 124 files in its verified backup and 124 in the renamed original, and installed 120 manifest-listed files. Both actual WoW installations were outside test scope.

Read-only follow-up traced the reported LICENSE hashes to the retained ZIP, manifest, and fixture transactions. The second fresh deployment journal ended in verified with the 1,212-byte LICENSE and all 120 files matching the package inventory. The later replacement preserved the same directory identity and a 1,292-byte LICENSE. Its contents were the packaged bytes followed by two identical lines, each consisting of the ASCII text OUS isolated rollback acceptance test. followed by CRLF. Hashing the in-memory prefix through the first appended line reproduced the earlier reported hash exactly.

| Reproduced contents | Bytes | SHA-256 |
| --- | ---: | --- |
| Packaged LICENSE | 1,212 | 0cfc0c6201418d943abfbfec1615e67eb2144cf62f9ffb89a10eb2d8d41a211b |
| Package plus one CRLF-terminated line | 1,252 | 6b11009ef50c9aa2ce48c847d1cfb32a32570cfa813f3d4236ec16dc0557aa37 |
| Package plus two CRLF-terminated lines | 1,292 | 57c05edde45f3d6a6339b945f38c369158096507ff5b824266e7a73e1f5d2da1 |

The preserved evidence does not establish who wrote the first appended line, which command wrote it, or exactly when it was written. The deployment verification rereads the live file hashes before writing the verified journal state. The investigation found no deployment defect and did not block acceptance.

### v1.1.3 production deployment and native acceptance

Tasks 4A and 4B completed package preparation and preflight. The accepted universal package is v1.1.3, build 2026.12.10, with Retail Interface 120107 and Forever Interface 16001. Its 120 files total 8,902,971 uncompressed bytes. The three databases are `Data/FlightData.lua`, `Data/FlightRoutingDB.lua`, and `Data/ReputationDB.lua`. The flight timing database contains 15,642 bundled Retail records. Previously accepted validation includes 78/78 maintenance regressions and 9/9 isolated Deployment Manager operator checks.

- ZIP SHA-256 `e0126ff0425e0b239cb79f78eb4fba2b4883ed9e2da3c508c8449594e75a0d33`
- Manifest SHA-256 `996a06fcd27fbea9599369f4bf498bf3ea30af0a4f238732a3d964af059a0401`

The Retail Flight Times Manager, Retail Taxi Routes Manager, Release Packager, Deployment Manager, canonical workspace migration, and both production deployments are complete. Both installs were verified against the package with 120 matching files and no unexpected or development files. The original Retail rename denial remains unexplained. Both deployments subsequently succeeded from standalone Windows PowerShell with the existing manager.

Task 4D is accepted for both clients based on operator observations.

- **Retail.** The addon appeared to work correctly apart from an initial Changelog layout anomaly. The top of the content and the upper scrollbar arrow were initially hidden. Moving and resizing OUS2 restored the display. Subsequent `/reload` and logout/login did not reproduce it. This was a transient, recovered UI layout anomaly with an unconfirmed cause. Geometry or layout initialization is a hypothesis. Defer implementation and carry the observation into the scrollbar and UI consistency audit.
- **Forever.** The operator reported “Forever client all good” and accepted the runtime result. No runtime issues were reported. The report provides no individual module test coverage.

Task 4E reconciled the production record. Task 4F reviewed retention and found no eligible retirement under the earlier policy. The operator separately authorized retiring the cancelled Retail transaction in Task 4F.1 and the completed Retail migration transaction in Task 4F.2. The retirements removed 128,247,501 and 238,406,743 logical bytes respectively, totaling 366,654,244 logical bytes. Temporary storage went from 390,289,144 logical bytes, 4,032 files, and 1,141 directories to 23,634,900 logical bytes, 253 files, and 42 directories. Journals and retirement evidence remain local. The operator accepted losing pre-migration Retail rollback. Retail retains zero generations after the intentional reset and Forever retains its complete verified generation. The final retention policy is documented in AGENTS.md.

## Retail flight times

### Windows console

Double-click **Retail Flight Times.bat** in Tools. The launcher prefers PowerShell 7 when pwsh.exe is on PATH and falls back to Windows PowerShell 5.1 only when it is unavailable. It uses the selected host's execution policy and does not retry in another host after a script error. You can also run the script directly from the repository root in PowerShell:

    & '.\Tools\retail_flight_times.ps1'

The launcher respects the current execution policy. If script execution is blocked, consult the administrator or use the direct Python commands below. The console uses Python 3.9+ on PATH and needs a Lua 5.1 compiler on PATH for generation, promotion, and the regression suite.

- **Generate** uses the ignored default input, tmp/ous-data/retail-flight-times/inputs/update.txt, when you press Enter. Alternate filenames and absolute paths inside that directory may be quoted. Use OPEN to create or open the input directory or CANCEL to return. The launcher preserves your input file. Build and locale are optional. Type RETAIL only after confirming all measurements came from Retail.
- **Review existing candidates** opens an aligned summary with database counts, signed growth, measurement counts, warnings, and a short preview of updated timings. Options 1–4 show paged additions, signed updates, removals, and warnings. Options 5–6 open the authoritative JSON report or candidate directory. Option 7 shows creation time, declarations, hashes, and available paths.
- **Promote reviewed candidate** requires explicit selection, access to the same review menu, then option 8 and two case-sensitive confirmations, YES and PROMOTE. Lowercase confirmations cancel the operation. The launcher passes the report hashes to Python. Python remains responsible for validating the candidate and baseline, backing up the current database, and replacing it atomically.
- **Open backup directory** opens it if one exists. **Run regression tests** runs the existing synthetic suite. **Help** explains the workflow and offers the underlying Python CLI help. **Exit** closes the console.

At candidate selection prompts, Enter cancels. At build and locale prompts, blank means unknown and CANCEL returns to the menu. A declined or incorrect promotion confirmation leaves production untouched. Completed and failed operations return to the menu.

### Operator acceptance

The operator accepted the Midnight Arcane console when running the PowerShell script directly in PowerShell 7.7.0 under RemoteSigned. All six synthetic fixture checks passed, covering generation from a quoted filename, selection and JSON review, cancelled promotion, successful promotion, backup integrity, and final database integrity. All 11 Python regressions also passed from the menu. The final fixture contained the expected 195, 240 and 120 second timings. The promoted file matched its expected SHA-256, the sole backup matched the original baseline, and the export was unchanged.

BAT validation was limited to locating the script in a path containing spaces and reporting and preserving the startup error code when Windows PowerShell 5.1 blocked script execution. Full interactive acceptance applies to the direct PowerShell 7.7.0 launch.

The operator later confirmed that Retail Flight Times.bat launched successfully through Total Commander after the launcher began preferring PowerShell 7.

### First Retail data promotion

The operator generated, reviewed and promoted the first real Retail export through the interactive manager. The reviewed update grew the database from 15,605 to 15,642 timings, with 42 additions, three updated durations, five obsolete short-name aliases removed in favor of their full-name routes, and no ambiguous names. The promoted file matched the reviewed candidate byte-for-byte. The backup matched the original database and the export retained its original hash. The Git diff matched the reviewed record changes and the renderer's removal of the old comment header.

### Final Task 3B.2 acceptance

The operator accepted the updated PowerShell workflow, including default update.txt selection, the structured Midnight Arcane review, numeric alignment and grouping, pagination, signed duration changes, historical reports, technical details, and pre-promotion review. Lowercase yes cancelled the confirmation. Uppercase YES followed by PROMOTE completed a verified byte-identical no-change promotion.

The final database still contains 15,642 timings and matches the approved promoted hash. The original verified backup is the only backup, the preserved export is unchanged, and both reviewed candidate pairs remain intact. Backup and candidate retention exceptions and failure handling were verified in automated temporary fixtures. This operator smoke test did not require a real backup or candidate to be pruned.

### Direct Python commands

The operator identifies the existing Data/FlightData.lua as a database of Retail measurements. Export timings via OUS2 Flight Master on Retail and save a copy of the input under tmp/ous-data/retail-flight-times/inputs/. Keep the original export. The tool leaves both the input and production database intact during generation.

    python -B Tools/update_retail_flight_times.py generate --client retail --input tmp/ous-data/retail-flight-times/inputs/export.txt

--client retail is an explicit declaration that all measurements are from Retail. Optionally add --build and --locale to document known values. The report records these as operator declarations, or unknown if omitted. The export format cannot verify provenance or detect mixed-client inputs. The tool rejects an explicitly declared Forever input. Use a fresh, known Retail-only export when the provenance of an existing capture is unclear.

Review the generated FlightData.candidate.lua and review.json under tmp/ous-data/retail-flight-times/candidates/. The report lists additions, changed durations, removals, transfers, duplicate rows and ambiguous names. Identical duplicates collapse. Zero durations do not replace measured times. Unambiguous legacy transfers and cleanup are retained, and ambiguous measured timings stay in the candidate for review.

A legacy transfer preserves the old duration when moving it to a fully qualified route with no measurement. A legacy replacement removes the old alias when a measured full-name route supersedes it. New reports record the replacement and both durations under `legacy_replacements`, separately from `legacy_transfers`. These links explain removals already counted in the semantic diff. A removal without an explicit link remains a warning. Historical reports still open and show replacement metadata as not recorded. The console does not infer missing links.

After explicit operator approval, use the candidate path and the two SHA-256 values from the reviewed report:

    python -B Tools/update_retail_flight_times.py promote --candidate <candidate-path> --candidate-sha256 <candidate-hash> --baseline-sha256 <baseline-hash> --confirm-production

Promotion verifies the reviewed hashes and the current baseline, checks Lua syntax, creates and verifies a uniquely named backup under tmp/ous-data/retail-flight-times/backups/, and atomically replaces Data/FlightData.lua in the development checkout. Review the resulting database diff before any release or deployment. Local inputs, reports, candidates and backups are ignored by Git. Run python -B -m unittest discover -s Tools -p test_update_retail_flight_times.py for the synthetic-fixture tests.

After a successful replacement and byte verification, Python keeps the newest three backups in its checksum-named format, including the backup just created. Retention uses file modification time and filename to break ties. It checks each eligible file's SHA-256 before removal and leaves older unmarked, unrelated, linked or unverified files alone. Cleanup problems are reported separately from successful promotion.

If a candidate is byte-identical to the reviewed baseline, promotion still verifies the hashes, then leaves Data/FlightData.lua and all backups intact. A formatting-only change is reported separately and still requires the normal promotion approval.

After a verified replacement or a verified byte-identical promotion, Python also retires obsolete candidate pairs from the ignored Retail candidates directory. It keeps the newest three verified generated directories by report modification time, breaking ties by directory name. It also keeps the selected candidate and any older candidate whose reviewed baseline still matches the current database and whose bytes would change it. Those exceptions can leave more than three candidates. The tool checks the generated directory name, exact two-file layout, report metadata and candidate hash. Unrecognized, malformed, incomplete, modified or linked entries stay in place. The candidate and its report are retired as a pair, and cleanup failures are reported separately.

Candidate retention does not run during generation, review, cancellation, or failed promotion. An identical promotion can retire obsolete candidates while leaving the database and all backups intact. Backup retention is a separate operation that runs only after a verified replacement.

The current shared Flight Master and Flight Routing consumers can still fall back to bundled Retail timings on Forever. That runtime concern is outside this tool's scope. Future work needs to investigate a separate Forever timing store, Legacy perk-dependent durations, and client-specific database selection. Keep the two data sets separate and collect Forever measurements directly when that workflow is authorized.

## Retail Flight Data Manager

Launch **Retail Flight Data.bat** from Tools or run the PowerShell entry point directly:

    & '.\Tools\retail_flight_data.ps1'

The launcher prefers PowerShell 7 from PATH and falls back to Windows PowerShell 5.1 when PowerShell 7 is unavailable. It respects the selected host's execution policy and returns that host's exit code. The main menu shows the development checkout and opens Flight Times Manager, Taxi Routes Manager, or Help. Enter 0 in a submenu to return to the main menu. The existing **Retail Flight Times.bat** and direct PowerShell script still work independently. For standalone routing, run the following command and use 0 to exit.

    & '.\Tools\retail_taxi_routes.ps1'

Flight Times maintains Data/FlightData.lua from OUS2 timing exports. Taxi Routes maintains Data/FlightRoutingDB.lua from wow.export CSVs. The two Python engines, candidates, and backups are independent and both tools require Retail-only inputs.

### Taxi routing workflow

1. Choose **Generate taxi routing candidate** and press Enter to use D:\Wow.export.data\TaxiNodes.csv and D:\Wow.export.data\TaxiPath.csv. You can enter alternate paths, including quoted paths with spaces. OPEN opens the relevant input folder. CANCEL returns to the menu. Inputs are read in place. TaxiPathNode.csv is outside this workflow.
2. Enter any known build, locale, wow.export version and export date, then type RETAIL exactly. The report records these as operator declarations and leaves unknown fields unknown. Per-file modification times are filesystem metadata. CSV validation establishes file structure, references and the exact input hashes. Client, build and locale require independent provenance before they can be treated as verified.
3. Choose **Review existing candidates** for node and directed connection totals, signed growth, paginated changes, and warnings. Review includes validation outcomes, excluded node identities and zero-endpoint path IDs, technical details, and links to the full JSON and candidate directory. An edge always identifies its source and destination in order.
4. Choose **Promote reviewed candidate**, select and review the exact candidate, then choose **Continue to production confirmation**. Type YES and PROMOTE exactly. A different token cancels. Python checks the reviewed candidate and baseline hashes and semantic changes, rejects a stale baseline or a modified candidate, validates Lua 5.1 syntax, verifies the backup, and replaces the development database atomically. A formatting-only change can still change file bytes. A verified byte-identical promotion leaves the database and all backups untouched.

The report pairs FlightRoutingDB.candidate.lua with review.json under the Git-ignored tmp/ous-data/retail-taxi-routes/candidates/. It records provenance, hashes, parsed CSV metadata, before/after counts, individual changes and validation concerns. The graph uses the existing node ID, label, directed edge and cost schema. The name filters, Labyrinth label exceptions, accepted identical duplicates and zero/filtered endpoint exclusions follow the legacy builder. Conflicting identities or costs, malformed records and missing positive endpoints abort generation.

Changed promotions keep the newly verified routing backup and up to two other verified recent backups under tmp/ous-data/retail-taxi-routes/backups/. Candidate housekeeping runs after successful changed or byte-identical promotion. It keeps the three newest verified pairs, the selected pair, and older changed candidates that are still actionable against the current baseline. Ties use the entry name after modification time. Unrecognized or unsafe paths, incomplete pairs, unexpected files and checksum failures leave the affected entries untouched. Cleanup problems are reported separately from promotion. Legacy Scripts files and working directories are separate.

Historical routing pairs named Odysseus_RoutingDB.candidate.lua retain review support and may be promoted only through the same candidate hash, baseline hash, graph, Lua, and approval checks as new pairs. Generate a fresh candidate if those checks fail. Routing retention only recognizes the new candidate filename and checksum-named FlightRoutingDB.lua backups. Existing historical pairs and older backup names stay outside automatic cleanup. Timing candidate, backup, and report formats are unchanged.

The local reputation generator at Scripts/scraper.py writes Data/ReputationDB.lua. Its inputs and workflow are unchanged.

    python -B Tools/build_retail_taxi_routes.py generate --client retail
    python -B Tools/build_retail_taxi_routes.py generate --client retail --nodes "D:\Exports\Taxi Nodes.csv" --paths "D:\Exports\Taxi Paths.csv"
    python -B Tools/build_retail_taxi_routes.py promote --candidate <reviewed-candidate-lua> --candidate-sha256 <reviewed-candidate-hash> --baseline-sha256 <reviewed-baseline-hash> --confirm-production

Generation accepts optional --build, --locale, --export-version and --export-date declarations. Use --date YYYY.MM.DD to set the rendered header date explicitly. Add --approve-existing-changes only after reviewing and approving removals or changes to existing records. Both operations accept --luac for an explicit Lua 5.1 compiler path.

### Task 3C validation

Run python -B -m unittest discover -s Tools -p test_build_retail_taxi_routes.py for the routing fixtures. Validation completed before operator review included 16 routing regressions, all 21 Flight Times regressions, Windows PowerShell 5.1 syntax, PowerShell 7 console fixtures, BAT host-selection and exit-code fixtures, legacy generator parity, and real-data candidate generation. Cancellation, changed promotion, verified backup, byte-identical promotion, and retention were validated with automated disposable fixtures.

The operator accepted the unified manager layout and BAT launcher, both submenu return paths, and the Taxi Routes structured review and technical details. All displayed hashes matched the generation report. Operator acceptance covered review only.

The operator-declared Retail export from 2026-12-10 01:57 produced a candidate that retained all 1,007 taxi nodes and 4,041 directed connections, with zero semantic changes. The only byte difference was the Lua header date. The operator decided to keep the candidate and its report as evidence and leave the production routing database unchanged.

The historical report displays Europe/Bucharest because that timezone was manually supplied in the generation command's export-date argument. The operator confirmed Europe/Athens as the correct timezone. Both zones were UTC+02:00 on the export date. The original report is preserved. The tool records the date text supplied by the operator and uses separate fields for filesystem timestamps.
