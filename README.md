# Odysseus Utility Suite

**Odysseus Utility Suite** is a modular Quality-of-Life addon for **World of Warcraft Retail and Forever** focused on utility, visibility, and clean customization.

It combines several standalone tools into one suite while keeping each module independently toggleable from a single Midnight-themed configuration window.

---

## License

OUS-owned code is licensed under the [MIT License](LICENSE). Bundled libraries and other third-party works retain their own terms. See the [third-party notices](THIRD_PARTY_NOTICES.md) for attribution and library licenses. The v1.1.0 TOC retains its existing metadata. The root license states the grant for OUS-owned code.

## Versioning

Current addon version **1.1.2**, build **2026-12-09**. OUS adopted Semantic Versioning 2.0.0 in v1.1.0. In **MAJOR.MINOR.PATCH**, MAJOR indicates breaking changes to documented compatibility, MINOR indicates compatible features or public API deprecations, and PATCH indicates compatible fixes. [Semantic Versioning 2.0.0 specification](https://semver.org/)

## Modules

### Central Configuration
The suite uses the OUS2 Midnight-themed configuration frame, opened with `/ous` or `/ous2`.

Features include:
- per-module enable/disable toggles
- Midnight-themed standalone config UI
- settings grouped by module
- safe reset / wipe actions where appropriate
- Flight Master export support for learned flight-time data

---

### Openables
Scans your bags after every bag update and surfaces a single-click button for the first actionable item found. No more hunting through bags for tier tokens, crest pouches, mounts, pets, or unlearned recipes.

Highlights:
- built-in database of 700+ items spanning Classic through TWW 11.2: tier tokens, crest pouches, sparks, delve keys, coffer key shards, contracts, profession knowledge, gems, enchanting materials, rep insignia, and legacy crafting fragments
- smart collection filtering — already-learned mounts, collected pets, and known toys are automatically skipped via Blizzard collection APIs (`C_MountJournal`, `C_PetJournal`, `C_ToyBox`)
- recipe scanning — unlearned recipes detected dynamically via item class API, no static recipe DB required; already-known recipes filtered via `C_TradeSkillUI` and tooltip data
- dynamic category classification at scan time — no static mapping required
- category-colored border: purple (mount), blue (pet), green (toy), pink (recipe), orange (knowledge), grey (currency), gold (cache)
- category badge overlay: M / P / T / R / K / G — hidden for generic caches
- custom item list — add by ID, drag-and-drop, or remove individually
- per-item minimum quantity threshold so small stacks don't trigger the button
- session blacklist (right-click) and permanent blacklist (Shift+right-click)
- auto-open mode: uses the item automatically 0.3s after a bag update
- scalable button (0.5×–2.0×) with lock/unlock positioning — drag handle shown when unlocked
- cooldown sweep overlay
- blacklist management frame and custom list management frame
- mass add frame: queue multiple items via drag-and-drop, set quantities, commit all at once
- export frame: outputs custom list as ready-to-paste `OpenablesDB.lua` lines
- combat-safe: hides on combat entry, rescans on exit; taint-free secure button implementation

Commands:
- `/op add <itemID> [qty]` — add item to custom list
- `/op remove <itemID>` — remove from custom list
- `/op list` — open blacklist management frame
- `/op clist` — open custom items management frame
- `/op madd` — open drag-and-drop mass add frame
- `/op unblacklist <itemID>` — remove from permanent blacklist
- `/op auto` — toggle auto-open
- `/op lock` / `/op unlock` — lock/unlock button position
- `/op status` — show current settings

---

### Stats Bar
A movable character statistics overlay with two display modes.

Highlights:
- **Single-line mode**: customizable template with stat tokens
- **Table mode**: vertical two-column layout with iLvl, primary stat, and secondaries in spec priority order
- Spec priority database covering all specs from murloc.io (Mythic+)
- Combat-safe: all stats cached on events, never read live in restricted contexts
- Per-character settings — template, font size, table width, position
- Both frames independently movable and lockable
- Font size and table width adjustable live from config or slash commands

Commands:
- `/sb toggle` — toggle on/off
- `/sb table` — toggle table view
- `/sb template <text>` — set single-line template
- `/sb size <8-24>` — set font size
- `/sb lock` / `/sb unlock` — lock/unlock bar position
- `/sb tlock` / `/sb tunlock` — lock/unlock table position
- `/sb tokens` — show all template tokens
- `/sb reset` — reset to defaults
- `/sb status` — show current settings

---

### Auto Remount
Automatically remounts after gathering herbs, mining ore, logging lumber, or any other loot-based interaction. Install and forget.

Highlights:
- spell ID database covering all gathering professions from Classic through Midnight
- per-character and account-wide mount override
- fallback to favourite mount when no override is set
- druid Travel Form skip (toggleable)
- silent mode to suppress mount error messages
- safety checks: combat lockdown, flying, dead/ghost, dungeon/raid instance, profession crafting UI
- no-loot fallback for accepted gathering interactions (e.g. trap disarm); interaction ownership prevents stale delayed callbacks from acting on a newer interaction
- Spy keeps unknown candidates transient: LOOT_READY or LOOT_OPENED must arrive within 5 seconds, then LOOT_CLOSED confirms discovery; supports FasterLoot's fast loot path
- Spy prints one notification per newly discovered SpellID; its persistent review/export frame has Refresh, Copy All, and confirmed Clear
- separate Custom Spells window manages user-approved production triggers; Spy discoveries are not automatically promoted
- structural mount/harmful filtering guards custom triggers and Spy while preserving built-in gathering authority
- minimal explicit exclusion database with three records: 13262 — Disenchant; 6247 — Opening Halloween Event (Take Bucket); 1234969 — Ethereal Augmentation; future exclusions require demonstrated runtime need
- standalone Audit window with DB Audit, Spellbook, and Talents modes, manual Refresh, and plain-text Copy All
- full slash command set via `/ar` and `/autoremount`

Commands:
- `/ar mount <name>` — set character mount
- `/ar account <name>` — set account-wide mount
- `/ar reset` — clear character mount override
- `/ar reset account` — clear account mount override
- `/ar toggle` — toggle on/off
- `/ar druid` — toggle druid form skip
- `/ar delay <sec>` — set remount delay (0.1–5.0s)
- `/ar silent` — toggle error notifications
- `/ar spy` — toggle spy mode
- `/ar spyfilter` — manage spy filter blacklist
- `/ar custom` — open Custom Spells management (also available through OUS2 Actions: Open/Add Custom Spells)
- `/ar audit` — open AutoRemount Audit
- `/ar add <id>` / `/ar remove <id>` — manage custom spell IDs
- `/ar export` / `/ar wipe` — export or clear custom spell IDs
- `/ar status` — show current settings
- `/ar help` — show all commands

Custom Spells supports SpellID input, Add Spell or Enter, icon/name/ID rows with Remove, and confirmed Clear All. Existing add/remove/wipe commands remain supported; the numeric `OdysseusDB.autoRemount.customSpells` array is unchanged.

Audit uses one 800 × 560 window with top controls **DB Audit | Spellbook | Talents | Refresh | Copy All | Close**. Refresh queries only the selected mode; Copy All selects that mode's plain-text report for Ctrl+C. Returning to the list preserves the snapshot. No audit snapshots are saved and no polling is used.

DB Audit shows runtime classification signals, not an exhaustive static Buff/Aura classifier. Spellbook covers known player skill-line spells, excluding the separate pet bank, unexpanded profession offsets, and flyout contents. Absence does not mean “not a class spell.” Talents reports selected active entries and primary definition SpellIDs, not every secondary effect/aura or PvP talent; unapplied edits are withheld.

User-reported Retail 12.1.0 world, fishing, gathering, combat, raid, and loot tests with only Ethereal Augmentation explicitly excluded produced **zero new persistent Spy discoveries**. FasterLoot and Fishing Tracker interoperability remained functional in those tested scenarios. This is bounded runtime evidence, not coverage of every game activity. See [AutoRemount implementation and runtime evidence](Documentation/ARCHITECTURE.md#autoremount-engine-and-research-surfaces) for lifecycle details, audit limitations, and the separate mock/static validation record.

---

### Experience, Reputation & Delves Bar
A modular tracking bar system for modern Retail progression.

Highlights:
- experience tracking
- reputation tracking at max level
- Renown, Friendship faction, Paragon support
- Warband-aware reputation text parsing
- scrollable session statistics for experience, reputation, gross personal gold gained/spent, total OUS repair costs across personal and guild-first repairs, junk quantity/value, and Midnight Season 2 Mistcrests
- confirmed Reset Counters clears current-session gains without clearing saved history; Gold Debug provides copyable diagnostics and a highlighted field reference
- Session Stats display and Mistcrest controls within the XP Bar configuration page
- reward toast notifications
- Delves companion + journey tracking
- configurable fade / wake / auto-hide behavior

Commands:
- `/xpstats`

---

### Flight Master
A flight timer and routing helper for Flight Map / Taxi use.

Highlights:
- learned flight durations saved locally
- bundled + learned route timing lookups
- configurable timer bar
- destination tooltip with gold name/zone text and dynamic 220–360 px width
- optional Hide Blizzard Tooltip (default OFF) shows only OUS on destination nodes; the current node keeps Blizzard's "You are here" tooltip
- tested with Zygor enabled and disabled, without a third-party dependency
- itinerary sidebar for hovered destinations
- estimated total route time when route data is known
- export workflow for newly learned routes

---

### Flight Routing

Forever Flight Map enhances the native taxi panel on Forever in Eastern Kingdoms and Kalimdor. Open **Forever Map** in OUS2 or use the **Forever Flight Map** dashboard card.

- Detailed Blizzard artwork with bounded readiness checks and stock fallback, optional permanent localized zone names, and a flight map legend.
- Automatic ordinary quest markers with tracking controls, independent Midnight Arcane tooltips, and the nearest known or reachable flight point.
- Quest Marker Size in OUS2 ranges from 16 to 32 and defaults to 22. Markers resize around stable centers and leave native flight points available for hover and selection.
- Quest direction, native travel guidance with a separately configurable landing segment, and coexistence with the cyan FlightRouting preview and FlightMaster.
- Three native route visibility policies, **Blizzard Default**, **Restore on Mouse Leave**, and **Clean Idle**.

The module defaults on with enhanced artwork, quest markers and interaction, quest tooltips, nearest-flight information, all three quest guidance lines and the legend. Zone names default off and route visibility defaults to Clean Idle. Existing saved settings take precedence. The v1.1.2 activation fix was verified on Forever 1.60.1 build 71346. Retail keeps its native flight map. [Compatibility and scoped acceptance](Documentation/OUS_RETAIL_FOREVER_COMPATIBILITY_AUDIT.md#phase-4d-release-follow-up--2026-12-07)
Enhances taxi destination previews with itinerary sidebar, route hop breakdown, and custom line drawing on the flight map.

---

### Utilities
A collection of small but powerful QoL tools bundled into one module.

**Extra Action Button artwork**:
- Optional `OdysseusDB.utilities.hideExtraActionArtwork` setting (default: `false`)
- Hides only Blizzard's decorative artwork around the Extra Action Button and Zone Ability frame; buttons, icons, cooldowns, clicks, positioning, and Edit Mode remain Blizzard-owned
- Creates no replacement border or backdrop
- Disable Enhance QoL's equivalent hide-artwork option when using the OUS setting so both addons do not control the same Blizzard artwork

**Rare Announcer** (`/ous_rare`):
- Target any mob and announce its name, classification, and location to General chat
- Classification tags: `[Rare]`, `[Rare Elite]`, `[Elite]`, `[World Boss]`, `[Normal]`
- Native Blizzard waypoint hyperlink — click in chat to open world map at the location
- TomTom support — activates the navigation arrow automatically if TomTom is installed
- Open world only guard

**Auto Repair**:
- Automatically repairs all items when a merchant is opened
- Guild First uses one native repair request when guild repair is permitted, without relying on cached Guild Bank coverage; Blizzard uses available guild repair resources and charges personal funds for any remainder
- Otherwise uses own gold with the existing affordability check
- Optional chat reports personal repair cost using Own funds, or the quoted bill plus the observed guild repair/withdrawal allowance as a Guild-first repair request without claiming actual guild funds or the final funding split
- Session Stats shows one Repairs (Own + Guild) total containing the full known bill for every OUS-initiated repair; actual personal wallet spending continues to count separately in Gold Spent, with no inferred guild/personal split or Guild Repairs row

**Junk Seller**:
- Automatically sells grey quality items when a merchant is opened
- Sells one bag entry per 0.2s to avoid "Item is busy" errors; reported item totals count physical stack quantities
- Limit to 12 bag entries per batch (configurable) — `Sell Next 12 (X left)` button for remainder
- Button remains available while the merchant is open and Junk Seller is enabled, inside the bottom-left footer
- Optional Shift protection applies to automatic/delayed batch starts and button clicks
- Sale values use the actual bag-item hyperlink's per-unit vendor price multiplied by stack quantity
- Optional Detailed Sale Report (default OFF) prints one clickable item link, quantity, and whole-stack value per accepted sale; Announce Junk Sales controls the final summary separately
- Per-item blacklist to exclude specific items from selling
- Combat safe — stops immediately on combat lockdown

**OUS Junk broker**:
- LibDataBroker display for current carried grey-junk vendor value, including blacklisted grey items and physical stack quantities
- Uses current bag-item hyperlink pricing consistent with Junk Seller, with colored Blizzard coin amounts; `*` indicates values still loading
- Tooltip shows current bag quantity/value and Session Stats junk totals; Reset Counters clears only session totals, not bag values
- Left-click shows Session Stats; right-click shows Gold Diagnostics without toggling either closed
- Works with Titan Panel and other LDB hosts; Titan is not required

Commands:
- `/ous_rare` — announce targeted mob to General chat with waypoint

---

### Toolbox
A floating icon bar giving one-click access to all active OUS module panels.

Highlights:
- one icon per active module — OUS Config, XP Bar Stats, Flight Master, Fishing Tracker, Auto Remount, Stats Bar, Openables
- horizontal and vertical layout modes, toggleable live
- drag handle overlay when unlocked — icon buttons disabled during repositioning
- smart screen-aware popup positioning — layout orientation drives the direction, available screen space drives the side
- Openables quick-action popup: Mass Add, Custom List, Blacklist — Midnight-themed, anchors intelligently relative to bar position
- Stats Bar toggle is mode-aware — hides whichever frame is currently active without changing mode
- Flight Master and Auto Remount buttons open Config on their respective tab; click again to close
- scale, position, direction, and lock state persisted across sessions
- enable/disable toggle in Config General tab

Commands:
- `/tb toggle` — show/hide toolbox
- `/tb lock` / `/tb unlock` — lock or unlock position
- `/tb scale [0.5-2.0]` — set icon scale
- `/tb ver` / `/tb hor` — switch layout direction
- `/toolbox` — alias for `/tb`

---

### Faster Loot
A fast auto-loot module that respects group loot, locked items, and bag-full situations.

---

### Fishing Tracker
A location-aware fishing tracker with session and global statistics, fish-per-hour tracking, currency tracking, and trash filtering.

When The Coiled Huntress (item 244790) is equipped, its current Venom appears in green beside the fishing skill. The display reads the equipped rod's native structured tooltip, refreshes through UI/catch/equipment events, and clears when the rod or value is unavailable. It uses the existing font setting, with no inferred Venom counter or persistent Venom data. Equip/unequip/re-equip, applicable catch updates, and the tested spend/convert path passed in-game testing.

---

## Commands

### Toolbox
- `/tb` / `/toolbox` — full command set (see Toolbox section above)

### Main
- `/ous` — open the OUS2 configuration window
- `/ous2` — alias for the OUS2 configuration window
- `/ous help` — open the on-screen help window

### Openables
- `/op` / `/openables` — full command set (see Openables section above)

### Stats Bar
- `/sb` / `/statsbar` — full command set (see Stats Bar section above)

### Auto Remount
- `/ar` / `/autoremount` — full command set (see Auto Remount section above)

### XP / Reputation
- `/xpstats`

### Utility / Debug
- `/toasttest`
- `/delvedebug`
- `/ousdebug`

---

## Design Notes

The TOC loads the generated databases from `Data/`. `FlightData.lua` contains flight timings, `FlightRoutingDB.lua` contains directed taxi routes, and `ReputationDB.lua` contains reputation metadata. See [development tools](Tools/README.md) for database maintenance.

- Built for **WoW Retail 12.0+** (Midnight expansion)
- Midnight-themed standalone configuration UI
- Modular structure with minimal coupling between systems
- Event-driven design — no polling loops or `OnUpdate` for state checks
- No taint — secure button implementation via `SecureActionButtonTemplate` with macro attributes; zero `OnMouseDown` scripts on secure frames
- Character stats cached safely — never read live in combat or restricted contexts
- Collection filtering via Blizzard APIs only — no static itemID→collectibleID mapping databases

---

## Installation

1. Download or copy the `OdysseusUtilitySuite` folder.
2. Place it in: `World of Warcraft/_retail_/Interface/AddOns/`
3. Launch the game and enable the addon from the AddOns list.
4. Type `/ous` to open the OUS2 configuration window.

---

## Current Focus

OUS2 is the primary configuration framework. Current focus is post-migration polish and feature expansion.

Completed OUS2 pages:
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

XP Bar migration is complete: its OUS2 page is a hub for Global, Experience, Reputation, Favorites, Session Stats, and Help child views. Delves configuration remains available through XP Bar, including Back to XP Bar navigation, but no longer has a standalone sidebar or General dashboard entry.

Phase 5 follow-up work:
- General page polish
- Enabled/disabled card states
- Module count summary
- Global Options functionality
- Reset semantics review
- XP Bar color controls
- Favorites management API review
- Delves lock/unlock review
- Flightmaster advanced controls
- Toolbox expansion
- Faster Loot rules
- Pending OUS2 left-navigation Help page
- Pending OUS2 left-navigation Changelog page
- Helper extraction
