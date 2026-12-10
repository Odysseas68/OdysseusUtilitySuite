-- Addon   : OdysseusUtilitySuite
-- File    : Config2\OUS2Page_Changelog.lua
-- Version : 2026.12.10
-- Desc    : OUS2 compact read-only release notes viewer
-- ================================================

-- luacheck: globals CreateScrollBoxLinearView ScrollUtil

local _, OUS = ...
local T = OUS.Theme
local C = OUS.Config2

local page = CreateFrame("Frame", nil, C.pageContainer)
page:SetAllPoints()
page.usesInnerScrollBar = true
page:Hide()

local SECTION_ORDER = {
    "Added",
    "Changed",
    "Fixed",
    "Documentation",
    "Infrastructure",
    "Notes",
}

local SECTION_ALLOWED = {}
for _, sectionName in ipairs(SECTION_ORDER) do
    SECTION_ALLOWED[sectionName] = true
end

local CHANGELOG_SOURCE = [=[
# Changelog

All notable changes to **Odysseus Utility Suite** will be documented in this file.

## [Version 1.1.3 - 2026-12-10]

### Changed

- Updated bundled Retail flight timings to 15,642 records with 42 additions, three updated durations, and five legacy aliases removed.
- Moved the bundled flight timing, taxi routing, and reputation databases into Data/. The taxi graph and reputation data are unchanged.

### Notes

- Added local maintenance managers for Retail flight data, package verification, and deployment with backup and rollback. These tools are kept in the development checkout.

---

## [Version 1.1.2 - 2026-12-09]

### Fixed
- Fixed Forever Flight Map enhancements failing to activate after a client maintenance update. Removed the exact build requirement while retaining existing client compatibility and runtime safety checks. Verified on Forever 1.60.1 build 71346.

---

## [Version 1.1.1 - 2026-12-09]

### Added
- Forever Flight Map has a Quest Marker Size slider from 16 to 32, with a default of 22.

### Changed
- Quest markers resize around stable centers. Improved directional placement separates quest markers from one another and keeps native flight points available for hover and selection.

### Fixed
- Fixed Forever Flight Map quest markers disappearing at certain marker sizes.

---

## [Version 1.1.0 - 2026-12-07]

### Added
- Forever Flight Map enhances the native taxi map in Eastern Kingdoms and Kalimdor with detailed Blizzard artwork, optional permanent localized zone names and a map legend. Artwork readiness checks are bounded and stock artwork stays available.
- Ordinary quest markers show automatically. Hover for an independent Midnight Arcane quest tooltip, the nearest known or reachable flight point, quest direction, native travel guidance and an independently configurable landing-to-quest line. Interact with markers to track or untrack quests.
- Open Forever Map in OUS2 or use the Forever Flight Map card on General. Choose Blizzard Default, Restore on Mouse Leave or Clean Idle. The enhancements coexist with FlightMaster and the cyan FlightRouting preview and are exclusive to Forever.

### Changed
- Forever Flight Map defaults to enabled with Clean Idle. Artwork, quest markers and interaction, tooltips, nearest-flight information, all three quest guidance lines and the legend default on. Zone names default off. Existing saved choices are preserved.
- Retail and Forever now use Interface 120107 and 16001, respectively. Delves remains available on Retail and is omitted from the Forever XP Bar hub.
- XP Bar Favorites uses themed scrollbars in the faction chooser and dashboard, with reputation tooltips above the dashboard. Added reputation metadata for The Labyrinth of Kindo'jan and Aqir Research Enclave.
- Updated bundled Retail flight-node and route records, including Tokka's Landing and the Labyrinth.

### Fixed
- FlightMaster: fixed Hide Blizzard Tooltip for native Forever TaxiFrame buttons while preserving Retail FlightMap behavior. Changing the option clears the retained OUS tooltip.
- Stats Bar uses the namespaced specialization API for specialization and primary-stat lookups.

### Notes
- Scoped Forever and Retail production checks passed. Horde testing covered one discovered flight point. Multi-destination Horde routing and broader combat and compatibility cases remain open.

---

## [Version 1.0.9 - 2026-10-26]

### Added
- Junk Seller: optional native 3D Goblin with Merchant Counter backdrop, 32/64/96 viewport sizes, camera-distance control and an independent Play Test Animation preview. 3D defaults OFF; size defaults to 96 and distance to 1.2.
- Junk Seller: animated Goblin Counting Gold / Spinning Coin choices and compact Midnight vendor button with live queue counts. Existing Shift confirmation and 12-item batching remain.
- Delves: current Instance ID and Map ID beneath the progress bars, with placeholders for positioning preview.

### Changed
- OUS2: Midnight Railway scrollbar with native dragging and smooth wheel scrolling; Changelog and XP Bar Help retain their own native scrollbars.
- Junk Seller: merchant-relative artwork and button placement support Blizzard and Krowi vendor layouts. Existing 2D artwork remains the default/fallback.

### Fixed
- OUS2 closes on combat entry, blocks opening during combat and stays closed afterwards. Manual reopening refreshes the retained page, preserving the active XP Bar child section.
- Utilities master disable stops automatic repair/sales and stale sale callbacks; restores OUS-hidden ability artwork when safe.
- Openables delayed Auto Open rechecks settings, combat, candidate and bag slot; stale or duplicate pending attempts are discarded.
- Disabled XP/Rep/Delves bars stay hidden. Journey MAX uses confirmed maximum renown; Stats Bar reads respect both combat policy and Blizzard stat secrecy.
- Fishing Tracker UI activity no longer extends the recent-fishing attribution window.
- Flight distance previews tolerate unavailable map IDs. Flight Master button textures and the standalone Help banner path use the correct asset references.

### Notes
- Dependency maintenance: bundled LibSharedMedia-3.0 updated to release 3.0-184. Available media still depend on enabled providers.

---

## [Version 1.0.8 - 2026-10-09]

### Added
- AutoRemount: Custom Spells window with SpellID input, Add/Remove, confirmed Clear All, and an Open/Add Custom Spells action in OUS2. Existing custom-spell commands remain supported.
- AutoRemount: Audit window (/ar audit) with DB Audit, Spellbook, and Talents modes, selected-mode Refresh, and plain-text Copy All. Spy also has a display-only Refresh button.

### Changed
- Spy waits up to 5 seconds for initial loot evidence and confirms only on loot closure. LOOT_READY supports FasterLoot; replacement, harmful/mount spells, Spy disable, combat end, and stale-timer checks clear or protect pending candidates. Chat announces each new SpellID once.
- Structural harmful/mount filtering guards custom triggers and Spy while preserving built-in gathering authority. Only Ethereal Augmentation remains explicitly excluded for observed persistent/noisy Spy behavior.

### Fixed
- Interaction ownership prevents stale no-loot fallback and delayed loot-close remount callbacks from acting on newer gathering interactions.

### Notes
- Retail 12.1.0 world play, fishing, Herbalism, Mining, raid combat, and boss-loot tests with only Ethereal Augmentation explicitly excluded produced no new persistent Spy discoveries. FasterLoot/Fishing Tracker interoperability and real Spellbook/Talent audit data were exercised in-game. Coverage is bounded to those scenarios; no dedicated death-handler test is claimed.

---

## [Version 1.0.7 - 2026-10-05]

### Added
- Fishing Tracker: The Coiled Huntress now shows current Venom beside your fishing skill. Reads the equipped rod's tooltip value, refreshes on catches and equipment/inventory updates, and clears when the rod or value is unavailable.
- Venom uses the existing Fishing Tracker font setting. Equip, unequip, re-equip, catch updates, and the tested spend/convert path passed in-game testing.

---

## [Version 1.0.6 - 2026-10-02]

### Added
- Flight Master: optional Hide Blizzard Tooltip, default OFF, shows only OUS for destination nodes. The current node keeps Blizzard's "You are here" tooltip. No third-party dependency; tested with Zygor enabled and disabled.
- Flight Master: gold destination name/zone at 14 px, with width that grows and shrinks within 220–360 px and height that follows wrapped text.

### Fixed
- Flight Master: hidden tooltips survive ownerless GameTooltip re-show activity and dismiss on node leave or map close.

---

## [Version 1.0.5 - 2026-09-20]

### Changed
- Guild First Auto Repair messages now show the observed guild repair/withdrawal allowance for context without changing repair funding behavior.

### Fixed
- Session Stats no longer counts existing character XP progress as XP gained after login or `/reload`.

---

## [Version 1.0.4 - 2026-09-19]

### Changed
- Repairs (Own + Guild) now shows the full cost of every OUS-initiated repair, whether paid with personal gold, guild funds, or both. Gold Spent continues to track personal-wallet spending separately.

---

## [Version 1.0.3 - 2026-09-17]

### Fixed
- Guild First Auto Repair now works without opening Guild Bank first, using Blizzard's available guild repair funds and personal funds for any remainder.

### Changed
- Gold Spent still includes personal contributions to guild-first repairs. Repairs shows attributable Own-funds repairs only; the unused Guild Repairs row is removed.
- Guild-first chat reports a repair request and quoted bill, without guessing who paid.

---

## [Version 1.0.2 - 2026-09-17]

### Added
- Added OUS Junk for Titan Panel and other LibDataBroker hosts, showing carried grey-junk vendor value with colored coin amounts; Titan is optional.
- Includes blacklisted grey items and stack quantities, using the same item-instance pricing as Junk Seller.
- Hover for current bag and session junk totals. Left-click opens Session Stats; right-click opens Gold Diagnostics. Reset Counters leaves bag values unchanged.

### Fixed
- Corrected the initial junk-value display after login or reload.

---

## [Version 1.0.1 - 2026-09-16]

### Added
- Expanded Session Stats with Guild Repairs and junk quantity/value breakdowns, plus Reset Counters for current-session gains without clearing saved history.
- Added copyable Gold Diagnostics and a clearer, color-highlighted help window for troubleshooting.
- Added optional Detailed Sale Report with clickable item links, stack quantities, and sale values; the existing summary announcement remains separate.

### Fixed
- Improved gold and repair tracking during combined merchant transactions and cold login; guild repairs remain separate from personal spending.
- Corrected junk-sale values for affected item instances and counted physical quantities in stacked junk sales.
- Kept the Junk Seller button available inside the merchant's bottom-left footer while preserving Shift protection and 12-entry sale batches.
- Improved guild-first Auto Repair checks and personal-gold fallback.

---

## [Version 1.0.0 - 2026-09-14]

### Added
- Expanded Session Stats with experience, reputation, Gold Gained, Gold Spent, Repairs, and Midnight Season 2 Mistcrests with Session, Current, and Season values.
- Added XP Bar settings for Session Stats sections and individual Mistcrest visibility; the scrollable frame reflows as sections and currencies are hidden.

### Changed
- Moved Delves configuration access under XP Bar and removed redundant Delves sidebar and General dashboard entries without removing Delves functionality or settings.

### Fixed
- Prevented owned Mistcrest balances from appearing as session gains after a cold login.

### Notes
- OUS now uses semantic versioning beginning with version 1.0.0; build dates remain date-based.

---

## [2026-09-13]

### Added
- Added Zone Catch Details with Fish, Currency, and Other classification indicators.

### Changed
- Improved Fishing Tracker classification, Fish-only lists and percentages, Other totals, and Overall Zone fish statistics while preserving existing history.

---

## [2026-09-12]

### Added
- Added Fishing Tracker scale and font controls, Midnight Fishing support for the Vaults of Atal'Utek, and `/ous mapinfo` diagnostics.
- Added a thin scrollbar to bound the Fishing Tracker catch list in locations with many recorded catches.

### Changed
- Completed OUS2 configuration parity, including module controls for Flight Master, Faster Loot, and Toolbox, and retired the legacy configuration UI.

### Fixed
- Fixed Fishing Tracker fish-name overlap after switching Overall Statistics tabs and removed the fishing-pole icon's inset border artifact.

---

## [2026-08-31]

### Changed
- Updated Flight Master route data and XP Bar Delves data for current Midnight content.

### Fixed
- Fixed Flight Master's map tooltip backdrop error in restricted UI contexts while preserving time and cost details.

---

## [2026-08-17]

### Added
- Added Gnarldor Isle support to Midnight Fishing and Delves companion detection.

---

## [2026-07-11]

### Added
- Added a Utilities option, disabled by default, that hides only Blizzard's Extra Action Button and Zone Ability decorative artwork without replacing or modifying the underlying ability buttons.
- Added matching OUS2 and legacy Utilities controls backed by `OdysseusDB.utilities.hideExtraActionArtwork`.
- Added a session-only Delves Lock/Unlock Frame control for ordinary Left Click dragging outside combat; locking saves the position and restores normal visibility.

### Changed
- Improved the XP Bar Global layout with full selected font and border-style names, a dedicated Border section, aligned controls, and separate Display and Border reset actions.
- Updated XP Bar, Delves, and Flight Master color selectors to use compact square color swatches.
- Improved Delves reset placement, button sizing, and Help descriptions; Reset Defaults now clearly covers templates, colors, and dimensions, while Reset Position affects only the bar position.
- Replaced the old Delves Shift-drag workflow. Unlocking previews the bar outside Delves, keeps live values inside Delves, and automatically returns to locked state when leaving the settings page, entering combat, or reloading.

### Notes
- Artwork refreshes are reapplied through safe Blizzard post-hooks and lifecycle events, with combat requests deferred until combat ends.
- Disable Enhance QoL's equivalent hide-artwork option when using the OUS version so both addons do not control the same Blizzard artwork.

---

## [2026-07-08]

### Added
- Added OUS2 XP Bar Favorites action to open the existing Favorites selector.
- Added `OUS.OpenXPBarFavoritesSelector()` as the public bridge for opening the selector safely.
- Added public Toolbox helpers for direction, scale, reset position, and initialization status.
- Added OUS2 Toolbox controls for scale and reset position using the public Toolbox runtime API.

### Changed
- Updated OUS2 Toolbox lock, direction, scale, and reset-position controls to use public Toolbox helpers instead of direct runtime-state manipulation.
- Updated Toolbox scaling to follow the Flight Master model: the movable parent frame remains at `SetScale(1)` while saved scale is folded into dimensions, spacing, and child button sizes.

### Fixed
- Updated Openables to display separate non-stackable copies of the same openable itemID as a combined button count.
- Kept Openables focused on the current duplicated itemID after each open until all copies are consumed, then resumes normal next-item scanning.
- Fixed Toolbox scale-position drift when changing scale from OUS2 or `/tb scale`.

### Notes
- OUS2 delegates saving to the existing selector and does not directly write `favFactions`.
- In-game verified after `/reload`, including selector layering above OUS2, combat blocking, saving, hover dashboard refresh, and legacy modifier-right-click behavior.

---

## [2026-07-04]

### Added
- Added Delves OUS2 `Reset Defaults` and `Reset Position` parity.
- Added `.github\skills\ous-reference-workspace\SKILL.md` for safe shared Reference workspace usage.

### Documentation
- Documented the shared `Reference\` engineering workspace and its read-only, local-only contract.
- Updated reference guidance to prefer `Reference\Blizzard\wow-ui-source` for Blizzard API and FrameXML checks.
- Added `Documentation\OUS2_XPBAR_PARITY.md`.
- Established the dedicated engineering checklist for XP Bar, Reputation, and Delves OUS2 parity.
- Synchronized OUS2 documentation so remaining XP Bar parity work is tracked from the dedicated plan.
- No production Lua code changed.

---

## [2026-07-03]

### Documentation
- Documented the BuffBars reference addon as a validated Retail 12.0.x proof-of-concept that should remain frozen until 12.1 aura API behavior is researched.
- Marked BuffBars production integration as blocked pending `ManagedAuraContainer` / `AuraContainer` / `AuraButton` research and a separate 12.1 prototype.
- Updated long-term engineering notes to preserve the 12.0.x aura lessons while avoiding premature production porting.

---

## [2026-06-28]

### Documentation
- Added initial `Documentation\BUFFBARS_DESIGN.md` for the validated BuffBars reference audit.
- Tracked BuffBars as a future Phase 6 candidate without adding production module files or TOC entries.
- Added long-term Retail-safe aura lessons to `CLAUDE.md`.

---

## [2026-06-25]

### Added
- **OUS2 Flight Master**: advanced-control parity for map tooltips, timer bar unlock/drag preview, width, height, scale, font size, border size, texture/font/border selectors, bar color, border color, export, wipe confirmation, reset position, and reset appearance.
- **OUS2 shared helpers**: reusable media dropdown, color picker, and copy-text dialog helpers in `Config2\OUS2Config.lua`.

### Changed
- Migrated the OUS minimap launcher from a manually owned minimap button to LibDataBroker-1.1 + LibDBIcon-1.0.
- Migrated minimap SavedVariables from `showMinimapButton` / `minimapAngle` to `OdysseusDB.minimap.hide` / `OdysseusDB.minimap.minimapPos`.
- Preserved OUS2 Show Minimap Button behavior through the existing public Core APIs.
- Documented that third-party minimap managers own broker launcher visibility and OUS will not add HidingBar-specific minimap workarounds.
- **Flightmaster**: OUS2 scale changes call `OUS.ApplyFlightSettings()` and use the engine's dimension-based scaling path instead of applying user scale with `timerBar:SetScale()`.
- **Flightmaster reset**: OUS2 Reset Appearance restores visual settings while preserving learned flight times.

### Documentation
- Added coding-comment guidance for major helpers, public OUS APIs, and non-obvious integration boundaries.
- Added third-party addon compatibility guidance, including broker-compatible launcher/minimap preference via LibDataBroker-1.1 + LibDBIcon-1.0.

---

## [2026-06-03]

### Added
- **Utilities**: New module -- `Utilities.lua` -- rare announcer, auto repair, junk seller
- **Utilities -> Rare Announcer** (`/ous_rare`): target any mob and announce to General chat with classification tag (`[Rare]`, `[Rare Elite]`, `[Elite]`, `[World Boss]`, `[Normal]`), native Blizzard waypoint hyperlink via `C_Map.SetUserWaypoint` + `GetUserWaypointHyperlink()` (restores previous pin after 0.1s), TomTom support (`AddWaypoint` with `source="OUS"`, `crazy=true`), open world only guard, localized General channel table (Leatrix Plus pattern, 10 locales)
- **Utilities -> Auto Repair**: auto-repairs on `MERCHANT_SHOW`; guild repair first (`GetGuildBankWithdrawMoney` permission check), own gold fallback; announces cost in chat with coin icons (`UI-GoldIcon`, `UI-SilverIcon`, `UI-CopperIcon` at 14x14); colored fund source (green = guild, amber = own)
- **Utilities -> Junk Seller**: scans bags on `MERCHANT_SHOW`, collects grey quality non-blacklisted items into `junkPending`; sells one item per 0.2s timer chain via `C_Container.UseContainerItem`; `limitTo12` option batches 12 at a time with `Sell Next 12 (X left)` button; button always visible when junk present, anchored to `MerchantFrame BOTTOMRIGHT`; `requireShift` shows button and waits for click; `UI_ERROR_MESSAGE` stops selling on `ERR_VENDOR_DOESNT_BUY`; combat guard on both `OnMerchantShow` and `SellNextItem`
- **Config -> Utilities tab**: new tab with Rare Announcer, Auto Repair, and Junk Seller sections; per-section checkboxes for all settings
- **Core**: `utilities` module default; `OdysseusDB.utilities` settings (`rareEnabled`, `repairEnabled`, `guildRepair`, `announceRepair`); `OdysseusDB.utilities.junkSell` sub-table (`enabled`, `requireShift`, `announceJunk`, `limitTo12`, `blacklist`); migration guard for `limitTo12` on older saved data
- **Toolbox**: Utilities button added before Openables (`ability_repair` icon)

### Changed
- **Config -> General**: module toggles reformatted to 2-column layout (4 rows instead of 8, saves ~140px vertical space); uses `ChatConfigCheckButtonTemplate` with named frame pattern matching existing toggles

### Infrastructure
- `Utilities.lua` added to TOC before `Toolbox.lua`
- TOC version bumped to `2026.06.03`

---

## [2026-05-29]

### Added
- **Flightmaster**: Live distance countdown below the timer bar -- straight-line world coordinate distance using `C_Map.GetWorldPosFromMapPos()`, auto-switches between meters (`743m`) and kilometers (`1km 345m`), light blue color matching the map tooltip
- **Flightmaster**: Distance interpolates live during flight (known time) or estimates using avg taxi speed ~28 yards/sec (unknown time)
- **Flightmaster**: Border color picker added next to the border selector -- live drag preview, persists across reloads
- **Flightmaster**: `OUS.SetFlightBarColor`, `OUS.SetFlightBorderColor`, `OUS.PreviewFlightBar`, `OUS.ShowFlightTextFrames`, `OUS.HideFlightTextFrames` -- Config.lua now calls all bar operations through the OUS table (no direct StatusBar method calls from Config)
- **FlightRouting**: Total route distance in the itinerary panel -- sum of all hop segments using world coordinates. Summary lines recolored: Total Hops (gold), Estimated Time (green), Distance (light blue)
- **FlightData**: Updated to FlyTravelTimes v1.1.6 + 37 personal Midnight routes -- 13,062 total routes, 538 nodes (1,421 routes recovered from pre-1.1.2 parser bug)

### Changed
- **Flightmaster**: Replaced `StatusBar` with plain `Frame` + `Texture` fill -- `SetWidth()` each frame eliminates StatusBar texture redraw hiccup
- **Flightmaster**: Decoupled `borderFrame`, `timerTextFrame`, `timerTopFrame`, `timerBottomFrame` from `timerBar` -- all parented to `UIParent`, anchored to bar, independent redraws
- **Flightmaster**: Timer text throttled to 1s updates, distance text to 0.1s -- bar fill still updates every frame
- **Config**: `OpenColorPicker` now includes `colorPickerFunc` for live drag preview on all color pickers (bar color and border color)

### Fixed
- **Flightmaster**: Distance display static during unknown-time flights -- now counts down using estimated average taxi speed
- **Flightmaster**: Border color not updating live -- `SetFlightBorderColor` now calls `SetBackdropBorderColor` directly without resetting the backdrop
- **Flightmaster**: Border color not persisting on reload -- color table updated in-place to preserve `colorTableRef` reference held by the color box
- **Flightmaster**: Decoupled frames not showing on unlock -- explicit show/hide added for all decoupled frames in lock/unlock toggle

### Infrastructure
- Standard file headers added to 13 engine/config files: `Fasterloot.lua`, `Fishingtracker.lua`, `xpbar_core.lua`, `xpbar_engine.lua`, `xpbar_delves.lua`, `xpbar_favorites.lua`, `AutoRemount.lua`, `StatsBar.lua`, `Openables.lua`, `Toolbox.lua`, `Config.lua`, `xpbar_config.lua`, `Help.lua`
- `FlightRouting.lua` standard header added

---

## [2026-05-15]

### Added
- **Toolbox**: New module -- floating icon bar giving one-click access to all OUS module panels
  - One icon per active module: OUS Config, XP Bar Stats, Flight Master, Fishing Tracker, Auto Remount, Stats Bar, Openables
  - Horizontal and vertical layout modes (`/tb ver` / `/tb hor`)
  - Drag handle overlay when unlocked -- all icon buttons disabled during repositioning to prevent accidental clicks
  - Smart screen-aware positioning: layout direction determines popup axis, available space determines side
  - Openables quick-action popup: Mass Add, Custom List, Blacklist -- Midnight-themed buttons, auto-positions to stay on screen
  - Stats Bar toggle respects current display mode (table vs single-line) -- pure show/hide, mode preserved
  - Flight Master and Auto Remount buttons open Config on their respective tab; click again to close
  - Persists position, scale, direction, lock state, and visibility across sessions via `OdysseusDB.toolbox`
  - Module enable/disable checkbox in Config General tab
  - Full slash command set via `/tb` and `/toolbox`
- **Help Frame**: Reworked from single scrolling list to tabbed frame matching Config nav aesthetic
  - 6 tabs: General, Toolbox, XP & Rep, Auto Remount, Stats Bar, Openables
  - Midnight-themed nav buttons (accent strip, sheen, hover/active states)
  - `ScrollFrame` + `FontString` per tab -- top-down rendering, lazy-created on first visit
  - Compact banner (200x100) + title + separator shared across all tabs
  - Extracted to standalone `Help.lua` -- no Config.lua dependency
- **Config**: `OUS.ConfigFrame.ShowTab` and `OUS.ConfigFrame.currentNavTab` exposed for external callers

### Changed
- **Config**: General tab module toggle checkboxes spacing tightened from 35px to 28px to accommodate Toolbox toggle
]=]

local function SetTextColor(fontString, color)
    fontString:SetTextColor(color[1], color[2], color[3], color[4])
end

local function Trim(text)
    return (text or ""):match("^%s*(.-)%s*$")
end

local function StripSimpleBold(text)
    return (text or ""):gsub("%*%*(.-)%*%*", "%1")
end

local function AddLine(lines, text)
    lines[#lines + 1] = text
end

local function ParseReleaseHeading(text)
    local heading = Trim(text)
    local bracketed = heading:match("^%[(.-)%]$")
    if bracketed then
        heading = bracketed
    end

    local version, date = heading:match("^(.-)%s+%-%s+(%d%d%d%d%-%d%d%-%d%d)$")
    if version and date then
        return Trim(version), date
    end

    date = heading:match("^(%d%d%d%d%-%d%d%-%d%d)$")
    if date then
        return nil, date
    end

    return heading, nil
end

-- Parses only the heading, section, and bullet forms currently used by CHANGELOG.md.
local function ParseChangelog(markdown)
    local releases = {}
    local currentRelease
    local currentSection

    for rawLine in (markdown .. "\n"):gmatch("([^\n]*)\n") do
        local line = rawLine:gsub("\r$", "")
        local releaseHeading = line:match("^##%s+(.+)$")
        local sectionHeading = line:match("^###%s+(.+)$")
        local indent, bullet = line:match("^(%s*)%-%s+(.+)$")

        if releaseHeading then
            local version, date = ParseReleaseHeading(releaseHeading)
            currentRelease = {
                version = version,
                date = date,
                sections = {},
            }
            releases[#releases + 1] = currentRelease
            currentSection = nil
        elseif sectionHeading and currentRelease then
            sectionHeading = Trim(sectionHeading)
            if SECTION_ALLOWED[sectionHeading] then
                currentSection = sectionHeading
                if not currentRelease.sections[currentSection] then
                    currentRelease.sections[currentSection] = {}
                end
            else
                currentSection = nil
            end
        elseif bullet and currentRelease and currentSection then
            local prefix = string.len(indent or "") > 0 and "  - " or "- "
            local entries = currentRelease.sections[currentSection]
            entries[#entries + 1] = prefix .. StripSimpleBold(Trim(bullet))
        elseif Trim(line) ~= "" and currentRelease and currentSection then
            local entries = currentRelease.sections[currentSection]
            entries[#entries + 1] = StripSimpleBold(Trim(line))
        end
    end

    return releases
end

local function BuildReleaseNotesText(releases)
    local lines = {}

    for index = 1, #releases do
        local release = releases[index]
        if release.date or release.version then
            if #lines > 0 then
                AddLine(lines, "")
            end

            if release.version and release.date then
                AddLine(lines, "|cFFAA88FF" .. release.version .. "|r  |cFFFFD166" .. release.date .. "|r")
            else
                AddLine(lines, "|cFFFFD166" .. (release.date or release.version) .. "|r")
            end

            for _, sectionName in ipairs(SECTION_ORDER) do
                local entries = release.sections[sectionName]
                if entries and #entries > 0 then
                    AddLine(lines, "  |cFFAA88FF" .. sectionName .. "|r")
                    for _, entry in ipairs(entries) do
                        AddLine(lines, "  " .. entry)
                    end
                end
            end
        end
    end

    return table.concat(lines, "\n")
end

local headerIcon = page:CreateTexture(nil, "ARTWORK")
headerIcon:SetTexture(T.Tex("IconChangelog"))
headerIcon:SetSize(T.Icons.pageHeader, T.Icons.pageHeader)
headerIcon:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -14)

local title = page:CreateFontString(nil, "OVERLAY", T.Fonts.title)
title:SetPoint("TOPLEFT", headerIcon, "TOPRIGHT", 10, 0)
title:SetText("Changelog")
SetTextColor(title, T.Colors.accent)

local subtitle = page:CreateFontString(nil, "OVERLAY", T.Fonts.small)
subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
subtitle:SetText("Compact release notes from CHANGELOG.md")
SetTextColor(subtitle, T.Colors.textDim)

local headerDivider = page:CreateTexture(nil, "ARTWORK")
headerDivider:SetTexture(T.Tex("Divider"))
headerDivider:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -58)
headerDivider:SetPoint("TOPRIGHT", page, "TOPRIGHT", -18, -58)
headerDivider:SetHeight(6)

local scrollBox = CreateFrame("Frame", nil, page, "WowScrollBox")
scrollBox:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -76)
scrollBox:SetPoint("TOPRIGHT", page, "TOPRIGHT", -34, -76)
-- The shared scroll child is taller than its viewport at minimum window height.
scrollBox:SetPoint("BOTTOMLEFT", C.pageContainer:GetParent(), "BOTTOMLEFT", 18, 18)

local scrollBar = CreateFrame("EventFrame", nil, page, "MinimalScrollBar")
scrollBar:SetWidth(12)
scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 4, 0)
scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 0)

T.StyleMinimalScrollBar(scrollBar)

local content = CreateFrame("Frame", nil, scrollBox)
content.scrollable = true

local notes = content:CreateFontString(nil, "OVERLAY", T.Fonts.small)
notes:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
notes:SetJustifyH("LEFT")
notes:SetJustifyV("TOP")
notes:SetWordWrap(true)
notes:SetSpacing(4)
SetTextColor(notes, T.Colors.text)

local parsedReleases = ParseChangelog(CHANGELOG_SOURCE)
local releaseNotesText = BuildReleaseNotesText(parsedReleases)
notes:SetText(releaseNotesText)

local function UpdateContentSize()
    local width = math.max(1, scrollBox:GetWidth() - 4)
    content:SetWidth(width)
    notes:SetWidth(width)
    content:SetHeight(notes:GetStringHeight() + 20)
end

scrollBox:SetScript("OnSizeChanged", UpdateContentSize)
UpdateContentSize()

local view = CreateScrollBoxLinearView()
view:SetPanExtent(T.Scroll.scrollStep)
ScrollUtil.InitScrollBoxWithScrollBar(scrollBox, scrollBar, view)

local function Refresh()
    UpdateContentSize()
end

C.RegisterPage("Changelog", page, Refresh)
