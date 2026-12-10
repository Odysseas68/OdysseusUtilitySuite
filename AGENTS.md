# AGENTS.md

## Project Overview

Odysseus Utility Suite (OUS) is a modular addon supporting World of Warcraft Retail and World of Warcraft Forever through one shared codebase, developed in the Retail Midnight 12.0+ context.

It combines quality-of-life utility tools into a single addon suite. OUS2 is the sole production configuration framework: `/ous` opens OUS2 and `/ous2` remains an alias.

**Declared WoW Interfaces:** `120107, 16001` (production TOC is authoritative)
**SavedVariables:** `OdysseusDB` and `OdysseusFishingDB` account-wide; `OdysseusCharDB` per-character
**Namespace pattern:** `local addonName, OUS = ...`
**Shared namespace:** all exported functions, module state, defaults, and shared helpers live on the `OUS` table.

This project is in refinement and feature-expansion phase, not rewrite phase.

---

## Development Workspace

- The authoritative OUS development repository is `D:\WowDEV\Projects\OdysseusUtilitySuite`. Make production changes there and run project tools from that checkout. Prefer repository-relative paths for project files.
- The OUS copies under the `_retail_\Interface\AddOns` and `_forever_\Interface\AddOns` directories in the World of Warcraft installation are runtime deployment destinations. Do not edit them directly for development. Runtime deployment requires explicit operator approval and must follow the [WTF and SavedVariables exclusion](#wtf-and-savedvariables-exclusion).
- Treat `D:\WowDEV\Reference` and `D:\Wow.export.data` as read-only unless the operator explicitly authorizes changes.

---

### WTF and SavedVariables exclusion

Both clients' `WTF` directories and all SavedVariables files are outside the authorized scope of OUS development, maintenance, packaging, deployment, migration, rollback, recovery, and related verification. Only separate, explicit operator authorization can permit access to these paths. Approval of an addon operation does not authorize access to client data.

- Do not access, inspect, enumerate, read, search, hash, fingerprint, compare, copy, back up, modify, or delete excluded paths or files. This applies to metadata, inventories, and read-only checks.
- Do not inspect excluded paths indirectly through a recursive scan, search, or inventory of a broader directory. Keep filesystem checks rooted in the specifically authorized paths.
- Verify deployment isolation by reviewing the Deployment Manager implementation and its write boundaries, confirming the exact resolved OUS addon destinations and authorized transaction and recovery paths, and comparing only the installed addon inventory with the approved manifest. Backup and original checks apply only to the manager-owned OUS snapshots. Do not use before-and-after checks of excluded data to prove isolation.

---

## Prime Directive

Prefer small, safe, reviewable changes.

Do not restructure working systems, rename stable functions, change SavedVariables formats, or reorder TOC entries unless explicitly instructed.

When uncertain, stop and report the uncertainty instead of inventing APIs, behavior, or architecture.

---

## Engineering Philosophy

When multiple valid solutions exist:

- Prefer Blizzard-supported APIs and established WoW addon ecosystem standards.
- Prefer reusable patterns over one-off implementations.
- Prefer long-term maintainability over short-term convenience.
- Prefer the smallest safe change that preserves existing behavior.
- Validate assumptions before writing compatibility code.

---
## Hard Constraints

Never violate these rules:

- Use native Blizzard APIs and behavior verified for the intended Retail and Forever builds; restrict client-specific features through verified conditional loading.
- Preserve the production TOC's supported Interface metadata; verify relevant API contracts, secret-value restrictions and behavior against each affected client baseline.
- Do not use deprecated APIs.
- Do not infer WoW API signatures from Classic examples, old addon code, or model memory.
- Avoid taint and protected-call issues.
- Never hook, replace, or mutate protected Blizzard frames/functions directly.
- No `loadstring`.
- No `goto` or `::label::` syntax; WoW uses Lua 5.1.
- No broad `pcall` wrappers around core logic. Existing safe logging/display helper exceptions may remain.
- Work one file at a time unless the user explicitly asks for a multi-file change.
- Do not rename stable functions, tables, modules, SavedVariables keys, or slash commands without explicit approval.
- Do not change SavedVariables structures unless explicitly approved.
- Do not add dependencies unless explicitly requested.
- Keep enUS text unless localization work is explicitly requested.
- Keep comments minimal. Comment why, not what.
- Preserve important existing comments that explain non-obvious behavior.
- Never use emoji characters in WoW UI text; WoW fonts render them as blank boxes.
- For secure buttons, never set `OnMouseDown` or `OnMouseUp` on `SecureActionButtonTemplate` frames.
- Use `OUS.LogDebug("ModuleName", "message")` for debug output; do not use `print()` for normal debug logging.

---

## Code Commenting Rules

- Add a short one-line comment before every major helper function, public API, or non-obvious integration block.
- Comments should explain why the block exists or what boundary it protects.
- Do not add obvious comments that restate the code.
- Keep comments concise; one line is preferred.
- Preserve existing comments unless they are stale or misleading.
- Update stale comments when behavior changes.
- Public OUS APIs should have a one-line purpose comment.
- Compatibility code should clearly name the external addon/library boundary.

## Third-Party Addon Compatibility Rules

- Do not modify third-party addon files.
- Prefer standard integration APIs before addon-specific internals.
- For minimap/launcher buttons, prefer LibDataBroker-1.1 + LibDBIcon-1.0 over raw manual minimap button ownership.
- Third-party minimap managers own broker launcher visibility and presentation; do not add HidingBar-specific or similar addon-specific workarounds.
- Avoid fighting another addon's hooks or overridden methods.
- Do not call third-party internal functions unless there is no standard API alternative.
- Keep compatibility logic isolated in one helper/function when possible.
- Guard optional integrations with nil checks and load-order-safe checks.
- Preserve OUS behavior when the third-party addon is not installed.
- Document why compatibility logic exists.
- Never introduce a hard dependency on an optional third-party addon unless explicitly approved.

### Third-Party Compatibility Investigation

Before implementing compatibility code:

1. Reproduce the issue.
2. Check the third-party addon's user-facing options, settings, and documentation.
3. Verify the behavior with at least one additional mature addon implementing the same feature.
4. If multiple addons exhibit the same behavior, treat it as ecosystem behavior rather than an OUS bug.
5. Prefer ecosystem standards (LibDataBroker, LibDBIcon, Ace libraries, etc.) over addon-specific integrations.
6. Only implement addon-specific compatibility when no standards-based solution exists.
7. Document the architectural decision and reasoning.
8. Record durable engineering lessons in AGENTS.md when project guidance changes.

---

## API Verification Order

Before implementing unfamiliar or uncertain Retail or Forever API usage, verify in this order:

1. Project-local skills:
   - `.github/skills/ous-wow-retail-api-check/SKILL.md`
   - `.github/skills/ous-reference-workspace/SKILL.md`
   - the relevant module-specific skill under `.github/skills/`
   - `.github/skills/ous-minimal-addon-patch/SKILL.md`

2. Read-only local Blizzard source mirrors in the external engineering reference workspace:
   - Retail: `D:\WowDEV\Reference\Blizzard\wow-ui-source\`
   - Forever: `D:\WowDEV\Reference\Blizzard\wow-ui-source-forever\`

3. Blizzard generated API docs under `Interface\AddOns\Blizzard_APIDocumentationGenerated\` in each affected client mirror.

4. Local modern addon comparison:
   - `d:\Program Files\Blizzard\World of Warcraft\_retail_\Interface\AddOns\EnhanceQoL\`

5. External reference only when needed:
   - JBurlison/WoWAddonAPIAgents patterns

Use the matching local mirror and Blizzard-generated API documentation for function signatures, event payloads, and secret predicate status. Verify the source build/version before relying on it; when a change can affect both clients, verify the relevant contracts against both mirrors. Do not clone, download or modify these source trees. The engineering workspace lives outside the World of Warcraft installation. Do not create addon-local `Reference` directories or NTFS junctions from the WoW installation into `D:\WoWDev`; Battle.net may recursively traverse junction targets during Update and Scan & Repair.

---

## Blizzard UI/FrameXML Investigation

When an OUS implementation, investigation, compatibility decision, or technical conclusion materially depends on Blizzard UI/FrameXML implementation behavior, follow the conditional Lua/XML source walk in `.github/skills/ous-wow-retail-api-check/SKILL.md`. That skill also defines baseline-preserving audits specifically requested against additional Blizzard Lua/XML source. Ordinary addon coding, configuration, documentation maintenance, and unrelated API usage do not require XML investigation.

---

## TOC Load Order

The TOC order is strict. Do not reorder unless explicitly instructed.

1. `Libs\LibStub\LibStub.lua`
2. `Libs\CallbackHandler-1.0\CallbackHandler-1.0.xml`
3. `Libs\LibDataBroker-1.1\LibDataBroker-1.1.lua`
4. `Libs\LibDBIcon-1.0\lib.xml`
5. `Libs\LibSharedMedia-3.0\LibSharedMedia-3.0.lua`
6. `Core.lua` — creates OUS namespace, DB init, debug engine, slash commands
7. `Data/FlightData.lua` — flight timing database
8. `Data/ReputationDB.lua` — reputation faction metadata
9. `Data/FlightRoutingDB.lua` — flight routing database
10. `AutoRemountSpells.lua` — AutoRemount spell ID database
11. `StatsBarSpecPriority.lua` — StatsBar spec priority database
12. `OpenablesDB.lua` — Openables item database
13. `Flightmaster.lua` — flight timer/routing engine
14. `Fasterloot.lua` — auto-loot module
15. `Fishingtracker.lua` — fishing session tracker
16. `xpbar_core.lua` — XP/rep frames and transient session state
17. `xpbar_sessionstats.lua` — Session Stats tracking/display APIs
18. `xpbar_engine.lua` — XP/rep tracking logic
19. `xpbar_delves.lua` — Delves companion tracking; Retail-only (`[AllowLoadGameType standard]`)
20. `xpbar_favorites.lua` — favorite rep pinning
21. `FlightRouting.lua` — taxi map route rendering

    `Forever\FlightMapForever.lua` follows FlightRouting as a Forever-only engine with `[AllowLoadGameType camelot]`.

22. `AutoRemount.lua` — auto remount engine
23. `StatsBar.lua` — stats bar engine
24. `Openables.lua` — openables button engine
25. `Utilities.lua` — utility commands
26. `JunkBroker.lua` — read-only LibDataBroker junk/session display
27. `Toolbox.lua` — floating icon toolbar engine
28. `Help.lua` — standalone tabbed help frame
29. `Config2\OUS2Theme.lua` — OUS2 theme registry
30. `Config2\OUS2Config.lua` — OUS2 main config frame
31. `Config2\OUS2ScaleControl.lua` — reusable OUS2 scale control
32. `Config2\OUS2Page_General.lua`
33. `Config2\OUS2Page_Utilities.lua`
34. `Config2\OUS2Page_Openables.lua`
35. `Config2\OUS2Page_StatsBar.lua`
36. `Config2\OUS2Page_AutoRemount.lua`
37. `Config2\OUS2Page_FishingTracker.lua`
38. `Config2\OUS2Page_FlightMaster.lua`
39. `Config2\OUS2Page_FlightRouting.lua`
40. `Config2\OUS2Page_FasterLoot.lua`
41. `Config2\OUS2Page_Toolbox.lua`
42. `Config2\OUS2Page_XPBar.lua`
43. `Config2\OUS2Page_Delves.lua` — Retail-only (`[AllowLoadGameType standard]`)
44. `Config2\OUS2Page_Help.lua`
45. `Config2\OUS2Page_Changelog.lua`

OUS2 theme and shell files load after the module engines and standalone Help UI. OUS2 controls and pages load after `Config2\OUS2Config.lua`.

---

## Core Architecture Rules

### Retail / Forever Conditional Loading

- Treat exact client builds as research evidence. Qualify production activation by supported client identity, version and Interface, plus relevant API capabilities and runtime safety checks. Require an exact build only for a demonstrated technical necessity, and document its justification, scope and removal conditions. Eligibility alone cannot establish compatibility with future maintenance builds. Preserve client isolation and fail safely when runtime checks fail.

- Prefer one shared implementation for Retail and Forever. Use verified native game-type conditional TOC loading for modules unsupported on a client; do not infer client type solely from `WOW_PROJECT_ID`.
- Guard optional module exports in shared callers and omit navigation when the corresponding engine is unavailable. Preserve TOC ordering and existing SavedVariables.
- Delves is the current example: `xpbar_delves.lua` and `Config2\OUS2Page_Delves.lua` use `[AllowLoadGameType standard]`; shared XP Bar callers guard Delves exports and the XP Bar hub omits Delves navigation on Forever.
- Place Forever-exclusive production engines, support files and future databases under `Forever/`. Keep OUS2 configuration pages under `Config2/` and disposable probes and evidence under `Documentation/Research/`.
- The Forever Flight Map engine loads after shared FlightRouting with `[AllowLoadGameType camelot]`. Guard its exports from shared code and keep the shared FlightMaster and FlightRouting engines independent.
- Keep detailed compatibility findings, recorded build baselines and native checklists in [the Retail / Forever compatibility audit](Documentation/OUS_RETAIL_FOREVER_COMPATIBILITY_AUDIT.md).

### Namespace

Use:

```lua
local addonName, OUS = ...
```

All shared state and exported functions belong on `OUS`. Avoid bare globals unless a global frame name is intentionally required by WoW or existing architecture.

### Module Toggle Pattern

Each module checks `OdysseusDB.modules.<moduleName>` before initializing.

New modules must register a toggle default in `Core.lua` inside the `ADDON_LOADED` defaults block.

### SavedVariables

Use `OdysseusDB` for account-wide settings.

`OdysseusFishingDB.history` is the separate account-wide Fishing Tracker history store. Preserve history when resetting settings unless an explicit history wipe is authorized.

Use `OdysseusCharDB` for per-character settings, initialized under a module-specific key, for example:

```lua
OdysseusCharDB.autoRemountChar
OdysseusCharDB.statsBar
```

Do not change existing SavedVariables structures without explicit approval.

Session Stats settings live under `OdysseusDB.xpBar.sessionStats`. `xpbar_core.lua` creates transient `OUS.XPBarSession` state; `xpbar_sessionstats.lua` owns the `OUS.SessionStats` tracking/display APIs and junk-change callbacks. `JunkBroker.lua` publishes a read-only bag/session view through LibDataBroker; it does not own selling transactions or a separate persistent database.

Preserve Core's migration of legacy `showMinimapButton` / `minimapAngle` into `OdysseusDB.minimap.hide` / `minimapPos`. Do not restore obsolete keys or bypass the broker launcher ownership rules.

### Event-Driven Design

Use:

```lua
CreateFrame("Frame")
:RegisterEvent()
:SetScript("OnEvent", ...)
```

Avoid polling loops. Avoid `OnUpdate` for state checks unless there is no safe event/timer alternative.

### UI Ownership and Animation Lifecycles

- Decorative frames must remain mouse-transparent; textures and visual overlays must not expand or intercept the owning control's input region.
- Use the existing parent, frame level, strata and clipping boundaries. Solve local layering problems locally rather than raising global strata or overlapping nearby controls.
- Prefer reusable native AnimationGroups/FlipBook playback for prepared sprite sheets over Lua frame stepping. Verify texture dimensions, grid, frame count and timing; do not add production dependencies on research probes.
- Define play, stop and idle/reset behavior for hide, disable and cancellation paths. Reuse animation objects and prevent hidden/background playback or duplicate callbacks.
- Keep visual lifecycle changes separate from transactions and secure actions. OUS-owned decoration does not establish that protected Blizzard operations or combat updates are safe.

### Defaults Pattern

Each module with settings exposes defaults as `OUS.<moduleDefaults>`.

`OUS.ResetAllSettings()` in `Core.lua` iterates module defaults. New modules with settings must follow this pattern.

### Debug Logging

Use:

```lua
OUS.LogDebug("ModuleName", "message")
```

Do not use `print()` for routine debug output.

### Config Wiring

OUS2 pages parent to `OUS.Config2.pageContainer` and register through `OUS.Config2.RegisterPage`.

The OUS2 shell, shared controls, and page files load after module state exists. Do not reintroduce the retired `Config.lua`, `xpbar_config.lua`, `OUS.ConfigFrame`, `OUS.BuildXPConfigUI`, or `OUS.XPBarTab` paths.

---

## Slash Commands

Do not duplicate or replace existing slash commands without explicit approval.

Known commands:

- `/ous`
- `/ous2`
- `/ous help`
- `/ous debug`
- `/ous fish`
- `/ousdebug`
- `/xpstats`
- `/toasttest`
- `/delvedebug`
- `/ar`
- `/autoremount`
- `/sb`
- `/statsbar`
- `/op`
- `/openables`
- `/tb`
- `/toolbox`
- `/ous_rare`

Preserve current command ownership: `Core.lua` owns `/ous`, `/ous fish`, `/ous debug`, `/ous help`, and the established module commands; `Config2\OUS2Config.lua` owns the `/ous2` alias. Shared launchers route through `OUS.ToggleConfig()` to OUS2.

---

## OUS2 Configuration Framework

OUS2 is the sole production configuration UI and long-term UI framework.

Current OUS2 files live in:

```text
Config2\OUS2Theme.lua
Config2\OUS2Config.lua
Config2\OUS2ScaleControl.lua
Config2\OUS2Page_*.lua
```

Keep existing addon root files in place unless a move is explicitly approved. Shared generated databases live under Data/.

### OUS2 Namespaces

- `OUS.Theme` / `local T = OUS.Theme`
- `OUS.Config2` / `local C = OUS.Config2`

### Texture Rules

Texture root:

```text
Interface\AddOns\OdysseusUtilitySuite\media\Textures\
```

All TGA files sit flat in this directory. There is no `Assets/` subdirectory.

Always use:

```lua
T.Tex("AssetKey")
```

Do not hardcode texture paths in page files.

### OUS2 Styling Rules

- Use `T.Colors.*`; do not hardcode RGB values in page files.
- Use `T.Fonts.*`; do not hardcode font objects unless required.
- Use `T.Frame.*`, `T.Scroll.*`, `T.Scale.*`, `T.Icons.*`, and `T.Card.*`; do not duplicate constants.
- `T.Card.*` contains reusable dashboard card sizing, spacing, and layout constants.
- OUS2 visual identity is Midnight Arcane: dark metallic charcoal, deep midnight blue, pale readable text, soft lavender crystal accents.
- Do not stretch logos. Center large branding assets.
- Module card backgrounds are theme assets.
  Use:
  - T.Tex("CardNormal")
  - T.Tex("CardHover")
  - T.Tex("CardSelected")

Do not hardcode card texture filenames or paths in page files.

Icons, titles, descriptions, and chevrons remain Lua UI elements layered above the card texture.

### OUS2 Public API

```lua
OUS.Config2.RegisterPage(pageName, pageFrame, refreshFn, sidebarFrame, refreshCurrentFn)
OUS.Config2.OpenPage(pageName)
OUS.Config2.Toggle()
OUS.Config2.SetHelpText(text)
OUS.Config2.ClearHelpText()
OUS.Config2.RefreshScrollbar()
C.pageContainer
C.sidebarContainer
```
sidebarFrame is optional and is used for page-specific content inside C.sidebarContainer. The optional refreshCurrentFn handles retained-page refresh without navigation side effects; it defaults to refreshFn. Existing four-argument registrations remain supported.

### OUS2 Page Keys

Use exactly these internal page keys:

```text
General
XPBar
Delves
FlightMaster
FlightRouting
FlightMapForever
Utilities
Openables
StatsBar
AutoRemount
FasterLoot
FishingTracker
Toolbox
Help
Changelog
```

### OUS2 Page Pattern

Each page file should:

1. Use `local addonName, OUS = ...`.
2. Alias `local T = OUS.Theme` and `local C = OUS.Config2`.
3. Create a page frame parented to `C.pageContainer`.
4. Call `SetAllPoints()` and `Hide()`.
5. Build UI using `T.Tex`, `T.Colors`, `T.Fonts`, and frame constants.
6. Wire setting hover text with `C.SetHelpText(text)` and `C.ClearHelpText()`.
7. Implement `Refresh()` to read from `OdysseusDB` / `OdysseusCharDB`.
8. Register with `OUS.Config2.RegisterPage("PageKey", pageFrame, Refresh, sidebarFrame)`.
   `sidebarFrame` is optional and should be used only for page-specific right-sidebar content.
9. If the page uses page-specific sidebar content, parent it to
   `C.sidebarContainer` and register it through the current OUS2
    page/sidebar pattern.
10. Add the file to the TOC after `Config2\OUS2Config.lua`.

### OUS2 Current Focus

Current focus is Phase 5.6 — OUS2 parity final stage.

Completed:
- OUS2Page_General.lua created and registered
- General dashboard layout implemented
- Shared card asset system implemented
- T.Card theme constants added
- Sidebar architecture implemented
- Resize framework stabilized
- Reusable OUS2ScaleControl widget
- Openables scale-control integration
- Completed OUS2 pages:
  - General
  - Utilities
  - Openables
  - Stats Bar
  - Auto Remount
  - Fishing Tracker
  - Flightmaster
  - Flight Routing
  - Faster Loot
  - Toolbox
  - XP Bar
  - Delves
  - Help
  - Changelog
- XP Bar hub with internal Global, Experience, Reputation, Favorites, Session Stats, and Help views
- Delves implemented as a separate OUS2 page linked from the XP Bar hub
- Phase 4 module-page migration and legacy configuration retirement completed
- XP Bar migration completed
- Delves page completed
- Delves temporary Lock/Unlock Frame positioning control completed
- Flightmaster advanced controls completed

Phase 5 follow-up work:
- General page polish
- Enabled/disabled card states
- Module count summary
- Global Options visual/runtime acceptance (minimap and session debug wiring are implemented)
- Global reset-scope review and runtime acceptance
- XP Bar, Reputation, and Delves final review items tracked in `Documentation\OUS2_XPBAR_PARITY.md`
- Toolbox expansion
- Faster Loot rules
- Helper extraction

Next major milestone:
- Complete the remaining Phase 5.6 parity and polish follow-up work

### OUS2 Manual NineSlice

Manual placement only.

Never use:

```lua
NineSliceUtil.ApplyLayout
```

It is atlas-only and does not work with custom TGA files.

### OUS2 Scrollbar

- Regular settings pages use the OUS-owned native vertical Slider in `OUS2Config.lua`, parented to `contentPanel`. Preserve native dragging, bidirectional ScrollFrame synchronization, actual range handling and footer clearance; use `T.Scroll` for geometry and wheel timing.
- Changelog and the XP Bar Help subsection retain native `WowScrollBox` / `MinimalScrollBar` instances. Reuse `T.StyleMinimalScrollBar` for instance-local tinting; do not change global Blizzard templates or state handlers.
- Suppress the redundant outer Slider in those inner-scroller views, including its hit region. XP Bar Help ownership follows the active subsection, not the whole XP Bar page. Notify `C.RefreshScrollbar()` when changing that ownership; preserve reconciliation on page changes, resize, hide and reopen.
- Bound inner viewport bottoms to the visible shell rather than an oversized scroll child. Keep ScrollBox and scrollbar anchors coherent, tracks dynamically sized, final content reachable and footer controls clear.
- Keep artwork mouse-transparent and distinct from Slider input geometry. Preserve existing wheel cancellation, zero-range behavior and combat guards; bounded wheel interpolation is not permission to add polling or competing animation loops.

### OUS2 Debug Artifacts

Temporary debug grid, underlay, and cyan `BackdropTemplate` debug borders must be removed or disabled before committing production UI pages.

---

### OUS2 Resizable Frame Rules

For manually resizable OUS2 frames:

* Do not rely on a persistent CENTER anchor during `StartSizing()`.
* Before calling `StartSizing()`, normalize the frame to a stable screen anchor.
* Capture the current frame position with `GetLeft()` and `GetTop()`.
* Re-anchor the frame to `UIParent` using `TOPLEFT` before resizing.
* Call `StopMovingOrSizing()` before starting a new resize operation.
* Guard resize handlers when the frame is locked or hidden.
* Give resize handles an explicit frame level above content, sidebar, and page frames.
* Resize handles must not overlap interactive buttons or controls.
* After adding sidebars, overlays, page containers, or footer controls, test resize from right, bottom, and bottom-right handles.

---

## Modern ScrollBox Rules

For static scrollable content in Retail 12.0.5+:

- Use `WowScrollBox` with `MinimalScrollBar`.
- Do not use nonexistent `WowScrollBar`.
- Do not use data-provider list APIs for static content.
- Use `CreateScrollBoxLinearView()`.
- Use `ScrollUtil.InitScrollBoxWithScrollBar`.
- Set `child.scrollable = true`.
- In tabbed UIs, store and hide/show `{ box, bar, child }` together because ScrollBox may reparent the child.

Known templates:

- `MinimalScrollBar`
- `WowTrimScrollBar`
- `WowTrimHorizontalScrollBar`

Nonexistent in current Retail:

- `WowScrollBar`

---

## Module Notes

### XPBar / Reputation / Delves

Files:

- `xpbar_core.lua`
- `xpbar_engine.lua`
- `xpbar_delves.lua`
- `xpbar_favorites.lua`

Rules:

- Preserve the current modular structure.
- Prefer existing update flow over introducing a new system.
- Keep fixes local and minimal.
- Pay attention to login, reload, zoning, max-level mode, favorite faction persistence, watched faction clearing, and delve completion transitions.
- At max level, the bar should remain useful for reputation even when XP no longer matters.
- Delve completion may change map, instance, or scenario state after final boss; avoid fragile visibility logic.

### Flightmaster / FlightRouting

Files:

- `Flightmaster.lua`
- `FlightRouting.lua`
- `Data/FlightData.lua`
- `Data/FlightRoutingDB.lua`

Rules:

- Preserve route timing and learned-route behavior.
- Treat generated route/data files as data, not normal logic.
- Do not broadly change flight timing data formats unless explicitly required.
- Preserve the separate tooltip approach because third-party addons may taint or alter Blizzard tooltips.
- If changing route matching, consider both bundled routes and newly learned routes.
- If a fix only affects display, avoid changing learning/storage logic.

### Utilities

Covers rare announcer, auto repair, and junk seller.

Rules:

- `OdysseusDB.utilities` stores core utility settings.
- `OdysseusDB.utilities.junkSell` stores junk seller settings.
- Rare announcer should use safe waypoint handling and restore previous pins.
- Auto repair runs from `MERCHANT_SHOW`.
- Junk seller uses a pending queue collected once per merchant session.
- `MerchantFrame:IsShown()` may be false at `MERCHANT_SHOW`; use a short delay where existing code expects it.
- Junk selling should use stable bag/slot queue logic and respect blacklist behavior.

### Openables

Files:

- `Openables.lua`
- `OpenablesDB.lua`

Rules:

- Static DB format: `OUS.OpenablesDB[itemID] = minQuantity`.
- Runtime settings live in `OdysseusDB.openables`.
- Use a plain draggable container with a `SecureActionButtonTemplate` child.
- Secure click should use `type=macro` and `/use item:ID`.
- Never use `C_Container.UseContainerItem` directly for the openables secure button path.
- Never set `OnMouseDown` or `OnMouseUp` on the secure button.
- Use `PostClick` only for post-action logic.
- Do not assume every item API is immediately available; use item loading guards where needed.

### AutoRemount

Rules:

- Spell DB lives in `AutoRemountSpells.lua`.
- Preserve gather/exclude list behavior.
- Preserve precedence: explicit exclusion, built-in positive DB, mount filter, accessible-true harmful filter, eligible custom spell, then unknown Spy candidate. Keep explicit exclusions minimal and add them only for demonstrated runtime need.
- Preserve interaction ownership and stale-callback checks. Spy's five-second deadline waits for initial LOOT_READY/LOOT_OPENED evidence; only LOOT_CLOSED confirms, and Spy must never arm remounting.
- Keep Spy discoveries separate from user-approved custom triggers. Audit snapshots are transient, read-only research and must not become production authority or exhaustive spell/aura classification.
- Avoid chat spam from spy/debug mode.
- Be careful around combat, form, mounting, and profession/crafting exclusions.
- Do not introduce protected mount calls in unsafe contexts.

### StatsBar

Rules:

- Character stat reads may be restricted by Retail secret-value rules.
- Cache stats on safe events.
- Do not compare or format restricted secret values directly in combat/restricted contexts.
- `tonumber()` does not neutralize secret number values.
- Use project-established stat cache/display helper patterns.
- Treat combat policy and Blizzard stat secrecy as independent read boundaries; combat end or one restriction's deactivation does not establish that secret values are readable.

### Fasterloot / Fishingtracker

Rules:

- Fasterloot must reveal loot when roll/locked/full states require player action.
- Fishingtracker can pause fasterloot behavior where existing code requires it.
- Currency and item link handling may be delayed or nil; guard item/currency loading.

### Toolbox

Rules:

- Toolbox frame and button pool are reusable.
- Preserve lock/unlock behavior where drag handle controls movement.
- Do not break smart popup positioning.
- Toolbox deep-links into configuration pages through `OUS.Config2.OpenPage`.

### Help

Rules:

- `Help.lua` is standalone.
- Preserve global `OdysseusHelpFrame` for `/ous help`.
- Modern Help content uses `WowScrollBox` + `MinimalScrollBar` patterns.

### Future BuffBars Research

BuffBars remains a research candidate, not an implemented OUS module. Follow [the design and research gate](Documentation/BUFFBARS_DESIGN.md): retain the frozen Retail 12.0.x prototype as historical evidence, verify current LIVE aura/secrecy contracts separately from PTR observations, and validate a separate prototype before authorizing production integration. Do not copy the old aura engine or treat past runtime results as proof for later clients.

---

## Adding a New Module

Use this checklist:

1. Create shared module engines in the addon root. Place Forever-exclusive engines under `Forever/`.
2. Use `local addonName, OUS = ...`.
3. Add the module toggle default in `Core.lua` inside the `ADDON_LOADED` defaults block.
4. If the module has account-wide settings, initialize under `OdysseusDB.<moduleKey>`.
5. If the module has per-character settings, initialize under `OdysseusCharDB.<moduleKey>`.
6. Expose defaults as `OUS.<moduleDefaults>` if it has settings.
7. Ensure reset flow can include the module defaults.
8. Add the file to `OdysseusUtilitySuite.toc` before the OUS2 configuration layer.
9. Create `Config2\OUS2Page_<Module>.lua` if the module needs configuration UI.
10. Add a Toolbox button entry if the module has a toggleable frame or useful config shortcut.
11. Add slash command docs to `Help.lua` when applicable.
12. Add the OUS2 page file to the TOC after `Config2\OUS2Config.lua`.

---

## Documentation Rules

Documentation is part of the project, not an afterthought.

Maintain and update when behavior changes:

- README.md
- Documentation/README_v2.md
- Documentation/ARCHITECTURE.md
- Documentation/TODO_v2.md
- CHANGELOG.md (if present)

AGENTS.md is the primary repository guidance. Keep durable architecture, coding standards and reusable engineering rules here; keep investigation histories and detailed implementation evidence in the relevant Documentation files. Do not turn guidance into a temporary debugging log or duplicate architecture manual.

AGENTS.md should only be modified when development rules,
architecture conventions, workflows, or project standards change.

When documentation and code disagree, inspect the code and report the mismatch.

For documentation-only tasks:

- Do not modify code.
- Do not invent completed features.
- Mark uncertain or inferred items clearly.
- Keep current phase/status accurate.

When a new file is created, determine whether documentation updates
are actually required before modifying documentation.
Avoid documentation-only churn for cosmetic or internal changes.

---

## Versioning Policy

OUS adopts [Semantic Versioning 2.0.0](https://semver.org/) beginning with v1.1.0. Recommend the increment that matches the actual release scope.

- **MAJOR** for backward-incompatible changes to the supported public API or documented OUS compatibility contract. Reset MINOR and PATCH to zero.
- **MINOR** for backward-compatible new functionality or deprecation of public API functionality. Reset PATCH to zero.
- **PATCH** for backward-compatible bug fixes.

The OUS compatibility contract extends the SemVer public API concept to cover documented public integration interfaces, documented slash commands, supported SavedVariables compatibility, documented configuration contracts, and explicitly supported client compatibility. Private Lua implementation details carry no compatibility guarantee unless the project documents them as public.

Assign or increment a release version only with explicit operator approval. Use pre-release identifiers only with explicit approval. Treat WoW TOC Interface numbers independently from the addon release version and retain separate `X-Build-Date` metadata. Preserve historical version references.

Published release contents are immutable. Publish corrections under a new, explicitly approved release version.

## Release Metadata Synchronization

For future CHANGELOG.md release entries, use `### 🪄 Added`, `### 🛠️ Changed`, `### 🐛 Fixed`, and `### 🗒️ Notes` for the categories present. Keep the in-game changelog plain-text compatible; emoji are not required there because WoW font support is unreliable.

During release preparation:

- Synchronize the addon TOC Version and X-Build-Date, OUS2 displayed Version and Build Date, CHANGELOG.md, and the in-game changelog together. OUS2 currently reads its displayed metadata from the TOC.
- CHANGELOG.md and the in-game changelog must describe the same release in substance while preserving their respective formats and historical entries.
- Remove stale previous-version/current-build text from release-facing surfaces without replacing historical references. Lua source-header dates are separate from release metadata.
- Read back the release-facing surfaces and run `git diff --check`. During Git publication, review the staged diff and run `git diff --cached --check` before committing. Reuse prior validation for unchanged inputs. Follow the [OUS Release Manager](.github/skills/ous-release-manager/SKILL.md) for phase boundaries and approvals.

## Working Style

When debugging:

1. Identify the likely root cause.
2. Check relevant APIs before proposing code.
3. Prefer the smallest safe fix.
4. Preserve style and formatting.
5. Show exact replacement blocks when possible.
6. Mention important edge cases.
7. Avoid unrelated cleanup.

When editing:

- Prefer one focused patch.
- Avoid broad refactors.
- Avoid opportunistic rewrites.
- Do not change unrelated modules.
- Report any risks, assumptions, or unverified API behavior.

When producing code for the user to paste manually:

- Provide exact replacement blocks.
- Keep indentation intact.
- Give clear insertion/replacement location.
- Avoid tiny ambiguous snippets when a full replacement block is safer.

## Focused Validation and Compatibility

- Treat the current working tree as the implementation authority, including uncommitted changes; preserve unrelated work and established migration/compatibility behavior.
- Keep validation proportional to the changed boundary. For Lua edits, distinguish Lua 5.1 syntax checks, targeted LuaCheck results and warning baselines, deterministic checks, and native WoW acceptance.
- Label source facts, inferences, historical offline results and user-reported runtime observations separately. Mocks do not establish native geometry, protected-call behavior, secret-value semantics or taint safety.
- Bound runtime claims to the actual reported scenarios. Combat exit is not general permission for protected writes; preserve deferred-safe updates and verify native combat/recovery behavior when relevant.
- Source compatibility does not establish full runtime compatibility. Test relevant changes in both Retail and Forever, recording the actual client build, character level/class, settings and observed conditions/results. Keep untested scenarios explicitly pending; error-free startup does not establish broad compatibility.
- Use [the Retail / Forever compatibility audit](Documentation/OUS_RETAIL_FOREVER_COMPATIBILITY_AUDIT.md) for detailed findings and native validation status rather than duplicating its module matrix or checklists here.

## Development Python Tools

Use descriptive snake_case filenames for Python tools. Give each tool a module docstring that states its purpose, data scope, inputs, outputs, affected production files, safety mechanisms, dependencies, and basic usage.

Interactive Windows maintenance tools use a thin BAT entry point and a Windows PowerShell console. Python owns business logic and data safety. Keep each responsibility in its own layer. Use Magenta for titles and menu numbers, Cyan for headings and prompts, Green for success, Yellow for warnings and confirmations, Red for errors, White for normal text, and DarkGray for secondary text. Include text labels for status messages.

Maintenance BAT launchers prefer pwsh.exe on PATH and fall back to Windows PowerShell 5.1 only when PowerShell 7 is unavailable. Resolve script paths relative to the launcher, quote the paths, and preserve the selected host's exit code. Respect existing execution policies. Never bypass them, require elevation, or retry through another host after a script execution failure.

## Canonical Maintenance Procedures

### Workspace and production databases

Run maintenance from the authoritative checkout at `D:\WowDEV\Projects\OdysseusUtilitySuite`. OUS has one shared Retail and Forever codebase. The TOC controls client-specific loading. Keep repository changes in the development checkout and use the exact OUS installation directories under the clients' `Interface\AddOns` only as approved deployment targets.

| Production file | Ownership and applicability |
| --- | --- |
| `Data/FlightData.lua` | Bundled flight timing data maintained by the Retail Flight Times Manager from Retail-only OUS2 exports. Shared runtime consumers can fall back to bundled timings on Forever. That fallback does not establish that the timings are accurate for Forever. |
| `Data/FlightRoutingDB.lua` | Bundled directed taxi graph maintained by the Retail Taxi Routes Manager from Retail-only CSVs. It loads through the shared TOC. A verified Retail graph does not establish Forever route accuracy. |
| `Data/ReputationDB.lua` | Shared faction metadata used by XP Bar. The legacy local `Scripts/scraper.py` writes this file directly. It has no accepted candidate-first manager or routine promotion procedure. Review source suitability for both clients and obtain explicit approval before regenerating or replacing it. |

Keep production payloads in the TOC-selected tree. Keep exports, candidates, and backups in separate local work areas under `tmp/ous-data/`, isolated installations under `tmp/ous-deploy-fixtures/`, and deployment journals and preserved originals under `tmp/ous-deploy/`. Keep local release packages, manifests, and staging evidence under `release/`. Use the packager's isolated output option under `tmp/` for fixture packages. Exclude these work areas and local-only documentation from production packages. Keep `Documentation/OUS_Codex_Quick_Prompts.md` untracked.

### Accepted Retail database tools

Use [Tools/README.md](Tools/README.md) for CLI examples and the historical acceptance records. Use Python 3.9 or later and Lua 5.1 syntax validation for the database tools. Both managers are available through `Tools/Retail Flight Data.bat`. The standalone timing launcher remains supported. The timing and routing engines maintain separate data, review reports, and backups.

- **Retail Flight Times Manager.** Use `Tools/Retail Flight Times.bat`, `Tools/retail_flight_times.ps1`, or `Tools/update_retail_flight_times.py`. Supply a Retail-only OUS2 Flight Master export. The console defaults to `tmp/ous-data/retail-flight-times/inputs/update.txt`. CLI generation requires `generate --client retail --input <path>`. Generation leaves the database and export intact and produces `FlightData.candidate.lua` and `review.json`. Review added and updated timings, removals, legacy replacements and transfers, ambiguous names, and warnings before considering promotion.
- **Retail Taxi Routes Manager.** Use the Taxi Routes submenu, `Tools/retail_taxi_routes.ps1`, or `Tools/build_retail_taxi_routes.py`. Supply same-export Retail `TaxiNodes.csv` and `TaxiPath.csv`. Defaults are under `D:\Wow.export.data`. Use `generate --client retail` with `--nodes` and `--paths` for alternate files. Record build, locale, export date, and exporter version when known. The tool records provenance declarations without independently verifying the client. Review `FlightRoutingDB.candidate.lua` and `review.json` for node and directed-edge changes, exclusions, warnings, and semantic versus file-only differences. Keep the CSVs unchanged.

Generation and review do not authorize promotion. After the operator approves the exact candidate and reviewed changes, use the console confirmations `YES` and `PROMOTE`, or run the relevant CLI `promote` with `--candidate`, `--candidate-sha256`, `--baseline-sha256`, and `--confirm-production`. For routing, removals or changes to existing records additionally require approval through `--approve-existing-changes`. Never bypass stale-baseline or candidate checks. For a changed promotion, the tools verify a backup and atomically replace the development database. Verify the resulting hashes and semantic diff, and preserve the input and review report. A verified byte-identical promotion leaves the database and its backups intact. No database promotion authorizes Git publication, packaging, or deployment.

Use only the tools' established automatic retention. After a successful changed promotion, each tool retains the new verified backup and up to two other eligible backups. After a verified changed or byte-identical promotion, candidate retention keeps the newest three verified pairs, the selected pair, and older still-actionable candidates. Unrecognized or unsafe artifacts stay in place. Routing historical pairs can still be reviewed and promoted if they pass the same safety checks, but the old routing names are excluded from automatic retention. Manual deletion of backups, historical evidence, or preserved originals requires separate explicit approval.

### Release preparation and local packaging

Follow the [versioning policy](#versioning-policy), [metadata synchronization](#release-metadata-synchronization), and [release approval phases](.github/skills/ous-release-manager/SKILL.md). Confirm the approved version, build date, and scope before preparation. Update `OdysseusUtilitySuite.toc` version and `X-Build-Date` together, preserve the Interface declarations and client annotations unless separately authorized, and synchronize `CHANGELOG.md`, the OUS2 changelog, and applicable documentation. The OUS2 General page reads version and build date from the TOC. Verify that display through the existing reader without adding duplicate metadata. Task 4A prepared release `1.1.3`. Both production installations were verified and accepted in Tasks 4C and 4D. The verified package is the basis for v1.1.3 publication. See [production acceptance](Tools/README.md#v113-production-deployment-and-native-acceptance).

Use the **Release Packager Manager** through `Tools/Release Packager.bat`, `Tools/release_packager.ps1`, or `Tools/package_release.py` with Python 3.9 or later. Preview the TOC-driven production selection using `--preview`. Review TOC and transitive XML dependencies, client annotations, embedded libraries, approved assets and legal files, and the three `Data/` databases. Confirm the local package destination and selected inventory before creating a ZIP. Use exact `PACKAGE` approval. The CLI uses `--create --confirm PACKAGE` and supports `--expected-inventory` with the reviewed `inventory_sha256` to bind creation to the preview.

The manager builds a versioned ZIP and its matching manifest from the selected source snapshot. It verifies safe paths, CRCs, file membership, sizes, and hashes. Use `--inspect <zip>` with `--manifest <manifest>` as needed and `--compare-source` for an explicit source comparison. Record the ZIP and manifest paths and SHA-256 values, release metadata, and file count. Existing archive or manifest names block replacement. A historical archive can be inspected without a manifest, with manifest verification reported as unavailable. The release skill also documents the legacy staged-tree workflow. `--dry-run` is read-only, while running the packager without an operation replaces its fixed staging outputs and creates no ZIP. The manager's ZIP operation leaves `release/staging/` intact.

Local package creation, Git publication, GitHub release publication and actual installation deployment have separate approval boundaries. Preserve previously published artifacts, staging evidence, and applicable licensing and validation records.

### Deployment, migration, and recovery

Use the **OUS Deployment Manager** through `Tools/Deployment Manager.bat`, `Tools/deployment_manager.ps1`, or `Tools/deploy_addon.py` with Windows and Python 3.9 or later. The manager accepts a verified existing ZIP and matching manifest. It verifies ZIP identity, package membership and hashes, target identity, and each target's exact Interface. Use `preview --target <client> --package <zip> --manifest <manifest>` for read-only planning with `retail`, `forever`, or `both` and `review` for installed inventory and optional package comparison. Review changed, obsolete, and unexpected files, backup requirements, and blockers. A new preview is required if the approved inputs change. Use `--fixture-root` before the CLI subcommand for disposable fixtures under `tmp/ous-deploy-fixtures/`. Isolated testing and approval of a package do not authorize actual deployment.

Prefer standalone Windows PowerShell from the canonical development checkout for explicitly approved production deployment. Keep Codex available for development, package preparation, preview analysis, documentation, and evidence review. Use the same manager and all existing target, plan, approval, and process gates.

- **Development testing.** Edit the canonical checkout and use Git for source history and recovery. For operator testing, manually copy only changed runtime files into the intended client addon directory, then use `/reload` or restart the client as appropriate. Restore or correct individual source files when needed. These edits and test copies do not trigger production backups. Test copies may differ from the last published package. Use the manager's package comparison to establish and report any differences.
- **Production replacement.** Use the verified release package and Deployment Manager for controlled replacements, with the current verification and recovery gates. Preserve the required rollback capability.
- **Actual Retail migration.** Obtain explicit approval for the exact target and plan. A detected development workspace blocks ordinary deployment. Preview with `--migration` and separately approve migration for that reviewed hash. The console uses `MIGRATE` before `DEPLOY`. CLI execution requires `--migration`, `--migration-plan-sha256 <review-hash>`, `--plan-sha256 <review-hash>`, and `--confirm DEPLOY`. Preserve the complete original, including hidden and ignored files, outside AddOns.
- **Actual Forever deployment.** Obtain explicit approval for the exact target and plan. Use `deploy` with the approved package and manifest, `--plan-sha256 <review-hash>`, and `--confirm DEPLOY`. Apply the same ordinary deployment checks to a clean Retail target when authorized. Close WoW before writes. The process guard fails closed on detected or uncertain WoW processes. A process snapshot cannot prevent a concurrent launch.
- **Verification and native acceptance.** Each target has its own transaction, verified backup when an earlier tree exists, and installed membership, size, and hash checks. Both-target deployment may partially succeed. Report outcomes per target and keep a successful first deployment in place unless a separate rollback is approved. After an approved deployment, review the installed addon against the same package and record operator-confirmed native checks for the relevant client and scope. File verification and isolated acceptance do not establish native acceptance.
- **Recovery or rollback.** Review recognized transactions using `backups` and `verify-backup`. Use `rollback-preview` with the target and backup ID, then obtain approval for `rollback` with the reviewed hash and exact `ROLLBACK`. Use `recover-preview` and `recover` with a transaction ID and exact `RECOVER` for interrupted transactions. Keep the journals, verified backups, and originals outside AddOns. Same-volume renames are separate steps. Fresh-install rollback requires the exact recorded live inventory and preserves the removed installation in a new transaction. Stop when the manager cannot verify a safe recovery state. Apply the [WTF and SavedVariables exclusion](#wtf-and-savedvariables-exclusion). Keep deployment writes within the approved OUS addon destinations and manager-owned transaction paths.
- **Old Retail workspace cleanup.** Migration and native acceptance do not authorize deletion. Treat cleanup as a separate task requiring explicit approval for the exact preserved directory after reviewing the verified backup and evidence. The Deployment Manager has no automatic cleanup for preserved workspaces or deployment backups.

Documentation authorization applies to documentation. It does not authorize production database promotion or replacement, actual deployment or migration, recovery writes, cleanup, backup or evidence deletion, Git publication, or GitHub release publication.

### Accepted validation baseline

Historical accepted results are **78/78 maintenance regressions** across Retail Flight Times (21), Retail Taxi Routes (17), Release Packager (17), and OUS Deployment Manager (23). All nine isolated Deployment Manager operator checks passed. The follow-up LICENSE hash was reproduced from the preserved bytes without implementation changes. See [the acceptance record](Tools/README.md#task-3f-and-3f1-acceptance) for the evidence and remaining uncertainty. These checks do not represent native validation of an actual installation or a test run during this documentation update.

### Temporary workspace retention

- **Automated regression fixtures.** Preserve maintained test sources and reusable fixtures required by the regression suites. Disposable fixtures produced by automated tests can be removed under the test runner's normal cleanup. Generated test output does not require permanent retention.
- **Isolated operator acceptance.** Preserve the acceptance environment through testing and operator acceptance. Retire a completed environment only with explicit operator cleanup approval for the named transactions and fixture. Preserve essential acceptance records, unchanged transaction journals, and unique investigative evidence. Verify archived evidence byte-for-byte before removing its source files. Retire related transactions and fixtures as a group and keep historical journals outside active manager discovery. An archive is historical evidence. It offers no actionable rollback after the associated snapshots and fixture have been retired. Explicit approval may intentionally retire that isolated rollback capability. Complete isolated addon snapshots and simulated installations do not require indefinite retention.
- **Production deployment and recovery.** Retain one verified previous runtime installation snapshot per client after normal completed production operations. Use a verified historical release ZIP when an older published version is needed. Rollback restores the previous installed snapshot. Historical reinstallation restores the packaged contents of that release. Count distinct installation snapshots. The backup and preserved original for the same installation count as one generation. Evaluate Retail and Forever independently.
- **Backup triggers.** Production recovery backups are associated with actual live installation replacements. Editing source, artwork, documentation, or databases in the canonical development checkout does not trigger a production backup. The desired behavior for an identical-package redeployment is to avoid creating an unnecessary generation.
- **Retirement and evidence.** Protect failed, interrupted, or unresolved transactions until their recovery requirements are resolved, even when this requires additional copies. Before retiring a verified generation, confirm native runtime acceptance on the affected client, verify recovery dependencies, and obtain explicit operator approval for the exact scope. Preserve lightweight historical evidence, including journals and retirement records. Apply the [WTF and SavedVariables exclusion](#wtf-and-savedvariables-exclusion) throughout.
- **Implementation status.** The policy is operator-managed. The current manager preserves a complete verified backup and the original on replacement. The desired future design retains a single complete runtime-only rollback copy without permanently duplicating it. Routine snapshots exclude development repositories, Git metadata, research, development documentation, and unused source artwork. Unexpected installed content must be reported and existing migration safeguards preserved. Automatic retention, runtime-only filtering, identical-package no-op handling, and component simplification remain future work. The isolated retirement procedure applies only to isolated environments.
- **Maintenance workspace.** Preserve canonical work directories and persistent manager-controlled locks. Confirm the relevant managers are idle before cleanup and stop on discrepancies or unresolved dependencies. Preserve database inputs, candidates, review reports, and backups outside the managers' established retention behavior unless the operator approves a specific cleanup. Preserve verified release ZIPs and manifests. Classify artifacts by ownership and dependencies. A file's location under `tmp/` alone does not establish that it is disposable. Use exact approved paths and avoid blanket or wildcard-based cleanup.

### Accepted housekeeping record

Task 3G.2 retired six verified isolated deployment transactions, eight addon snapshots, and the shared simulated Retail and Forever fixture. The approved retirement deleted 1,089 disposable files, removed 143 directories, and reclaimed 80,121,326 logical bytes (76.41 MiB). Six unchanged journals and one modified `LICENSE` witness were verified byte-for-byte before their original source paths were removed. The [historical evidence](release/evidence/task-3g-isolated-deployment-316ca3502ff741ca92dfcdbdc1afc961/) remains outside manager discovery. Historical isolated rollback was intentionally retired. The deployment lock and active directory structure were preserved, and neither actual WoW installation was modified. These are historical acceptance results from the completed retirement.

Task 3H final verification confirmed removal of the obsolete tmp/Build_routes.py after its 7,389-byte size and approved SHA-256 were verified. The remaining tmp/ inventory was 5,756,004 logical bytes (5.49 MiB), 11 files, and 14 subdirectories. The archived Task 3G.2 evidence, release artifacts, database maintenance evidence, and persistent deployment lock were preserved. No additional cleanup was performed.

## Standalone Lua 5.1 Validation

The standalone interpreter at `C:\Tools\Lua51\lua5.1.exe` and compiler/parser at `C:\Tools\Lua51\luac5.1.exe` are both PUC-Rio Lua 5.1.5, validated to launch successfully inside Codex. Use these explicit absolute paths from the OUS repository root in PowerShell:

```powershell
& 'C:\Tools\Lua51\lua5.1.exe' -v
& 'C:\Tools\Lua51\luac5.1.exe' -v
& 'C:\Tools\Lua51\luac5.1.exe' -p '.\Fishingtracker.lua'
$LASTEXITCODE
```

For normal syntax-only validation, use `& 'C:\Tools\Lua51\luac5.1.exe' -p <file>`, replacing `<file>` with its path. No output and exit code `0` indicate a successful parse.

Standalone parsing/execution is distinct from LuaCheck. Run `luacheck .` for the repository's static linting under Lua 5.1 semantics; it does not replace an actual Lua 5.1 parse/run when standalone execution is appropriate.

## File Header Rule

Every new Lua file must start with this header format:

```lua
-- Addon   : OdysseusUtilitySuite
-- File    : Relative\Path\Filename.lua
-- Version : YYYY.MM.DD
-- Desc    : Short description of the file purpose
-- ================================================
```

Rules:

* New Lua files must include this header.
* Every first-party Lua file loaded through the TOC/XML load graph must use the standard OUS source header; bundled libraries and third-party/vendor code are excluded.
* Existing files that already contain a header should preserve the header format.
* When making meaningful changes to an existing file, update the `Version` date to the current modification date.
* Do not change the `File` path unless the file is actually moved or renamed.
* Keep the `Desc` field concise and accurate.
* Cosmetic formatting changes alone do not require a version date update.

---

## Skill Trigger Patterns

Codex may convert these patterns into skills. Keep each pattern focused.

### Pattern: WoW Retail API Check

Use before implementing uncertain WoW API usage.

Apply when:

- changing event handlers
- changing aura, spell, unit, stats, map, scenario, delve, XP, reputation, flight, item, mount, pet, toy, or frame APIs
- touching anything that may interact with protected Blizzard UI
- API signatures, payloads, return values, nil cases, or secret predicates are uncertain

Rules:

- Verify exact function name.
- Verify arguments.
- Verify return values.
- Verify event payloads.
- Verify nil/delayed/loading cases.
- Verify combat lockdown or taint risk.
- Verify secret predicate status in the matching local source mirror; check both mirrors when both clients can be affected.
- Do not infer signatures from memory.
- Prefer modern `C_` namespace APIs when they are the Retail-safe path.
- Call out uncertainty explicitly.

### Pattern: Minimal Addon Patch

Use for normal OUS edits.

Rules:

- Work one file at a time unless explicitly asked otherwise.
- Preserve names, structure, formatting, and architecture.
- Do not rename functions, tables, frames, SavedVariables, or slash commands.
- Do not refactor working systems unless explicitly asked.
- Prefer targeted helpers over large rewrites.
- Avoid unrelated side effects.
- Keep enUS text.
- Do not add dependencies.
- Do not invent helper systems.

Patch style:

- Show exact replacement blocks.
- Specify exact insertion spot.
- Keep comments concise and explain the boundary or reason, especially for public OUS APIs and compatibility code.
- Preserve non-obvious existing comments.
- Mention edge cases briefly.

### Pattern: XPBar Debug

Use when editing:

- `xpbar_core.lua`
- `xpbar_engine.lua`
- `xpbar_delves.lua`
- `xpbar_favorites.lua`

Rules:

- Preserve module boundaries and load order.
- Prefer sticky session-safe fixes over broad heuristics.
- Handle max-level reputation behavior carefully.
- Handle favorite faction persistence carefully.
- Handle login/reload/zoning timing carefully.
- Handle delve completion and scenario/map transitions carefully.

### Pattern: Flightmaster Safe Edit

Use when editing:

- `Flightmaster.lua`
- `FlightRouting.lua`
- `Data/FlightData.lua`
- `Data/FlightRoutingDB.lua`

Rules:

- Preserve learned-route behavior.
- Preserve arrival threshold behavior.
- Preserve independent tooltip behavior.
- Treat third-party tooltip taint as possible.
- Avoid changing data formats unless required.
- Avoid changing storage/learning logic for display-only fixes.

### Pattern: OUS2 Config UI Edit

Use when editing:

- `Config2\OUS2Theme.lua`
- `Config2\OUS2Config.lua`
- `Config2\OUS2Page_*.lua`
- OUS2 assets/docs

Rules:

- Use T.Tex, T.Colors, T.Fonts, T.Frame, T.Scroll, T.Scale, T.Icons, and T.Card.
- Do not hardcode texture paths, RGB colors, or frame constants in page files.
- Parent pages to `C.pageContainer`.
- Register pages with `OUS.Config2.RegisterPage`.
- Use `C.SetHelpText` / `C.ClearHelpText` for hover help.
- Use manual NineSlice only.
- Do not use emoji.
- Remove debug borders before production commit.
- Preserve `/ous` as the primary OUS2 entry point and `/ous2` as its alias; do not reintroduce the retired legacy configuration paths.
- Reusable numeric slider controls should use the OUS2 scale-control assets and `T.Scale` constants instead of Blizzard `OptionsSliderTemplate`, unless explicitly requested.

### Pattern: Openables Safe Edit

Use when editing `Openables.lua` or `OpenablesDB.lua`.

Rules:

- Preserve secure button architecture.
- Use macro `/use item:ID` for secure item use.
- Never set `OnMouseDown` or `OnMouseUp` on secure button.
- Avoid direct `C_Container.UseContainerItem` for the secure openables button path.
- Guard delayed item info.
- Do not change DB format unless explicitly approved.

### Pattern: AutoRemount Safe Edit

Use when editing `AutoRemount.lua` or `AutoRemountSpells.lua`.

Rules:

- Preserve spell DB keyed-table style.
- Preserve gather/exclude separation.
- Avoid protected mount/form calls in unsafe contexts.
- Avoid debug/chat spam.
- Be careful with combat, profession crafting, shapeshift, mounts, and spy mode.

### Pattern: Utilities Safe Edit

Use when editing `Utilities.lua`.

Rules:

- Preserve rare announcer waypoint restoration.
- Preserve auto repair merchant timing.
- Preserve junk seller pending queue behavior.
- Respect junk blacklist collection-time behavior.
- Use existing batch/timer logic unless explicitly changing it.

### Pattern: Documentation Maintainer

Use for documentation updates.

Rules:

- Read code before changing docs when possible.
- Do not modify code.
- Do not invent features.
- Keep current phase/status accurate.
- Update related documentation consistently when needed.
- Keep `AGENTS.md` synchronized when durable architecture, standards or reusable engineering rules change.
- Report code/doc mismatches.

### Pattern: New Module Blueprint

Use when adding a new OUS module.

Goals:

- Keep the module independent.
- Preserve TOC discipline.
- Preserve toggle/default/reset/config patterns.
- Avoid cross-module coupling.
- Add OUS2 integration when appropriate.

Checklist:

1. Module file.
2. `OdysseusDB.modules.<moduleName>` default.
3. Account/per-character DB defaults.
4. `OUS.<moduleDefaults>` if settings exist.
5. Reset integration.
6. TOC entry before the OUS2 configuration layer.
7. OUS2 page integration if needed.
8. Help/slash command documentation.
9. Toolbox integration if useful.

---

## Do Not Do

Do not:

- Rewrite the addon.
- Flatten or restructure modules.
- Convert the project to a different framework.
- Introduce Ace3 or other dependencies unless explicitly requested.
- Change database formats casually.
- Use Classic-only APIs.
- Use deprecated APIs.
- Create polling loops for state.
- Hook protected Blizzard frames/functions directly.
- Replace working systems because a generic Lua pattern looks cleaner.
- Treat generated data files as ordinary logic files.
- Assume AI-generated docs are correct without checking code.

---

## Preferred Response Format for Codex

For analysis/report tasks:

1. Summary
2. Files inspected
3. Findings
4. Risks/uncertainties
5. Suggested next step

For code-change tasks:

1. Summary of change
2. Files changed
3. Why the change is safe
4. Edge cases considered
5. Testing steps in WoW

For API-check tasks:

1. API verified
2. Source checked
3. Signature/return values
4. Nil/combat/taint/secret-value risks
5. Recommended usage
