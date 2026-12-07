# OUS Retail / Forever Compatibility Audit

Recorded: 2026-11-05. OUS baseline: 1.0.9, including the uncommitted hybrid-loading changes.

## 1. Purpose and scope

This report records the completed read-only compatibility audit of one shared OUS codebase across Retail and Forever. It preserves that audit's findings and defines remaining native validation; this documentation pass does not repeat the Blizzard source investigation or establish new runtime results.

| Client | Version/build | Game type | Interface | Local source revision |
| --- | --- | --- | --- | --- |
| Retail | 12.1.5.70783 | standard | 120105 | `wow-ui-source`, branch `live`, `297d7aaaa736f346b3e036f38ee088eaf7f8c07f` |
| Forever | 1.60.1.70790 | camelot | 16001 | `wow-ui-source-forever`, branch `forever`, `eac30af597e5aaa43a60f6675ef5fdcea100375f` |

The preceding audit verified both mirrors' `version.txt` and Git revision identifiers. Installed build metadata independently agreed. These are frozen research baselines, not claims about future source revisions or clients.

Implementation authority was the current working tree at HEAD `00f853a`, including existing changes in `OdysseusUtilitySuite.toc`, `xpbar_engine.lua`, `Config2/OUS2Page_XPBar.lua`, `xpbar_favorites.lua`, `xpbar_data.lua`, and `Odysseus_RoutingDB.lua`. The TOC declared Version 1.0.9 and X-Build-Date 2026.10.26. Repository guidance still described an earlier Interface list and Retail-only scope; the actual TOC and authorized hybrid audit governed this assessment.

Evidence classifications:

- **CONFIRMED INCOMPATIBILITY:** verified client-specific difference demonstrably affecting OUS incorrectly.
- **POTENTIAL RISK:** source-supported concern requiring native testing.
- **COMPATIBLE BY SOURCE:** inspected contracts and implementation paths support the approach; native equivalence is not certified.
- **USER-TESTED:** bounded user-reported native observation.
- **UNKNOWN:** insufficient evidence, including complete game-data coverage.

Source inspection, API availability, static checks and native acceptance are separate evidence categories. The audit did not execute either game client or establish exhaustive protected-call, taint, geometry, transaction or secret-value safety.

## 2. Executive summary

No confirmed mandatory compatibility fixes were identified. Retain the existing shared architecture with native conditional loading and localized guards. No dedicated Forever compatibility Lua files, corresponding Retail adapters, separate engines or SavedVariables migrations are currently justified.

The user reports general successful operation in both clients, no observed Lua errors during initial Forever testing, and no observed problem after copying Retail OUS SavedVariables into Forever. These are useful bounded observations, not module-by-module certification.

Follow-up recorded 2026-11-09: a localized FlightMaster TaxiFrame owner-recognition defect was corrected, and the user confirmed Hide Blizzard Tooltip working in Forever and Retail. Section 4.1 records the failure, correction and bounded native acceptance; the original audit baseline remains historical.

## 3. Current hybrid implementation

The production TOC declares `## Interface: 120105, 16001`. Its 45 entry points comprise 40 first-party files and five library entry points; the library XML entries resolve to their Lua files. All listed files existed in the audited tree.

Load order remains libraries, Core, six data files, engines, standalone Help, OUS2 theme, shell, scale control, then pages. No additional compatibility layer participates in initialization.

- `xpbar_delves.lua [AllowLoadGameType standard]` restricts the Delves engine to Retail.
- `Config2\OUS2Page_Delves.lua [AllowLoadGameType standard]` similarly restricts its settings page.
- `OUS.UpdateBar()` guards `OUS.UpdateDelveBar`; the zone-change path guards `OUS.TriggerAggressiveDelveCheck`.
- Shared XP core still creates a hidden Delves frame and retains defaults/session fields. Shared font, dimensions, border and positioning helpers therefore retain valid objects without the optional engine.
- The XP Bar hub omits its Delves card when the engine export is absent. Delves is absent from the shell's ordinary navigation order, and Forever does not register its page. No other engine or Toolbox entry was found to require Delves-specific exports.

The `standard` path retains the Delves engine and page in their established positions. Source supports preserved Retail wiring; native Retail regression acceptance remains pending. Shared Delves defaults and saved settings should remain intact.

## 4. Module compatibility matrix

Source references S1-S12 in section 11 support the findings below. USER-TESTED general operation is recorded separately in section 9 and does not turn individual rows into native passes.

| Module / production owners | Relevant boundary | Classification and limit |
| --- | --- | --- |
| Core | Metadata, map/instance diagnostics, login/default initialization, LDB/LibDBIcon launcher | COMPATIBLE BY SOURCE. Optional public entry points are guarded. S1, S2. |
| XP Bar / Reputation: `xpbar_core.lua`, `xpbar_engine.lua`, `xpbar_favorites.lua` | XP, reputation, friendship/renown, faction/zone/scenario events | COMPATIBLE BY SOURCE; XP cap heuristic is a POTENTIAL RISK. Enumeration and nil handling avoid requiring every bundled faction. S2, S3. |
| Session Stats: `xpbar_sessionstats.lua` | Currency, money, merchant and repair observations/callbacks | COMPATIBLE BY SOURCE for inspected contracts; built-in Midnight crest relevance is UNKNOWN on Forever. Transaction acceptance remains pending. S3, S5. |
| Delves: `xpbar_delves.lua`, `Config2/OUS2Page_Delves.lua` | Optional Delves engine, configuration and navigation | Excluded on Forever; shared dependency guards are coherent. Retail native regression is pending. S10. |
| FlightMaster: `Flightmaster.lua` | Taxi APIs, world positions, tooltip ownership, flight/landing events | COMPATIBLE BY SOURCE; Hide Blizzard Tooltip is USER-TESTED after the TaxiFrame correction (section 4.1). Route eligibility, timings and broader tooltip coexistence remain pending. S2, S4. |
| FlightRouting: `FlightRouting.lua` | Taxi routes and map canvases | COMPATIBLE BY SOURCE. Inspected taxi/provider Lua/XML match. First-open/load-on-demand cleanup remains a lifecycle test case. S4. |
| Utilities: `Utilities.lua` | Waypoints/chat, repair, queued junk selling, optional action artwork | COMPATIBLE BY SOURCE with merchant transactions pending. Forever merchant/input behavior differs; artwork guards and combat deferral exist. S2, S5, S9. |
| Openables: `Openables.lua` | Bag/item/collection eligibility; secure manual macro and optional automatic use | COMPATIBLE BY SOURCE for inspected contracts; combat visibility and automatic-use permission are POTENTIAL RISKS. S5, S6. |
| AutoRemount: `AutoRemount.lua` | Player casting, loot, spells, mounts, crafting/form/combat guards | COMPATIBLE BY SOURCE. Spell coverage, mount eligibility and restricted contexts remain native checks. S7. |
| StatsBar: `StatsBar.lua` | Stat/spec APIs, permission predicate, restriction/stat/equipment events | COMPATIBLE BY SOURCE. Explicit no-combat and secrecy-permission checks are retained; native restriction recovery is pending. S8. |
| Fishing Tracker: `Fishingtracker.lua` | Profession selection, player casting, loot/items/currencies/tooltips | COMPATIBLE BY SOURCE. Forever still selects Fishing as the fourth profession return. Rod slot, spell/zone data and catch classification remain native/data checks. S5, S7, S11. |
| Faster Loot: `Fasterloot.lua` | Loot events, timers, manual/error reveal and LootFrame parenting | API/event contracts are COMPATIBLE BY SOURCE; Forever's changed frame lifecycle is a POTENTIAL RISK. S5. |
| Toolbox: `Toolbox.lua` | Shared OUS public calls and ordinary frames | COMPATIBLE BY SOURCE; no Delves-specific dependency found. Native popup/drag behavior pending. |
| Help: `Help.lua` | Static ScrollBox and shared templates | COMPATIBLE BY SOURCE. Remaining Delves prose does not expose actionable navigation. S12. |
| JunkBroker: `JunkBroker.lua` | LDB, bag/item reads, Session Stats callbacks | COMPATIBLE BY SOURCE. Read-only display; no separate selling engine or persistent DB. S5. |
| OUS2: theme, shell, scale control and all fourteen `OUS2Page_*.lua` files | Shared templates, native sliders, ScrollBox, tooltips and module entry points | COMPATIBLE BY SOURCE. Geometry, input, dropdowns and combat recovery pending. S6, S12. |
| Bundled libraries | LibStub, CallbackHandler, LibDataBroker, LibDBIcon, LibSharedMedia | Load dependencies resolve; no verified Forever-specific integration requirement. Native presentation/assets remain bounded by actual use. |
| `FlightData.lua`, `Odysseus_RoutingDB.lua` | Bundled flight timings and routes | Shared formats supported; complete cross-client route/data accuracy UNKNOWN. |
| `xpbar_data.lua` | Factions and quartermaster/map data | Shared format supported; complete client-specific ID/waypoint semantics UNKNOWN. |
| `AutoRemountSpells.lua` | Gathering authority and exclusions | Shared format supported; exhaustive Forever spell coverage UNKNOWN. |
| `StatsBarSpecPriority.lua` | Spec-indexed presentation priorities | Shared lookup/fallback supported; complete applicability to Forever specializations UNKNOWN. |
| `OpenablesDB.lua` | Item quantity thresholds | Shared format supported; complete item/content coverage UNKNOWN. |

The preceding audit found documentation entries in both mirrors for all 57 distinct literal event registrations in the production Lua entry points; compared event blocks agreed. Matched namespaced API function entries agreed in inspected signatures/restrictions. Four referenced legacy functions lacked matching generated entries: `C_PetJournal.GetNumCollectedInfo`, `C_PetJournal.GetPetInfoByItemID`, `C_ToyBox.GetToyInfo`, and `C_Scenario.GetInfo`. Blizzard callers supplied additional evidence, not complete generated contracts. Widget-method comparison separately identified the frame-strata difference below.

### 4.1. FlightMaster tooltip correction — follow-up recorded 2026-11-09

OUS 1.0.9 originally recognized FlightMap pin owners but not native TaxiFrame button owners. The user reported that Hide Blizzard Tooltip worked in Retail while Forever displayed both Blizzard and OUS tooltips. The first TaxiFrame extension retained an incorrect requirement that the native button be directly parented to `TaxiRouteMap`; that correction failed native acceptance.

Controlled Forever diagnostics then captured three corresponding destination Show-hook records with owner `TaxiButton3`, parent `TaxiFrame`, index 3, matching registered button identity, visible TaxiFrame and an active taxi-map flag. FlightMaster, Show Map Tooltips and Hide Blizzard Tooltip were enabled. Recognition failed with `parent-mismatch`, the outcome was `owner-not-recognized`, and suppression was not attempted. This identifies the rejected parent condition, rather than a demonstrated failure or re-show after `GameTooltip:Hide()`.

The relevant source evidence is the same in both recorded mirrors (S4): `Blizzard_UIPanels_Game\Shared\TaxiFrame.lua:58` supplies `TaxiRouteMap` during button creation, while `TaxiFrame.xml:3` explicitly declares `parent="TaxiFrame"` in `TaxiButtonTemplate`. The native enter handler assigns the button as GameTooltip owner at Lua line 137 and shows the populated tooltip at 208; the leave handler hides it at 212. Runtime evidence establishes `TaxiFrame` as the actual parent in the failing Forever case.

The final shared helper accepts either verified parent, `TaxiFrame` or `TaxiRouteMap`, while retaining TaxiFrame visibility, valid node range and exact registered `TaxiButton<ID>` identity checks. It adds no client-specific branch. The original Retail FlightMap recognition path, destination lookup, current-node "You are here" policy, independent OUS tooltip and ownership-sensitive leave/hide, map-close, setting-change and module-disable cleanup are preserved. Temporary diagnostic functions, records and callbacks were removed before runtime acceptance.

**USER-TESTED:** the user confirmed Hide Blizzard Tooltip working after the final correction in Forever 1.60.1.70790 (`camelot`) and confirmed existing tooltip behavior working in Retail 12.1.5.70783 (`standard`). OUS version remains 1.0.9. This records the reported successful behavior; it does not certify every tooltip, third-party addon profile, combat condition or cleanup transition. Character level/class, input mode and a complete scenario-by-scenario test record were not supplied for this acceptance.

The dedicated tooltip result is PASS in section 9. Current-node behavior, node-to-node movement, pin leave, close/reopen, both option transitions, module disable, unrelated tooltips and third-party coexistence remain pending for this follow-up wherever not explicitly reported. Historical release test records remain valid within their original scope and are not expanded by this observation.

## 5. Verified source differences

| Difference | OUS relevance and assessment | Evidence |
| --- | --- | --- |
| StatusTrackingBar ownership/layout | Retail loads the manager through Blizzard_ActionBar; Forever uses Blizzard_StatusTrackingBar and adds sizing/layout behavior. `OUS.ApplyBlizzardKiller()` checks the global object, so relocation alone does not require an adapter. Native hiding/recovery is unverified. | S9 |
| Frame-strata secrecy | Forever adds a secret-return aspect to `GetFrameStrata()` and changes secret-argument handling for `SetFrameStrata()`. OUS generally sets literals; its Fishing Tracker and junk-animation strata-copy sites pass the result directly without comparison/formatting. No incompatible use was demonstrated. | S12 |
| Extra Action Bar | Forever's Camelot override disables the placeholder; its developer comment says Camelot has no extra action bar or binding. OUS guards the objects and defers artwork changes in combat. The comment is source policy evidence, not runtime proof. | S9 |
| Loot-frame lifecycle | Forever adds transitions, gamepad focus and error handling. Faster Loot reparents LootFrame and hooks shown-state updates, making native reveal/recovery testing relevant. | S5 |
| Delves API presence versus OUS scope | Forever contains Delves API documentation; companion configuration allows `standard, camelot`, while the difficulty picker allows `standard`. OUS's standard-only exclusion is its supported feature boundary, not proof that all Delves facilities are absent on Forever. | S10 |

Confidence is high for these source differences at the recorded revisions. Their actual native effects on every OUS path remain bounded by reported observations and pending tests. None was classified as a confirmed breaking incompatibility.

## 6. Potential risks and unknowns

1. **XP cap detection:** `OUS.UpdateBar()` uses zero current XP plus `UnitXPMax() > 1000000`, or XP-disabled state, to select capped behavior. The optional `[mLVL]` token receives a fixed `90`. Both Blizzard baselines calculate effective maximum level from player/expansion limits. This proves the calculations differ, not a failing Forever character or a specific Forever cap. Test capped reputation mode and token output before changing code. S2.
2. **Faster Loot lifecycle:** the hidden-parent strategy interacts with Blizzard visibility, close, error and input lifecycles. OUS has reveal paths for manual loot, fishing, locked/roll-required loot and full bags; source cannot establish native success for every path. Include input-mode transitions if gamepad mode is used. S5.
3. **Openables paths:** secure manual clicks use `type=macro` and `/use item:ID`, supported by both inspected secure dispatchers. Optional Auto Open separately invokes `C_Container.UseContainerItem` after request/slot/eligibility revalidation. Combat entry hides the secure button and container. Neither no-combat state nor request revalidation alone proves automatic-use permission or protected visibility safety. Test these paths independently in both clients. S5, S6.
4. **Client data:** bundled factions, currencies, maps, spells, recipes, mounts and item thresholds are not validated merely by API existence. Session Stats' five Midnight crest IDs have nil-guarded lookups, but useful Forever resource coverage is not established. No actual harmful ID collision or incorrect route was demonstrated. S3.
5. **Restricted values and transactions:** StatsBar explicitly requires stat-read permission independently of combat. Player-only casting filters avoid ordinary non-player cast restrictions, but per-spell secrecy exceptions remain documented. Mount eligibility, merchant funding/accounting, optional item use, protected writes, tooltip taint and restricted-map behavior still require focused observations. S7, S8.

These are shared or bounded client-sensitive risks, not mandates for adapters. Source availability must not be promoted to permission, identical data or runtime equivalence.

## 7. SavedVariables compatibility

The existing schema remains appropriate: `OdysseusDB` and `OdysseusFishingDB` are account-wide; `OdysseusCharDB` is per-character. Initialization merges missing defaults and preserves established settings. Unused Delves settings can remain without migration or deletion.

The preceding audit inspected filesystem metadata without reading SavedVariables contents. Both `_retail_\WTF` and `_forever_\WTF` existed as ordinary directories. Discovered OUS save files had distinct filesystem identities, link counts of one, and no junction/symbolic-link ancestors along their paths. This establishes separation of the inspected files; it does not exclude external copy/synchronization software.

The user reports that copying Retail OUS SavedVariables into Forever produced no observed problem. This is USER-TESTED for that reported copy only; affected characters, settings and exercised features were not exhaustively enumerated.

Shared schema does not guarantee semantic portability of mount selections, favorite faction IDs, custom gathering triggers, history or learned flight times. No actual problematic transfer was established. Preserve both stores and all character/account settings. No migration, client-keyed schema or automatic cleanup is recommended.

## 8. Architecture decision

| Option | Correctness / maintenance | TOC and persistence | Regression / combat safety |
| --- | --- | --- | --- |
| A. Shared files, conditional loading and localized guards | Fits verified boundaries; least duplication | Existing order and schema suffice | Smallest regression surface; native protected/runtime checks still needed |
| B. Shared files plus client adapters | Useful for a verified difference requiring normalization; none currently requires this | Adds adapter-order and initialization dependencies; schema need not change | Adds branches; does not itself solve taint or permission restrictions |
| C. Separate selected engines | Justified only by substantially different required behavior | More load branches and risk of divergent defaults | Highest duplication and independent testing cost |

**Decision: retain A; add no compatibility code now.** Reconsider after a reproduced client-specific defect or a verified contract difference demonstrably affects an OUS call path and cannot be handled safely by a localized correction. An adapter proposal must then identify the exact difference, responsibility, load condition, safe shared call boundary and whether a corresponding Retail implementation is necessary.

## 9. Native validation checklist

Status vocabulary: **PASS (tested)**, **FAIL (reproduced)**, **PENDING (not yet tested)**, **NOT APPLICABLE**. PASS may record a bounded user report; it does not imply independent reproduction. General observations do not populate scenario-specific passes.

| Existing observation | Retail | Forever | Coverage limit |
| --- | --- | --- | --- |
| General OUS operation | PASS (tested) | PASS (tested) | User-reported general operation; no exhaustive module inventory |
| Initial Forever test: no observed Lua errors | NOT APPLICABLE | PASS (tested) | User-reported initial session only |
| Retail OUS SavedVariables copied into Forever without observed problem | NOT APPLICABLE | PASS (tested) | User-reported transfer; detailed settings/scenario coverage unspecified |

Except for the bounded FlightMaster tooltip confirmation and the intentionally excluded Forever Delves feature, scenario rows below remain pending. Retail columns explicitly retain regression acceptance.

| Priority / module | Scenario and expected observation | Retail | Forever |
| --- | --- | --- | --- |
| 1 - XP/Reputation | Leveling, XP gain/rested XP, level transition and XP-disabled mode display correctly | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - XP/Reputation | Capped character selects useful reputation; watched-faction clearing/fallback and `[mLVL]` output are appropriate | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - Favorites | Save/reload/relog persistence, selection, hover and scrollbar behavior work | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - Faster Loot | Ordinary autoloot and intentional manual-modifier loot work | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - Faster Loot | Fishing yield, locked/roll-required items, full bags and max-count errors reveal usable loot UI; repeated close/reopen recovers | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - Openables | Repeated secure clicks, quantity thresholds, delayed item data and changing bag slots remain coherent | PENDING (not yet tested) | PENDING (not yet tested) |
| 1 - Openables | Combat entry/cancellation and post-combat recovery produce no blocked action; Auto Open tested separately with setting enabled | PENDING (not yet tested) | PENDING (not yet tested) |
| 2 - FlightMaster tooltip | Hide Blizzard Tooltip works after final TaxiFrame owner correction; existing Retail tooltip behavior works (user report, section 4.1) | PASS (tested) | PASS (tested) |
| 2 - FlightMaster/Routing | First map open after login, hover/leave/close, route lines, flight timer/landing and learned timings work for actual eligible routes | PENDING (not yet tested) | PENDING (not yet tested) |
| 2 - Utilities | Personal/guild repair, junk blacklist, stack sale values and Session Stats accounting agree; early close/reopen cancels stale work | PENDING (not yet tested) | PENDING (not yet tested) |
| 2 - AutoRemount | Gather/empty/failed loot, combat, crafting, forms and mount eligibility behave; Spy never arms remounting | PENDING (not yet tested) | PENDING (not yet tested) |
| 2 - Fishing Tracker | Profession/rod display, catch/currency classification, session and history behavior work in actual zones | PENDING (not yet tested) | PENDING (not yet tested) |
| 2 - StatsBar | Stat/spec display and cache behave across combat/restriction changes; refresh only after permission returns | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - Core/OUS2 | Login/reload/zoning, `/ous`, `/ous2`, launcher, all supported pages, settings refresh and persistence work | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - OUS2 UI | Dropdowns, tooltips, resize handles, final-content scroll reachability, hide/reopen and combat recovery work | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - Toolbox/Help/JunkBroker | Drag/lock and popups, Help tabs/scrolling, bag loading and session totals work | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - Data/content | Relevant factions, waypoints, currencies, items, spells, spec priorities and route presentation are meaningful | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - Delves boundary | Engine/page/card present on Retail; absent on Forever while shared XP updates continue | PENDING (not yet tested) | PENDING (not yet tested) |
| 3 - Delves feature | Companion/journey, positioning, completion and exit transitions remain correct | PENDING (not yet tested) | NOT APPLICABLE |

For applicable loot/merchant/UI scenarios, include gamepad/input-mode transitions if that mode is used; no gamepad test has been reported.

Future results must record: date, actual client build/game type, character level/class, relevant module/settings and input mode, exact scenario, expected and observed result, status, and full error/context if reproduced. Record Retail regressions and Forever failures separately. Replace a pending status only with evidence for that specific scenario; do not infer untested branches from a successful session.

## 10. Findings and follow-up policy

The original audit identified **no mandatory compatibility fixes**. The later verified FlightMaster owner-recognition defect is corrected and user-confirmed in both clients (section 4.1); no outstanding mandatory tooltip correction is established by the current evidence. Broader native validation remains pending, starting with Priority 1.

Fix reproduced defects or source-justified risks with the smallest safe localized change. Preserve existing behavior, module ownership, load order and SavedVariables. Dedicated Forever files require a verified difference that genuinely needs separation; architectural symmetry alone is insufficient.

Optional polish includes stale Delves help wording (including its left-navigation reference) and client-appropriate content presentation. These are separate from mandatory compatibility work and do not justify broad refactoring, speculative data replacement or database cleanup.

## Phase 4D release follow-up — 2026-12-07

OUS v1.1.0 declares Retail Interface 120107 and Forever Interface 16001. The Forever Flight Map engine and page are camelot-only. Shared FlightMaster and FlightRouting remain independent. Delves retains its standard-only engine and page. Forever Flight Map defaults to enabled with Clean Idle and zone names off. Core preserves explicitly saved settings, including a disabled master and either alternate route policy.

The operator reported 74/74 passed in the completed production checklist. These are Forever 1.60.1.71309 Southshore smoke (14/14) and functional settings (20/20), Alliance Kalimdor (13/13), one discovered Horde flight point at Thunder Bluff (10/10), combat recovery (7/7), and the sampled Retail regression (10/10). Separate visual acceptance covered Forever Map navigation, card appearance and navigation, page layout and the 14/11/3 Forever and 14/10/4 Retail dashboard counters. Retail checks included the absent Forever navigation and card, existing FlightMaster and cyan FlightRouting, and stock artwork and quest markers.

OUS2's intentional combat closure was exercised. The operator reopened it manually after combat and verified enhancements again. Configuration changes during combat were outside the test design. Horde multi-destination routing, comprehensive taint investigation and unexercised native edge cases remain open. The older compatibility matrix and checklist above retain their original scope, including a broader audit of Forever modules such as Fishing Tracker. The final v1.1.0 smoke test passed **8/8 on Forever** and **6/6 on Retail**. Forever loaded without Lua errors, showed version 1.1.0 and build date 2026-12-07, showed the v1.1.0 in-game changelog, retained existing preferences, ran the map enhancements and Clean Idle, and showed counters of 14/11/3. Retail loaded without Lua errors, showed the version, build date and changelog, omitted the Forever navigation and card, showed counters of 14/10/4, and retained FlightMaster and FlightRouting behavior.

The final smoke test passed **14/14**, for **88/88 combined scoped native checklist results**, plus visual acceptance. Native fresh-install defaults had no separate run. Default merging was validated offline. Earlier pending changes outside the Forever Flight Map checklist retain their own acceptance scope.

This source ledger preserves locations from the preceding audit, without claiming a new investigation. Paths below are relative to these exact read-only local mirror roots:

- **R:** `D:\WowDEV\Reference\Blizzard\wow-ui-source`
- **F:** `D:\WowDEV\Reference\Blizzard\wow-ui-source-forever`
- Each source path in the table begins beneath `Interface\AddOns\` unless stated otherwise. Line numbers belong to the frozen revisions in section 1.

## 11. Sources and evidence

OUS implementation anchors: [TOC](../OdysseusUtilitySuite.toc), [Core](../Core.lua), [XP core](../xpbar_core.lua), [XP engine](../xpbar_engine.lua), [Favorites](../xpbar_favorites.lua), [Session Stats](../xpbar_sessionstats.lua), [Delves engine](../xpbar_delves.lua), [XP Bar page](../Config2/OUS2Page_XPBar.lua), [Delves page](../Config2/OUS2Page_Delves.lua), [OUS2 shell](../Config2/OUS2Config.lua), [Faster Loot](../Fasterloot.lua), [Openables](../Openables.lua), [Utilities](../Utilities.lua), [AutoRemount](../AutoRemount.lua), [StatsBar](../StatsBar.lua), [Fishing Tracker](../Fishingtracker.lua), [FlightMaster](../Flightmaster.lua), [FlightRouting](../FlightRouting.lua), [Toolbox](../Toolbox.lua), [Help](../Help.lua), [JunkBroker](../JunkBroker.lua).

| ID | OUS boundary | Paired Blizzard evidence |
| --- | --- | --- |
| S1 | Core metadata/initialization | R/F `Blizzard_APIDocumentationGenerated\AddOnsDocumentation.lua:164` (`GetAddOnMetadata`). |
| S2 | XP cap and map guards | R `Blizzard_APIDocumentationGenerated\UnitDocumentation.lua:3349`, F `:3474` (`UnitXP`); R/F `Blizzard_SharedXML\GameRulesUtil.lua:134,192`; R/F `Blizzard_APIDocumentationGenerated\MapDocumentation.lua:49`. OUS `UpdateBar` at engine line 654 and fixed cap/display values at 665. |
| S3 | Reputation/renown/currencies | R/F `Blizzard_APIDocumentationGenerated\ReputationInfoDocumentation.lua:48`, `MajorFactionsDocumentation.lua`, `CurrencyInfoDocumentation.lua:248`. OUS `GetFactionDetails` at engine line 282; Session Stats built-in resources at line 21 and nil-guarded lookup at 333. Forever adds progression information while retaining inspected OUS fields. |
| S4 | Taxi/provider and XML | R/F `Blizzard_APIDocumentationGenerated\TaxiMapDocumentation.lua:11`; `Blizzard_FlightMap\FM_FlightPathDataProvider.lua:233,240,271` and associated `.xml:3`; `Blizzard_UIPanels_Game\Shared\TaxiFrame.lua` and `.xml`. Inspected provider and taxi Lua/XML were identical. |
| S5 | Loot, merchant and inventory | R/F `Blizzard_APIDocumentationGenerated\LootDocumentation.lua:218,229`, `ContainerDocumentation.lua:584`; R `Blizzard_UIPanels_Game\Mainline\LootFrame.lua:138` and `.xml:120`, F `.lua:202` and `.xml:123`; R `Blizzard_UIPanels_Game\Mainline\MerchantFrame.lua:66`, F `:68`. OUS Faster Loot parenting starts at 17; Utilities sale call at 849. |
| S6 | Secure manual item use | R `Blizzard_FrameXML\SecureTemplates.lua:447`, F `:450`; R/F `Blizzard_FrameXML\SecureTemplates.xml:4`. OUS Openables secure creation at 363, macro attributes at 518, automatic path at 633 and combat-entry handling at 708. |
| S7 | Mounts/spells/player casts | R `Blizzard_APIDocumentationGenerated\MountJournalDocumentation.lua:596`, F `:614`; R `UnitDocumentation.lua:4699`, F `:4845`; R/F `SecretPredicatesDocumentation.lua:115`. OUS AutoRemount safety checks at 577, summon at 626, player-cast filter at 1312. |
| S8 | Stat permission and restrictions | R/F `Blizzard_APIDocumentationGenerated\SecretPredicateAPIDocumentation.lua:388`, `RestrictedActionsDocumentation.lua:96`; R `UnitDocumentation.lua:3088`, F `:3198` (`UnitStat`). OUS StatsBar `RefreshCache` at 111 and restriction-event handling at 527. |
| S9 | Status bars / extra artwork | R `Blizzard_ActionBar\Mainline\StatusTrackingBar.xml:34`, F `Blizzard_StatusTrackingBar\Mainline\StatusTrackingBar.xml:34`; respective `Mainline\StatusTrackingManagerOverrides.lua` and shared manager Lua. R `Blizzard_ActionBar\Shared\ExtraActionBar.lua`; F `Blizzard_ActionBar\Camelot\ExtraActionBarOverrides.lua:1`. OUS XP engine `ApplyBlizzardKiller` at 269; Utilities artwork helper at 56. |
| S10 | Delves feature boundary | R/F `Blizzard_APIDocumentationGenerated\DelvesUIDocumentation.lua`; F `Blizzard_DelvesCompanionConfiguration\Blizzard_DelvesCompanionConfiguration.toc:4` and `Blizzard_DelvesDifficultyPicker\Blizzard_DelvesDifficultyPicker.toc:6`. OUS TOC entries at 49/81, engine guards at 681/766, hub filtering at page line 1332. |
| S11 | Profession and legacy journal callers | R `Blizzard_ProfessionsBook\Blizzard_ProfessionsBook.lua:58,387`, F `Blizzard_ProfessionsBook\Camelot\Blizzard_ProfessionsBook.lua:20,55`; R `Blizzard_UIPanels_Game\Mainline\DressUpFrames.lua:175`, F `:178`; R/F `Blizzard_PetBattleUI\Shared\Blizzard_PetBattleUI.lua:1272`; R `Blizzard_Collections\Mainline\Blizzard_ToyBox.lua:322`, F `:331`. Scenario tuple callers occur in both mirrors' `Blizzard_FrameXML\Mainline\AlertFrames.lua`. OUS Fishing profession read at 1419. |
| S12 | Frame secrecy / shared UI | R/F `Blizzard_APIDocumentationGenerated\SimpleFrameAPIDocumentation.lua:435`; R `SetFrameStrata` block at 1292, F at 1293. R/F `Blizzard_SharedXML\Shared\Scroll\ScrollTemplates.xml:11`, `MinimalScrollBar.xml:15`, `ScrollBoxLinearView.lua`, `ScrollBoxViewUtil.lua`; R/F `Blizzard_SharedXML\Backdrop.xml:5`. Forever MinimalScrollBar adds `smartNavigationIgnored`; inspected core scrolling Lua agrees. OUS strata-copy sites: Fishing Tracker 858, Utilities 633. |

The preceding audit was read-only: its final non-Git OUS content fingerprint matched its starting fingerprint, all six existing modified files remained, and it created no files or commits. This report is a later documentation artifact; it does not retroactively alter that validation record or claim that pending native tests were performed.
