-- Addon   : OdysseusUtilitySuite
-- File    : Forever\FlightMapForever.lua
-- Version : 2026.12.06
-- Desc    : Enhanced artwork and quest navigation on Forever's native taxi map.
-- ================================================

-- luacheck: read globals issecretvalue canaccessvalue NumTaxiNodes TaxiNodeGetType TaxiNodeName TaxiNodePosition
-- luacheck: read globals GetNumRoutes TaxiGetNodeSlot GetBuildInfo GetTaxiMapID GameFontHighlightSmall DEFAULT_CHAT_FRAME
-- luacheck: read globals GetTimePreciseSec

-- luacheck: read globals GameFontNormalLarge
-- luacheck: read globals GetMouseFoci
-- luacheck: read globals IsShiftKeyDown IsAltKeyDown IsControlKeyDown IsModifiedClick
-- luacheck: read globals hooksecurefunc TaxiIsDirectFlight

local C_Map, C_TaxiMap = C_Map or {}, _G.C_TaxiMap or {}
local addonName, OUS = ...
local engine = {}
OUS.ForeverFlightMap = engine

OUS.foreverFlightMapDefaults = {
    questMarkers = true,
    questMarkerSize = 22,
    questInteraction = true,
    questTooltips = true,
    nearestFlight = true,
    questDirection = true,
    questTravel = true,
    questLanding = true,
    enhancedArtwork = true,
    zoneNames = false,
    legend = true,
    routeVisibility = "cleanIdle",
}

-- Share the validated range with the Forever-only configuration page.
local markerSizeRange = { min = 16, max = 32, step = 1 }
engine.questMarkerSizeRange = markerSizeRange

local policies = { blizzard = true, restore = true, cleanIdle = true }

local C_QuestLog, C_SuperTrack = C_QuestLog or {}, _G.C_SuperTrack or {}
local expectedVersion, expectedBuild, expectedInterface = "1.60.1", "71309", 16001

local maxSlots, maxRows, maxHops, maxQuests = 512, 1024, 128, 256
local stateByType = { CURRENT = 0, REACHABLE = 1, UNREACHABLE = 2 }

local observer = CreateFrame("Frame")
local session
local markerPool = {}
local questTooltip, tooltipOwner
local guidanceFrame, guidanceLine, guidanceOwner
local travelLines = {}
local legend, nativePreview, cleanupRestore
local artworkJob
local artworkTiles = {}

local zoneLabels, zoneLabelConfigured = {}, {}
local UpdateZoneNames
-- Registered source and target artwork identities for Forever 1.60.1.71309.
local artworkMaps = {
    [1463] = { source = 1415, sourceArt = 2140, targetArt = 2145,
        sx = 1.61489665753, ox = -0.279075120671, sy = 1.07659758104, oy = -0.0756800605405 },
    [1464] = { source = 1414, sourceArt = 2142, targetArt = 1279,
        sx = 1.51190705552, ox = -0.250476762046, sy = 1.00793739594, oy = -0.0135537299780 },
}
local nativeHover, idleOwner
local cleanupHooks = {}
local midnightBorder = { 0.35, 0.26, 0.47, 0.92 }
local midnightBackground = { 0.07, 0.055, 0.105, 0.97 }
local travelColor = { 135 / 255, 217 / 255, 161 / 255, 0.9 }
local lineStyles = {
    flight = { text = "Flight route", color = { 0, 0.8, 1, 1 }, thickness = 5 },
    direction = { text = "Quest direction", color = { 214 / 255, 181 / 255, 1, 1 }, thickness = 2 },
    travel = { text = "Quest travel route", color = travelColor, thickness = 3 },
    landing = { text = "Landing to quest", color = { 194 / 255, 1, 214 / 255, 1 }, thickness = 1 },
}
local OnQuestClick, QueueOverlayRefresh, HideArtwork
local referenceMarkerSize = 18
local refreshEvents = {
    QUEST_LOG_UPDATE = true, QUEST_POI_UPDATE = true, QUEST_WATCH_LIST_CHANGED = true,
    QUEST_DATA_LOAD_RESULT = true, SUPER_TRACKING_CHANGED = true, TAXI_NODE_STATUS_CHANGED = true,
}

local function Available(value)
    if issecretvalue(value) then return false end
    return value == nil or canaccessvalue(value)
end

local function Public(value)
    if Available(value) then return value end
end

local function Field(row, key)
    if type(row) == "table" then return Public(row[key]) end
end

local function Label(value)
    if not Available(value) then return "<restricted>" end
    if value == nil then return "nil" end
    if type(value) == "number" then return string.format("%.17g", value) end
    return tostring(value):gsub("[%c]", " "):gsub("|", "/")
end

-- Isolate native API failures and reject secret return values before consuming data.
local function Read(callable, ...)
    if type(callable) ~= "function" then return end
    local ok, a, b, c, d, e = pcall(callable, ...)
    if ok then return Public(a), Public(b), Public(c), Public(d), Public(e) end
end

local function Count(value, limit)
    if type(value) ~= "number" or value < 0 or value % 1 ~= 0 then return 0 end
    return math.min(value, limit)
end

local function ID(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function Point(x, y)
    return type(x) == "number" and type(y) == "number" and x >= 0 and x <= 1 and y >= 0 and y <= 1
end

local function XY(row)
    local position = Field(row, "position")
    return Read(Field(position, "GetXY"), position)
end

-- Read metadata and visibility without loading or interacting with either stock frame.
local function Visible(frameName)
    local frame = Public(_G[frameName])
    if frame then return Read(frame.IsVisible, frame) end
end

-- Only stock, live TaxiFrame sessions can arm or restore a native preview.
local function CleanupContext(releasing)
    if not session or not session.active or session.system ~= 1 or InCombatLockdown() then return end
    if not releasing and (not session.overlayEnabled or not (session.nativeCleanup or session.cleanIdle)) then return end
    local frame, routeMap = Public(_G.TaxiFrame), Public(_G.TaxiRouteMap)
    local modern = Public(_G.FlightMapFrame)
    if not frame or not routeMap or Visible("TaxiFrame") ~= true
        or (modern and Visible("FlightMapFrame") ~= false)
        or Public(routeMap:GetParent()) ~= frame or Public(frame:IsProtected()) ~= false
        or Public(routeMap:IsProtected()) ~= false then return end
    local map = Read(GetTaxiMapID)
    local count = Read(NumTaxiNodes)
    if artworkMaps[map] and (not session.taxiMap or session.taxiMap == map) and ID(count) and count <= maxSlots then
        return { frame = frame, routeMap = routeMap, open = session.opens, map = map, count = count }
    end
end

local function SameTaxiContext(context, previous)
    return context and previous and context.open == previous.open and context.map == previous.map
        and context.count == previous.count and context.frame == previous.frame and context.routeMap == previous.routeMap
end

local function CleanupButton(context, slot, button)
    if not ID(slot) or slot > context.count or not button or Public(_G["TaxiButton" .. slot]) ~= button
        or Public(button:GetID()) ~= slot or Public(button:IsProtected()) ~= false then return end
    local parent = Public(button:GetParent())
    return parent == context.frame or parent == context.routeMap
end

-- Measure Blizzard's texture pool without touching the cyan or quest line regions.
local function NativeTextureCount(context)
    local size = Public(_G.NUM_TAXI_ROUTES)
    if type(size) ~= "number" or size < 0 or size > maxSlots or size % 1 ~= 0 then return end
    local visible, textures = 0, {}
    for i = 1, size do
        local texture = Public(_G["TaxiRoute" .. i])
        if not texture or Public(texture:GetParent()) ~= context.routeMap then return end
        local shown = Public(texture:IsVisible())
        if type(shown) ~= "boolean" then return end
        textures[i] = { region = texture, shown = shown }
        if shown then visible = visible + 1 end
    end
    return visible, textures
end

local function MutableTaxiTexture(row)
    local texture = row.region
    return Read(texture.GetObjectType, texture) == "Texture"
        and Read(texture.IsProtected, texture) == false
end

-- Hide only stock texture regions from a known baseline, and remember just the regions we hid.
local function SuppressIdlePaths(context, reason)
    if not session.cleanIdle then return end

    local before, textures = NativeTextureCount(context)

    if not textures then return end
    for _, row in ipairs(textures) do
        if row.shown and not MutableTaxiTexture(row) then

            return
        end
    end
    if before == 0 then return end
    local hidden = {}
    if SameTaxiContext(context, idleOwner) then hidden = idleOwner.hidden end
    for i, row in ipairs(textures) do
        if row.shown then
            row.region:Hide()
            if Public(row.region:IsVisible()) == false then hidden[i] = row.region end
        end
    end
    context.hidden = hidden
    idleOwner = context

end

-- Give back only the same baseline textures this probe hid, without redrawing an active preview.
local function ReleaseIdlePaths(reason)
    if not idleOwner then return end

    if InCombatLockdown() then return end
    local owner = idleOwner
    idleOwner = nil
    local context = CleanupContext(true)
    if not SameTaxiContext(context, owner) or (nativeHover and nativeHover.kind ~= "CURRENT") then

        return
    end
    local before, textures = NativeTextureCount(context)
    if not textures then return end
    if before ~= 0 then

        return
    end
    for i, texture in pairs(owner.hidden) do
        local row = textures[i]
        if not row or row.region ~= texture or not MutableTaxiTexture(row) then

            return
        end
    end
    for i, texture in pairs(owner.hidden) do
        if not textures[i].shown then texture:Show() end
    end

end

-- Verify the direct paths and DISTANT controls before replaying Blizzard's initial-map helper.
local function QualifiedDirectPaths(context)
    local direct, current = {}, nil
    for slot = 1, context.count do
        local kind = Read(TaxiNodeGetType, slot)
        if kind == "CURRENT" then
            if current then return nil, "multiple current slots" end
            current = slot
        elseif kind == "REACHABLE" then
            local ok, isDirect = pcall(TaxiIsDirectFlight, slot)
            if not ok or not Available(isDirect) then return nil, "direct-flight state unavailable" end
            if isDirect then direct[#direct + 1] = slot end
        elseif kind == "DISTANT" then
            if not CleanupButton(context, slot, Public(_G["TaxiButton" .. slot])) then
                return nil, "DISTANT button identity or protection unavailable"
            end
        elseif kind ~= "UNREACHABLE" and kind ~= "NONE" then
            return nil, "native slot state unavailable"
        end
    end
    if not current or #direct == 0 then return nil, "no verified initial direct path" end
    if not Point(Read(TaxiNodePosition, current)) then
        return nil, "current position unavailable"
    end
    for _, slot in ipairs(direct) do
        if Read(TaxiGetNodeSlot, slot, 1, true) ~= current
            or Read(TaxiGetNodeSlot, slot, 1, false) ~= slot
            or not Point(Read(TaxiNodePosition, slot)) then
            return nil, "direct route endpoint unavailable or mismatched"
        end
    end
    return #direct
end

-- Reuse the qualified Phase 3H reset before suppressing paths left by a destination preview.
local function RestoreBaseline(context, before)
    if before == nil then return end
    if Public(_G.TAXI_MAP_WIDTH) ~= 580 or Public(_G.TAXI_MAP_HEIGHT) ~= 580 then

        return
    end
    local direct = QualifiedDirectPaths(context)
    local restore = Public(_G.DrawOneHopLines)
    if not direct or type(restore) ~= "function" or restore ~= cleanupRestore then

        return
    end
    local ok = pcall(restore)
    local after = NativeTextureCount(context)

    return ok and after == direct
end

-- Arm only after Blizzard has generated the hovered reachable destination preview.
local function ObserveNativeEnter(button)
    if not session or not (session.nativeCleanup or session.cleanIdle) or not session.overlayEnabled
        or InCombatLockdown() then return end
    nativePreview = nil
    local context = CleanupContext()
    if not context then

        return
    end
    button = Public(button)
    local slot = button and Public(button:GetID())
    if not CleanupButton(context, slot, button) or Public(button:IsVisible()) ~= true then return end
    session.nativeHoverSeen = true
    local kind = Read(TaxiNodeGetType, slot)
    nativeHover = { button = button, slot = slot, kind = kind }
    if kind == "CURRENT" then
        idleOwner = nil
        SuppressIdlePaths(context, "current-node hover redrew native direct paths")
        return
    end
    if kind == "UNREACHABLE" or kind == "REACHABLE" then idleOwner = nil end
    if kind ~= "REACHABLE" then return end
    local hops = Read(GetNumRoutes, slot)
    local before = NativeTextureCount(context)

    local name = Read(TaxiNodeName, slot)
    if not ID(hops) or hops > maxHops or before ~= hops or type(name) ~= "string" or name == "" then

        return
    end
    context.button, context.slot, context.hops, context.name = button, slot, hops, name
    nativePreview = context

end

-- Restore baseline paths after the same stock button's native leave completes.
local function RestoreNativePreview(button)
    if not session or not session.overlayEnabled or not (session.nativeCleanup or session.cleanIdle) then return end
    if nativeHover and Public(button) == nativeHover.button then nativeHover = nil end
    local preview = nativePreview
    if not preview or Public(button) ~= preview.button then return end
    nativePreview = nil

    local context = CleanupContext()
    if not SameTaxiContext(context, preview)
        or not CleanupButton(context, preview.slot, button) or Public(button:IsVisible()) ~= true
        or Read(TaxiNodeGetType, preview.slot) ~= "REACHABLE"
        or Read(TaxiNodeName, preview.slot) ~= preview.name then

        return
    end
    local before = NativeTextureCount(context)
    if before ~= preview.hops then

        return
    end
    if RestoreBaseline(context, before) then
        SuppressIdlePaths(context)
    end
end

-- Secure post-hooks have no removal operation. Keep their callbacks gated after stop.
local function InstallCleanupHooks()
    local bindings = { TaxiNodeOnButtonEnter = ObserveNativeEnter, TaxiNodeOnButtonLeave = RestoreNativePreview }
    for name in pairs(bindings) do
        if type(Public(_G[name])) ~= "function" then return false end
    end
    for name, callback in pairs(bindings) do
        if not cleanupHooks[name] then
            local ok = pcall(hooksecurefunc, name, callback)
            if not ok then return false end
            cleanupHooks[name] = true
        end
    end
    return true
end

-- A mid-session enable can preserve a preview that started before the secure hooks were installed.
local function ApplyIdlePolicy(nativeOpen)
    if not session.cleanIdle or not session.overlayEnabled then return end

    local context = CleanupContext()
    if not context then return end
    session.idleOpenPending = nil
    if SameTaxiContext(context, idleOwner) or nativeHover then

        return
    end
    local foci = Read(GetMouseFoci)
    if type(foci) ~= "table" or #foci > 32 then return end
    for i = 1, #foci do
        local focus = Public(foci[i])
        if (type(focus) == "table" or type(focus) == "userdata") and type(Public(focus.GetID)) == "function" then
            local slot = Public(focus:GetID())
            if ID(slot) and slot <= context.count and Public(_G["TaxiButton" .. slot]) == focus then
                if CleanupButton(context, slot, focus) then ObserveNativeEnter(focus) end

                return
            end
        end
    end
    if nativeOpen and session.nativeHoverSeen then

        return
    end
    if nativeOpen or RestoreBaseline(context, NativeTextureCount(context)) then
        SuppressIdlePaths(context)
    end
end

-- Read the native slot identity and coordinates used by the overlay and route checks.
local function LegacySlots()
    local slots, counts = {}, {}
    local total = Read(NumTaxiNodes)
    if not ID(total) or total > maxSlots then return slots, counts, total end
    for i = 1, total do
        local kind = Read(TaxiNodeGetType, i)
        local name, x, y
        if kind ~= "NONE" then
            name = Read(TaxiNodeName, i)
            x, y = Read(TaxiNodePosition, i)
        end
        slots[i] = { kind = kind, name = name, x = x, y = y }
        counts[kind or false] = (counts[kind or false] or 0) + 1
    end
    return slots, counts, total
end

local function Index(index, key, value)
    if key == nil then return end
    if not index[key] then index[key] = {} end
    local bucket = index[key]
    bucket[#bucket + 1] = value
end

-- Index live modern records independently by node ID and native slot.
local function Modern(mapID)
    local result = { bySlot = {}, byID = {} }
    local rows = Read(C_TaxiMap.GetAllTaxiNodes, mapID)
    if type(rows) ~= "table" or #rows > maxRows then return result end
    result.total = #rows
    for i = 1, #rows do
        local row = Public(rows[i])
        if Field(row, "isMapLayerTransition") == false then
            local x, y = XY(row)
            local node = { id = Field(row, "nodeID"), slot = Field(row, "slotIndex"), name = Field(row, "name"),
                state = Field(row, "state"), x = x, y = y }
            if ID(node.slot) then Index(result.bySlot, node.slot, node) end
            if ID(node.id) then Index(result.byID, node.id, node) end
        end
    end
    return result
end

local function Unique(index, key)
    local rows = key ~= nil and index[key]
    if rows and #rows == 1 then return rows[1] end
end

-- Require agreement from both live feeds in the same taxi coordinate space.
local function ProximityNodes(slots, counts, total, modern)
    local nodes, current = {}, nil
    if not ID(total) or total ~= #slots or not ID(modern.total) or modern.total > maxRows then

        return nodes, current
    end
    for slot, legacy in ipairs(slots) do
        local node = Unique(modern.bySlot, slot)
        local expected = stateByType[legacy.kind]
        if legacy.kind == "DISTANT" then expected = 2 end
        local reason
        if expected == nil then reason = "unsupported legacy state"
        elseif legacy.kind == "CURRENT" and counts.CURRENT ~= 1 then reason = "ambiguous current slot"
        elseif not node then reason = "missing or ambiguous non-transition live slot"
        elseif not ID(node.id) or Unique(modern.byID, node.id) ~= node then reason = "missing or ambiguous node ID"
        elseif type(legacy.name) ~= "string" or legacy.name == "" or legacy.name ~= node.name then reason = "slot/name disagreement"
        elseif not Point(legacy.x, legacy.y) or not Point(node.x, node.y) then reason = "invalid or inaccessible coordinates"
        elseif legacy.x ~= node.x or legacy.y ~= node.y then reason = "legacy/modern coordinate disagreement"
        elseif node.state ~= expected then reason = "legacy/modern state disagreement" end
        if not reason then
            node.kind = legacy.kind
            nodes[#nodes + 1] = node
            if legacy.kind == "CURRENT" and counts.CURRENT == 1 then current = node end
        end
    end

    return nodes, current
end

-- Tie-break by node ID and slot while retaining every equal-score identity.
local function ClosestPOI(x, y, width, height, nodes, current)
    local result = {}
    local function Consider(key, node, score)
        local best = result[key]
        if not best or score < best.score then
            result[key] = { node = node, score = score }
        elseif score == best.score then
            if node.id < best.node.id or (node.id == best.node.id and node.slot < best.node.slot) then best.node = node end
        end
    end
    for _, node in ipairs(nodes) do
        local score = ((node.x - x) * width) ^ 2 + ((node.y - y) * height) ^ 2
        Consider("known", node, score)
        if node.kind == "REACHABLE" then Consider("reachable", node, score) end
        if node == current then Consider("current", node, score) end
    end
    return result
end


-- Limit the input to ordinary, active, non-hidden quest POIs on the native taxi map.
local function CollectQuests(taxiMap)
    local q = C_QuestLog
    local tracked = Read(C_SuperTrack.GetSuperTrackedQuestID)
    local rows = Read(q.GetQuestsOnMap, taxiMap)
    local entries = Read(q.GetNumQuestLogEntries)
    if type(rows) ~= "table" or #rows > maxRows or not ID(entries) or entries > maxRows then return {} end
    local blocked, byID, order = {}, {}, {}
    for i = 1, entries do
        local info = Read(q.GetInfo, i)
        local id = Field(info, "questID")
        if ID(id) and (Field(info, "isHidden") or Field(info, "isInternalOnly")) then blocked[id] = true end
    end
    for i = 1, #rows do
        local poi = Public(rows[i])
        local id = Field(poi, "questID")
        local x, y = Field(poi, "x"), Field(poi, "y")
        if ID(id) and not blocked[id] and Point(x, y)
            and Field(poi, "isQuestStart") == false and Field(poi, "isMapIndicatorQuest") == false then
            local quest = byID[id]
            if not quest and #order < maxQuests and Read(q.IsOnQuest, id) == true
                and Read(q.IsQuestTask, id) == false and Read(q.IsWorldQuest, id) == false then
                quest = { id = id, taxiPOIs = {}, complete = Read(q.IsComplete, id),
                    ready = Read(q.ReadyForTurnIn, id), tracked = tracked == id }
                byID[id] = quest
                order[#order + 1] = quest
            end
            if quest then quest.taxiPOIs[#quest.taxiPOIs + 1] = { x = x, y = y } end
        end
    end
    return order
end

-- A line never outlives its quest hover.
local function HideGuidance()
    guidanceOwner = nil
    if guidanceLine then guidanceLine:Hide() end
    for _, line in ipairs(travelLines) do line:Hide() end
end

local function HideLegend()
    if legend then legend:Hide() end
end

-- Keep quest text off the shared GameTooltip and clear all owned tooltip state on release.
local function ClearQuestTooltip(reason)
    HideGuidance(reason)
    if tooltipOwner and session then session.tooltipStatus = reason end
    tooltipOwner = nil
    if questTooltip then
        questTooltip:Hide()
        questTooltip.title:SetText("")
        questTooltip.body:SetText("")
        questTooltip.flight:SetText("")
        questTooltip.flight:Hide()
        questTooltip.separator:Hide()
        questTooltip:ClearAllPoints()
    end
end

-- Keep distance labels advisory and avoid duplicate destinations.
local function AppendFlightMasters(lines, proximity)
    local known, reachable, current = proximity.known, proximity.reachable, proximity.current
    if not known then return end
    if current and current.score == known.score then
        lines[#lines + 1] = "|cffb8acd1Closest flight master|r"
        lines[#lines + 1] = "|cffe6d29a" .. current.node.name .. " (Current location)|r"
    elseif known.node.kind == "REACHABLE" then
        lines[#lines + 1] = "|cffb8acd1Closest reachable flight master|r"
        lines[#lines + 1] = "|cff87d9a1" .. known.node.name .. "|r"
    else
        lines[#lines + 1] = "|cffb8acd1Closest known flight master|r"
        lines[#lines + 1] = known.node.name .. " |cffd6ac91(Currently unavailable)|r"
        if reachable then
            lines[#lines + 1] = "|cffb8acd1Closest reachable alternative|r"
            lines[#lines + 1] = "|cff87d9a1" .. reachable.node.name .. "|r"
        end
    end
end

-- Anchor to the real current button center, which can differ from its raw slot position.
local function ShowGuidance(marker, current)
    if not current then

        return
    end
    local frame = Public(_G.TaxiFrame)
    local routeMap = Public(_G.TaxiRouteMap)
    local button = Public(_G["TaxiButton" .. current.slot])
    if not frame or not routeMap or not button or Public(button:GetID()) ~= current.slot
        or Public(button:IsVisible()) ~= true
        or Read(TaxiNodeGetType, current.slot) ~= "CURRENT"
        or Read(TaxiNodeName, current.slot) ~= current.name then

        return
    end
    local parent = Public(button:GetParent())
    if parent ~= frame and parent ~= routeMap then

        return
    end
    local level = Read(frame.GetFrameLevel, frame)
    local strata = Read(frame.GetFrameStrata, frame)
    local routeLevel = Read(routeMap.GetFrameLevel, routeMap)
    if type(level) ~= "number" or type(strata) ~= "string" or type(routeLevel) ~= "number"
        or type(marker.nativeButtonLevel) ~= "number"
        or routeLevel <= level or marker.nativeButtonLevel <= level then

        return
    end
    local sx, sy = Read(button.GetCenter, button)
    local ex, ey = Read(marker.GetCenter, marker)
    local startScale = Read(button.GetEffectiveScale, button)
    local endScale = Read(marker.GetEffectiveScale, marker)
    if type(sx) ~= "number" or type(sy) ~= "number" or type(ex) ~= "number" or type(ey) ~= "number"
        or type(startScale) ~= "number" or type(endScale) ~= "number" then

        return
    end
    if sx * startScale == ex * endScale and sy * startScale == ey * endScale then

        return
    end
    if not guidanceFrame then
        guidanceFrame = CreateFrame("Frame", nil, frame)
        guidanceFrame:EnableMouse(false)
        guidanceFrame:EnableMouseWheel(false)
        guidanceFrame:SetAllPoints(frame)
    elseif Public(guidanceFrame:GetParent()) ~= frame then

        return
    end
    guidanceFrame:SetFrameStrata(strata)
    guidanceFrame:SetFrameLevel(level)
    if Public(guidanceFrame:GetFrameLevel()) ~= level then

        return
    end
    guidanceOwner = marker
    if not session.options.questDirection then return end
    if not guidanceLine then
        guidanceLine = Read(guidanceFrame.CreateLine, guidanceFrame, nil, "ARTWORK")
        if not guidanceLine then return end
        guidanceLine:Hide()
        guidanceLine:SetColorTexture(unpack(lineStyles.direction.color))
        guidanceLine:SetThickness(lineStyles.direction.thickness)
    end
    guidanceLine:SetStartPoint("CENTER", button)
    guidanceLine:SetEndPoint("CENTER", marker)
    guidanceLine:Show()

end

-- Follow the native ordered slot pairs and require an independent live identity for every endpoint.
local function ResolveTravelRoute(bySlot, current, destination)
    local count = Read(GetNumRoutes, destination.slot)

    if not ID(count) or count > maxHops then return nil, "missing or out-of-range hop count" end
    local hops = {}
    for i = 1, count do
        local from = Read(TaxiGetNodeSlot, destination.slot, i, true)
        local to = Read(TaxiGetNodeSlot, destination.slot, i, false)
        hops[i] = { from = from, to = to }

    end
    local path, seen = { current }, { [current.slot] = true }
    for i, hop in ipairs(hops) do
        if hop.from ~= path[i].slot then return nil, "route continuity failed at hop " .. i end
        local node = ID(hop.to) and bySlot[hop.to]
        if not node or (node.kind ~= "REACHABLE" and node.kind ~= "DISTANT") or seen[node.slot] then
            return nil, "unqualified or repeated destination slot at hop " .. i
        end
        path[i + 1], seen[node.slot] = node, true

    end
    if path[#path] ~= destination then return nil, "final hop does not reach the recommended destination" end
    return path
end

local function SameTravelNode(sample, live)
    return live and sample.id == live.id and sample.slot == live.slot and sample.kind == live.kind
        and sample.name == live.name and sample.x == live.x and sample.y == live.y
end

-- Stock button centers include Blizzard layout offsets. A hidden DISTANT button can still supply an anchor.
local function TravelAnchor(target, level, strata)
    local targetLevel = Public(target:GetFrameLevel())
    if type(level) ~= "number" or type(strata) ~= "string" or Public(target:GetFrameStrata()) ~= strata
        or type(targetLevel) ~= "number" or targetLevel <= level then return end
    local x, y = Read(target.GetCenter, target)
    local scale = Read(target.GetEffectiveScale, target)
    if type(x) == "number" and math.abs(x) < math.huge and type(y) == "number" and math.abs(y) < math.huge
        and type(scale) == "number" and scale > 0 and scale < math.huge then
        return { target = target, x = x * scale, y = y * scale }
    end
end

-- Recheck the live snapshot before exposing any segment from the independent probe pool.
local function ShowTravelRoute(marker, proximity)
    local known, current, reachable = proximity.known, proximity.current, proximity.reachable
    if current and known and current.score == known.score then return "current location" end
    if not reachable then return "no qualified reachable destination" end
    local sample = reachable.node

    if guidanceOwner ~= marker then return "current button or safe guidance layer unavailable" end
    local slots, counts, total = LegacySlots(true)
    local modern = Modern(marker.map, false)
    local nodes, liveCurrent = ProximityNodes(slots, counts, total, modern)
    if total ~= marker.proximitySlotCount or not current or not SameTravelNode(current.node, liveCurrent) then
        return "live slot count or current node changed"
    end
    local bySlot = {}
    for _, node in ipairs(nodes) do bySlot[node.slot] = node end
    local destination = bySlot[sample.slot]
    if not SameTravelNode(sample, destination) then return "live recommended destination changed or is ambiguous" end
    local path, reason = ResolveTravelRoute(bySlot, liveCurrent, destination)

    if not path then return reason end

    local frame, routeMap = Public(_G.TaxiFrame), Public(_G.TaxiRouteMap)
    if not frame or not routeMap then return "native taxi frame or route layer unavailable" end
    local level, strata = Public(guidanceFrame:GetFrameLevel()), Public(guidanceFrame:GetFrameStrata())
    local anchors = {}
    for i, node in ipairs(path) do
        local button = Public(_G["TaxiButton" .. node.slot])
        local parent = button and Public(button:GetParent())
        if not button or Public(button:GetID()) ~= node.slot or (parent ~= routeMap and parent ~= frame)
            or (node.kind ~= "DISTANT" and Public(button:IsVisible()) ~= true) then
            return "native button identity or visibility unavailable for slot " .. node.slot
        end
        anchors[i] = TravelAnchor(button, level, strata)
        if not anchors[i] then return "native button geometry or layer unavailable for slot " .. node.slot end
    end
    local quest = TravelAnchor(marker, level, strata)
    if not quest then return "quest marker geometry or layer unavailable" end

    anchors[#anchors + 1] = quest
    if not session.active or marker.openNumber ~= session.opens or frame ~= Public(guidanceFrame:GetParent())
        or Public(frame:IsVisible()) ~= true or Read(GetTaxiMapID) ~= marker.map
        or Read(NumTaxiNodes) ~= total then
        HideGuidance("cleared after native taxi identity changed")
        return "native taxi identity changed", true
    end
    local segmentCount = session.options.questLanding and #path or #path - 1
    for i = 1, segmentCount do
        local from, to = anchors[i], anchors[i + 1]
        if from.x == to.x and from.y == to.y then return "coincident anchors at segment " .. i end
        local line = travelLines[i]
        if not line then
            line = Read(guidanceFrame.CreateLine, guidanceFrame, nil, "ARTWORK", nil, -1)
            if not line then return "line allocation unavailable" end
            line:Hide()
            travelLines[i] = line
        end
        local style = i == #path and lineStyles.landing or lineStyles.travel
        line:SetColorTexture(unpack(style.color))
        line:SetThickness(style.thickness)
        line:SetStartPoint("CENTER", from.target)
        line:SetEndPoint("CENTER", to.target)
    end
    for i = 1, segmentCount do travelLines[i]:Show() end

    return "shown"
end

local function QuestStyle(quest)
    if quest.ready == true then return "Ready for turn-in", "UI-QuestIcon-TurnIn-Normal", "?" end
    if quest.complete == false and quest.ready == false then
        return "In progress", quest.tracked and "Quest-In-Progress-Icon-Brown" or "Quest-In-Progress-Icon-yellow", "..."
    end
    return quest.complete == true and "Complete" or "Quest status unavailable", nil, "!"
end

-- Own the Midnight palette and size the frame from the displayed strings on every render.
local function LayoutQuestTooltip(marker, title, lines, flightLines)
    local separatorHeight, separatorGap = 1, 4
    if not questTooltip then
        questTooltip = CreateFrame("Frame", nil, UIParent)
        questTooltip:SetFrameStrata("TOOLTIP")
        questTooltip:SetClampedToScreen(true)
        questTooltip:EnableMouse(false)
        local border = questTooltip:CreateTexture(nil, "BACKGROUND")
        border:SetAllPoints()
        border:SetColorTexture(unpack(midnightBorder))
        local bg = questTooltip:CreateTexture(nil, "BORDER")
        bg:SetPoint("TOPLEFT", 1, -1)
        bg:SetPoint("BOTTOMRIGHT", -1, 1)
        bg:SetColorTexture(unpack(midnightBackground))

        questTooltip.title = questTooltip:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        questTooltip.title:SetPoint("TOPLEFT", 11, -9)
        questTooltip.title:SetTextColor(0.94, 0.89, 1)
        questTooltip.body = questTooltip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        questTooltip.body:SetPoint("TOPLEFT", questTooltip.title, "BOTTOMLEFT", 0, -5)
        questTooltip.separator = questTooltip:CreateTexture(nil, "ARTWORK")
        questTooltip.separator:SetColorTexture(unpack(midnightBorder))
        questTooltip.separator:SetHeight(separatorHeight)
        questTooltip.separator:SetPoint("TOPLEFT", questTooltip.body, "BOTTOMLEFT", 0, -separatorGap)
        questTooltip.flight = questTooltip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        questTooltip.flight:SetPoint("TOPLEFT", questTooltip.separator, "BOTTOMLEFT", 0, -separatorGap)
        for _, font in ipairs({ questTooltip.body, questTooltip.flight }) do
            font:SetTextColor(0.91, 0.91, 0.95)
            font:SetSpacing(2)
        end
        for _, font in ipairs({ questTooltip.title, questTooltip.body, questTooltip.flight }) do
            font:SetJustifyH("LEFT")
            font:SetWordWrap(true)
            font:SetNonSpaceWrap(true)
        end
    end
    local minWidth, maxWidth, padding = 128, 352, 22
    local function TextWidth(font, value)
        local width = Read(font.GetUnboundedStringWidthForText, font, value)
        if type(width) == "number" and width > 0 then return width end
        return maxWidth - padding
    end
    local longest = TextWidth(questTooltip.title, title)
    for _, line in ipairs(lines) do longest = math.max(longest, TextWidth(questTooltip.body, line)) end
    for _, line in ipairs(flightLines) do longest = math.max(longest, TextWidth(questTooltip.flight, line)) end
    local width = math.min(maxWidth, math.max(minWidth, math.ceil(longest + padding)))
    local contentWidth = width - padding
    local showFlight = #flightLines > 0
    questTooltip:SetWidth(width)
    questTooltip.title:SetWidth(contentWidth)
    questTooltip.body:SetWidth(contentWidth)
    questTooltip.separator:SetWidth(contentWidth)
    questTooltip.flight:SetWidth(contentWidth)
    questTooltip.title:SetText(title)
    questTooltip.body:SetText(table.concat(lines, "\n"))
    questTooltip.flight:SetText(table.concat(flightLines, "\n"))
    questTooltip.separator:SetShown(showFlight)
    questTooltip.flight:SetShown(showFlight)
    questTooltip:SetPoint("BOTTOMLEFT", marker, "TOPRIGHT", 6, 4)
    questTooltip:Show()
    local titleHeight = Read(questTooltip.title.GetStringHeight, questTooltip.title)
    local bodyHeight = Read(questTooltip.body.GetStringHeight, questTooltip.body)
    local height = 23 + (titleHeight or 16) + (bodyHeight or #lines * 14)
    if showFlight then
        local flightHeight = Read(questTooltip.flight.GetStringHeight, questTooltip.flight)
        height = height + separatorHeight + 2 * separatorGap + (flightHeight or #flightLines * 14)
    end
    questTooltip:SetHeight(height)

end

-- Use native title and objective results; absent data simply contributes no objective line.
local function ShowQuestTooltip(marker)
    local quest = marker.quest
    if not session or not session.active or not session.overlayEnabled or not marker.hover
        or not quest or InCombatLockdown() or Public(marker:IsVisible()) ~= true then return end
    ClearQuestTooltip("cleared before new hover")

    local lines, displayTitle = {}, nil
    if session.options.questTooltips then
        local q = C_QuestLog
        local title = Read(q.GetTitleForQuestID, quest.id)
        local level = Read(q.GetQuestDifficultyLevel, quest.id)
        local tag = Read(q.GetQuestTagInfo, quest.id)
        local category = Field(tag, "tagName")
        local objectives = Read(q.GetQuestObjectives, quest.id)
        local hasTitle, hasCategory = type(title) == "string" and title ~= "", type(category) == "string" and category:find("%S") ~= nil
        displayTitle = hasTitle and title or "Quest " .. quest.id
        if ID(level) then displayTitle = ("[%d] %s"):format(level, displayTitle) end

        local state = QuestStyle(quest)
        if hasCategory then lines[#lines + 1] = "|cffb8acd1" .. category .. "|r" end
        lines[#lines + 1] = (quest.ready == true and "|cffe6d29a" or "|cffbfc7db") .. state .. "|r"

        for i = 1, Count(type(objectives) == "table" and #objectives or nil, 32) do
            local objective = Public(objectives[i])
            local description = Field(objective, "text")
            if type(description) == "string" and description ~= "" then
                local fulfilled, required = Field(objective, "numFulfilled"), Field(objective, "numRequired")
                if type(fulfilled) == "number" and type(required) == "number" and required > 0 then
                    local progress = Label(fulfilled) .. "/" .. Label(required)
                    if not description:gsub("%s", ""):find(progress, 1, true) then
                        description = description .. " (" .. progress .. ")"
                    end
                end
                local finished = Field(objective, "finished")
                if finished == true then

                    description = "|cff87d9a1- " .. description .. "|r"
                else


                    description = "- " .. description
                end
                lines[#lines + 1] = description
            end
        end
    end
    local map = Read(GetTaxiMapID)
    local count = Read(NumTaxiNodes)
    if marker.openNumber ~= session.opens or marker.map ~= map then

        nativePreview = nil
        HideLegend("native taxi identity changed")
        HideArtwork("native taxi identity changed")
        return
    end
    local proximity = marker.proximity
    local flightLines = {}
    if proximity and count == marker.proximitySlotCount then
        if session.options.questTooltips and session.options.nearestFlight then AppendFlightMasters(flightLines, proximity) end
        if session.options.questDirection or session.options.questTravel then
            ShowGuidance(marker, proximity.current and proximity.current.node)
        end
        if session.options.questTravel then
            local _, invalidSession = ShowTravelRoute(marker, proximity)
            if invalidSession then
                nativePreview = nil
                HideLegend()
                HideArtwork()
                return
            end
        end
    end
    if displayTitle then LayoutQuestTooltip(marker, displayTitle, lines, flightLines) end
    tooltipOwner = marker

end

-- Hide owned markers immediately when the sample or its native session ends.
local function HideOverlay(reason)
    ClearQuestTooltip(reason)
    HideLegend(reason)
    for _, marker in ipairs(markerPool) do
        marker.hover, marker.click, marker.quest, marker.proximity = nil, nil, nil, nil
        marker:Hide()
    end
    if session then
        session.overlayMap, session.overlaySlotCount, session.overlayFrame = nil, nil, nil
    end
end

local function Marker(index, taxiFrame)
    local marker = markerPool[index]
    if not marker then
        marker = CreateFrame("Button", nil, taxiFrame)
        marker.poolIndex = index
        marker:EnableMouse(false)
        marker:EnableMouseWheel(false)
        marker:RegisterForClicks("LeftButtonUp")
        marker:SetScript("OnClick", OnQuestClick)
        marker.ring = marker:CreateTexture(nil, "BACKGROUND")
        marker.icon = marker:CreateTexture(nil, "ARTWORK")
        marker.fallback = marker:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        marker.fallbackFont, marker.fallbackSize, marker.fallbackFlags = Read(marker.fallback.GetFont, marker.fallback)
        marker.ring:SetPoint("CENTER")
        marker.icon:SetPoint("CENTER")
        marker.fallback:SetPoint("CENTER")
        marker:SetScript("OnEnter", ShowQuestTooltip)
        marker:SetScript("OnLeave", function(self)
            if tooltipOwner == self then ClearQuestTooltip("cleared on mouse leave") end
        end)
        marker:SetScript("OnHide", function(self)
            if tooltipOwner == self then ClearQuestTooltip("cleared on marker hide") end
        end)
        markerPool[index] = marker
    end
    return marker
end

-- Match the default ordinary POI layers and use the exact available atlas dimensions.
local function ApplyArtwork(marker, quest, atlasSizes, markerSize)
    local _, icon, fallback = QuestStyle(quest)
    local ring = quest.tracked and "UI-QuestPoi-QuestNumber-SuperTracked" or "UI-QuestPoi-QuestNumber"
    local function Atlas(texture, name, minimumAtlasSize)
        texture:Hide()
        if not name then return false end
        local info = atlasSizes[name]
        if info == nil then
            local api = _G.C_Texture
            info = Read(api and api.GetAtlasInfo, name) or false
            atlasSizes[name] = info
        end
        local w, h = Field(info, "width"), Field(info, "height")
        if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then

            return false
        end
        local scale = markerSize / math.max(minimumAtlasSize, w, h)
        texture:SetAtlas(name, false)
        texture:SetSize(w * scale, h * scale)
        texture:Show()
        return true
    end
    local hasRing = Atlas(marker.ring, ring, 0) == true
    local hasIcon = Atlas(marker.icon, icon, referenceMarkerSize) == true and hasRing
    if not hasIcon then marker.icon:Hide() end
    if marker.fallbackFont and type(marker.fallbackSize) == "number" then
        marker.fallback:SetFont(marker.fallbackFont, marker.fallbackSize * markerSize / referenceMarkerSize,
            marker.fallbackFlags)
    end
    marker.fallback:SetText(fallback)
    if quest.tracked then marker.fallback:SetTextColor(1, 0.95, 0.21)
    else marker.fallback:SetTextColor(0.95, 0.67, 0.41) end
    marker.fallback:SetShown(not hasIcon)
end

-- Share the same measured input region for hover and left-click.
local function ConfigureHover(marker)
    marker:EnableMouse(false)
    marker.hover, marker.click = false, false
    local options = session.options
    if not (options.questInteraction or options.questTooltips or options.questDirection or options.questTravel)
        or not marker.SetMouseMotionEnabled or not marker.SetMouseClickEnabled
        or not marker.IsMouseMotionEnabled or not marker.IsMouseClickEnabled then return end
    Read(marker.SetMouseClickEnabled, marker, false)
    Read(marker.SetMouseMotionEnabled, marker, true)
    if Read(marker.IsMouseMotionEnabled, marker) ~= true or Read(marker.IsMouseClickEnabled, marker) ~= false then
        marker:EnableMouse(false)
        return
    end
    marker.hover = true
    if options.questInteraction and type(C_QuestLog.GetQuestWatchType) == "function"
        and type(C_QuestLog.IsQuestDisabledForSession) == "function" and type(C_SuperTrack.GetSuperTrackedQuestID) == "function" then
        Read(marker.SetMouseClickEnabled, marker, true)
        marker.click = Read(marker.IsMouseClickEnabled, marker) == true
        if not marker.click then
            marker:EnableMouse(false)
            marker.hover = false
        end
    end
end

-- Use screen-scaled bounds and account for native hit insets when checking input.
local function ScreenRect(region, useInsets)
    local x, y, w, h = Read(region.GetRect, region)
    local scale = Read(region.GetEffectiveScale, region)
    if type(x) ~= "number" or type(y) ~= "number" or type(w) ~= "number" or type(h) ~= "number"
        or type(scale) ~= "number" or scale <= 0 or w <= 0 or h <= 0 then return end
    local left, right, top, bottom = 0, 0, 0, 0
    if useInsets then
        left, right, top, bottom = Read(region.GetHitRectInsets, region)
        if type(left) ~= "number" or type(right) ~= "number" or type(top) ~= "number"
            or type(bottom) ~= "number" then return end
    end
    if left + right >= w or top + bottom >= h then return end
    return { (x + left) * scale, (y + bottom) * scale, (x + w - right) * scale, (y + h - top) * scale }
end

local function Traffic(taxiFrame, count)
    local hits, unknown, revealedLater = {}, 0, 0
    local lowest, levelsKnown = nil, true
    local level = Read(taxiFrame.GetFrameLevel, taxiFrame)
    if type(level) ~= "number" then return hits, count, nil, 0 end
    for i = 1, count do
        local button = Public(_G["TaxiButton" .. i])
        local visible = button and Public(button:IsVisible())
        local kind
        if visible == false then kind = Read(TaxiNodeGetType, i) end
        -- Native route hover can expose DISTANT controls without firing a taxi event.
        if (visible == true or kind == "DISTANT") and Public(button:GetID()) == i then
            local buttonLevel = Read(button.GetFrameLevel, button)
            if type(buttonLevel) == "number" then
                level = math.max(level, buttonLevel)
                lowest = lowest and math.min(lowest, buttonLevel) or buttonLevel
            else
                levelsKnown = false
            end
            local rect = ScreenRect(button, true)
            if rect then
                hits[#hits + 1] = { slot = i, rect = rect }
                if not visible then revealedLater = revealedLater + 1 end
            else
                unknown = unknown + 1
            end
        elseif visible ~= false or kind == nil or kind == "DISTANT" then
            unknown = unknown + 1
        end
    end
    return hits, unknown, level + 1, revealedLater, levelsKnown and unknown == 0 and lowest or nil
end

-- Use a monotonic clock for the absolute readiness deadline.
local function ArtworkTime()
    local now = type(GetTimePreciseSec) == "function" and Public(GetTimePreciseSec())
    return type(now) == "number" and now or nil
end

local function HideZoneNames()
    for _, label in ipairs(zoneLabels) do label:Hide() end
end

-- Invalidate the current job before cancelling its timer or clearing owned regions.
HideArtwork = function()
    HideZoneNames()
    local job = artworkJob
    artworkJob = nil
    if job and job.timer then job.timer:Cancel() end
    for _, tile in ipairs(artworkTiles) do tile:Hide() end
end

-- Require the qualified stock TaxiFrame geometry and layer ordering.
local function ArtworkContext()
    if not session or not session.artworkEnabled or not session.overlayEnabled or not session.active
        or session.system ~= 1 or InCombatLockdown() then return nil, "no eligible overlay session" end
    local taxi = Public(_G.TaxiFrame)
    local inset = taxi and Public(taxi.InsetBg)
    local route = Public(_G.TaxiRouteMap)
    local modern = Public(_G.FlightMapFrame)
    if not inset or not route or Visible("TaxiFrame") ~= true
        or (modern and Visible("FlightMapFrame") ~= false) or Public(inset:IsVisible()) ~= true
        or Public(inset:GetParent()) ~= taxi or Public(route:GetParent()) ~= taxi then
        return nil, "native artwork or route canvas could not be verified"
    end
    local map = Read(GetTaxiMapID)
    local mapping = artworkMaps[map]
    if not mapping then return nil, "unsupported native taxi map " .. Label(map) end
    local left, bottom, width, height = Read(inset.GetRect, inset)
    if type(left) ~= "number" or type(bottom) ~= "number" or type(width) ~= "number" or type(height) ~= "number"
        or not (math.abs(width - 580) <= 0.01 and math.abs(height - 580) <= 0.01)
        or Public(_G.TAXI_MAP_WIDTH) ~= 580 or Public(_G.TAXI_MAP_HEIGHT) ~= 580 then
        return nil, "native artwork dimensions or coordinate scale changed"
    end
    local rect = ScreenRect(inset)
    if not rect then return nil, "native artwork effective bounds unavailable" end
    local layer, sublevel = Read(inset.GetDrawLayer, inset)
    local level, routeLevel = Public(taxi:GetFrameLevel()), Public(route:GetFrameLevel())
    local strata = Public(taxi:GetFrameStrata())
    local count = Read(NumTaxiNodes)
    if layer ~= "BACKGROUND" or sublevel ~= 1 or type(level) ~= "number" or type(strata) ~= "string"
        or Public(route:GetFrameStrata()) ~= strata or type(routeLevel) ~= "number" or routeLevel <= level
        or not ID(count) or count > maxSlots then return nil, "native draw layer or frame levels could not be verified" end
    local _, unknown, _, _, lowest = Traffic(taxi, count)
    if unknown ~= 0 or not lowest or lowest <= level then return nil, "native button layer could not be verified" end
    for _, peer in pairs({ guidance = guidanceFrame, legend = legend }) do
        if Public(peer:IsVisible()) == true then
            local peerLevel = Public(peer:GetFrameLevel())
            if Public(peer:GetFrameStrata()) ~= strata or type(peerLevel) ~= "number" or peerLevel < level then
                return nil, "probe guidance or legend layer changed"
            end
        end
    end
    local cyan = Public(_G.OdysseusRouteLineContainer)
    if cyan and Public(cyan:IsVisible()) == true then
        local cyanLevel = Public(cyan:GetFrameLevel())
        if Public(cyan:GetFrameStrata()) ~= strata or type(cyanLevel) ~= "number" or cyanLevel <= level then
            return nil, "active OUS route layer could not be verified"
        end
    end
    local sourceArt = Read(C_Map.GetMapArtID, mapping.source)
    local targetArt = Read(C_Map.GetMapArtID, map)
    return { taxi = taxi, inset = inset, route = route, map = map, mapping = mapping, open = session.opens,
        left = left, bottom = bottom, width = width, height = height, level = level, routeLevel = routeLevel,
        lowest = lowest, strata = strata, sourceArt = sourceArt, targetArt = targetArt, rect = rect }
end

-- Inventory the World Map file IDs in Blizzard's row-major order.
local function ArtworkInventory(map)
    local layers = Read(C_Map.GetMapArtLayers, map)
    if type(layers) ~= "table" or #layers == 0 or #layers > 8 then return end
    local selected

    for index = 1, #layers do
        local layer = Public(layers[index])
        local w, h = Field(layer, "layerWidth"), Field(layer, "layerHeight")
        local tw, th = Field(layer, "tileWidth"), Field(layer, "tileHeight")
        local files = Read(C_Map.GetMapArtLayerTextures, map, index)

        if ID(w) and ID(h) and ID(tw) and ID(th) and math.max(w, h, tw, th) <= 16384 then
            local cols, rows = math.ceil(w / tw), math.ceil(h / th)
            local expected = cols * rows

            local valid = type(files) == "table" and #files == expected and expected <= 128
            if type(files) == "table" then
                for i = 1, math.min(#files, 128) do
                    local file = Public(files[i])

                    if not ID(file) then valid = false end
                end
            end
            if valid and not selected then
                selected = { index = index, width = w, height = h, tileW = tw, tileH = th,
                    cols = cols, expected = expected, files = files }
            end
        end
    end
    return selected
end

-- Intersect each transformed tile with the taxi artwork and crop its UVs to the same intersection.
local function PlaceArtworkTile(context, layer, index, assigned)
    local map = context.mapping
    local px = ((index - 1) % layer.cols) * layer.tileW
    local py = math.floor((index - 1) / layer.cols) * layer.tileH
    local x0, y0 = map.ox + map.sx * px / layer.width, map.oy + map.sy * py / layer.height
    local x1 = map.ox + map.sx * math.min(layer.width, px + layer.tileW) / layer.width
    local y1 = map.oy + map.sy * math.min(layer.height, py + layer.tileH) / layer.height
    local left, right = math.max(0, x0), math.min(1, x1)
    local top, bottom = math.max(0, y0), math.min(1, y1)
    if left >= right or top >= bottom then return end
    local tile = artworkTiles[assigned + 1]
    if not tile then
        tile = context.taxi:CreateTexture(nil, "BACKGROUND", nil, 2)
        artworkTiles[assigned + 1] = tile
    end
    tile:SetAlpha(0)
    local file = Public(layer.files[index])
    tile:SetTexture(file, nil, nil, "TRILINEAR")
    tile:ClearAllPoints()
    tile:SetPoint("TOPLEFT", context.inset, "TOPLEFT", left * context.width, -top * context.height)
    tile:SetSize((right - left) * context.width, (bottom - top) * context.height)
    local fullW, fullH = map.sx * layer.tileW / layer.width, map.sy * layer.tileH / layer.height
    tile:SetTexCoord(math.max(0, (left - x0) / fullW), math.min(1, (right - x0) / fullW),
        math.max(0, (top - y0) / fullH), math.min(1, (bottom - y0) / fullH))
    tile:Show()
    return { file = file, left = left, right = right, top = top, bottom = bottom }
end

local function SameArtworkContext(a, b)
    return a and b and a.taxi == b.taxi and a.inset == b.inset and a.route == b.route and a.map == b.map
        and a.open == b.open and a.width == b.width and a.height == b.height and a.strata == b.strata
        and a.sourceArt == b.sourceArt and a.targetArt == b.targetArt
end

-- Draw sublevels are only comparable when the stock and owned textures have the same frame owner.
local function ArtworkTileLayer(tile, context)
    local layer, sublevel = Read(tile.GetDrawLayer, tile)
    return Read(tile.GetParent, tile) == context.taxi
        and layer == "BACKGROUND" and sublevel == 2
end

local function ArtworkLayersMatch(job, context)
    for i = 1, #job.tiles do
        if not ArtworkTileLayer(artworkTiles[i], context) then return false end
    end
    return true
end

local function ArtworkIntersection(a, b)
    if not a or not b then return end
    local left, bottom = math.max(a[1], b[1]), math.max(a[2], b[2])
    local right, top = math.min(a[3], b[3]), math.min(a[4], b[4])
    if left < right and bottom < top then return { left, bottom, right, top } end
end

-- Validate the actual bounds because directly parented tiles have no separate clipping container.
local function ArtworkTileBoundsMatch(tile, placement, clip)
    local bounds = ScreenRect(tile)
    if not ArtworkIntersection(bounds, clip) then return false end
    local w, h = clip[3] - clip[1], clip[4] - clip[2]
    return math.abs(bounds[1] - (clip[1] + w * placement.left)) <= 0.02
        and math.abs(bounds[2] - (clip[4] - h * placement.bottom)) <= 0.02
        and math.abs(bounds[3] - (clip[1] + w * placement.right)) <= 0.02
        and math.abs(bounds[4] - (clip[4] - h * placement.top)) <= 0.02
end

local readinessOffsets = { 0, 0.05, 0.10, 0.15, 0.20, 0.25, 0.50, 0.75 }

-- Keep absolute checkpoints within the accepted 750 ms window.
local function CheckArtwork(job, attempt)
    if artworkJob ~= job or session ~= job.session then return end
    local now = ArtworkTime()
    if attempt == 1 then job.initial = now end
    if not now or now - job.initial > 0.75 then HideArtwork(); return end
    local current = ArtworkContext()
    if not SameArtworkContext(current, job.context) or not ArtworkLayersMatch(job, current) then
        HideArtwork()
        return
    end
    local ready = true
    for i, placement in ipairs(job.tiles) do
        local tile = artworkTiles[i]
        if Read(tile.GetTextureFileID, tile) ~= placement.file or Read(tile.IsObjectLoaded, tile) ~= true
            or not ArtworkTileBoundsMatch(tile, placement, current.rect) then ready = false; break end
    end
    now = ArtworkTime()
    if not now or now - job.initial > 0.75 then HideArtwork(); return end
    if ready then
        for i = 1, #job.tiles do artworkTiles[i]:SetAlpha(1) end
        job.ready = true
        if session.zoneNamesEnabled then UpdateZoneNames() end
        return
    end
    local elapsed = now - job.initial
    local nextAttempt = attempt + 1
    while readinessOffsets[nextAttempt] and readinessOffsets[nextAttempt] <= elapsed do
        nextAttempt = nextAttempt + 1
    end
    local offset = readinessOffsets[nextAttempt]
    if not offset then HideArtwork(); return end
    job.timer = C_Timer.NewTimer(offset - elapsed, function()
        job.timer = nil
        CheckArtwork(job, nextAttempt)
    end)
end

-- Qualify live ownership and the complete source layout before assigning any tiles.
local function UpdateArtwork()
    if not session.artworkEnabled then return end
    local context = ArtworkContext()
    if session.artworkAttempted then
        if artworkJob and (not SameArtworkContext(context, artworkJob.context)
            or not ArtworkLayersMatch(artworkJob, context)) then HideArtwork() end
        return
    end
    session.artworkAttempted = true
    HideArtwork()
    if not context then return end
    local map = context.mapping
    if context.sourceArt ~= map.sourceArt or context.targetArt ~= map.targetArt then return end
    local layout = ArtworkInventory(map.source)
    if not layout then return end
    for _, tile in ipairs(artworkTiles) do
        if not ArtworkTileLayer(tile, context) then return end
    end
    local tiles = {}
    for i = 1, layout.expected do
        local placement = PlaceArtworkTile(context, layout, i, #tiles)
        if placement then tiles[#tiles + 1] = placement end
    end
    if #tiles == 0 then return end
    artworkJob = { context = context, tiles = tiles, session = session }
    CheckArtwork(artworkJob, 1)
end

local function OverlappingSlots(rect, hits)
    if not rect then return end
    local slots = {}
    for _, hit in ipairs(hits) do
        local other = hit.rect
        if rect[1] <= other[3] and rect[3] >= other[1] and rect[2] <= other[4] and rect[4] >= other[2] then
            slots[#slots + 1] = hit.slot
        end
    end
    return slots
end

-- Follow Blizzard's zone rectangle centers, with stricter direct-child qualification for permanent text.
local function NativeZonePositions(source)
    local zoneType = Field(Field(Public(Enum), "UIMapType"), "Zone")
    if not ID(zoneType) then return nil, 0 end
    local children = Read(C_Map.GetMapChildrenInfo, source, zoneType, false)
    if type(children) ~= "table" or #children > 128 then return nil, 0 end
    local positions, seen = {}, {}
    for i = 1, #children do
        local child = Public(children[i])
        local id, name = Field(child, "mapID"), Field(child, "name")
        if ID(id) and Field(child, "parentMapID") == source and Field(child, "mapType") == zoneType
            and type(name) == "string" and name:find("%S") and not name:find("[%c|]") and not seen[id] then
            seen[id] = true
            local l, r, t, b = Read(C_Map.GetMapRectOnMap, id, source)

            if Point(l, t) and Point(r, b) and l < r and t < b then
                positions[#positions + 1] = { id = id, name = name, x = (l + r) / 2, y = (t + b) / 2,
                    left = l, right = r, top = t, bottom = b }
            end
        end
    end
    table.sort(positions, function(a, b) return a.id < b.id end)
    return positions
end

-- Use a separate layer above both background textures and avoid sharing ARTWORK with guidance lines.
local function ZoneLabel(taxi, index)
    local drawLayer = "BORDER"
    local label = zoneLabels[index]
    if not label then
        label = Read(taxi.CreateFontString, taxi, nil, drawLayer, "GameFontHighlightSmall")
        if not label then return nil, "CreateFontString did not yield a region" end
        label:Hide()
        zoneLabels[index] = label
    end
    local configured = zoneLabelConfigured[index]
    local inherited, assigned
    if not configured then
        inherited = Read(label.GetFont, label)
        if type(inherited) == "string" and inherited ~= "" then
            assigned = Read(label.SetFont, label, inherited, 10, "OUTLINE")
        end

        Read(label.SetDrawLayer, label, drawLayer)
    end
    local layer = Read(label.GetDrawLayer, label)
    local asset, size, flags = Read(label.GetFont, label)
    local parent = Read(label.GetParent, label)
    local failure
    if not configured and (type(inherited) ~= "string" or inherited == "") then failure = "inherited font path unavailable"
    elseif not configured and type(label.SetFont) ~= "function" then failure = "FontString SetFont unavailable"
    elseif not configured and assigned ~= true then failure = "font assignment did not report success"
    elseif type(asset) ~= "string" or asset == "" then failure = "font path unavailable"
    elseif size ~= 10 then failure = "font size differs from 10"
    elseif flags ~= "OUTLINE" then failure = "font flags differ from OUTLINE"
    elseif parent ~= taxi then failure = "FontString parent is not TaxiFrame"
    elseif layer ~= drawLayer then failure = "FontString draw layer differs from " .. drawLayer end
    if failure then
        zoneLabelConfigured[index] = nil
        label:Hide()
        return nil, failure
    end
    if not configured then
        label:SetWordWrap(false)
        label:SetNonSpaceWrap(false)
        label:SetJustifyH("CENTER")
        label:SetTextColor(0.94, 0.88, 0.72)
        zoneLabelConfigured[index] = true
    end
    return label
end

-- Measure once at the native center so every candidate uses the same glyph extent and outline.
local function MeasureZoneName(context, zone, label)
    local map = context.mapping
    local x, y = map.ox + map.sx * zone.x, map.oy + map.sy * zone.y
    local dx, dy = context.width * x, context.height * y

    label:SetAlpha(0)
    label:SetText(zone.name)
    label:ClearAllPoints()
    label:SetPoint("CENTER", context.inset, "TOPLEFT", dx, -dy)
    label:Show()
    local width = Read(label.GetUnboundedStringWidth, label)
    local height = Read(label.GetStringHeight, label)
    local bounds = ScreenRect(label)
    local scale = Read(label.GetEffectiveScale, label)

    if not bounds or type(width) ~= "number" or type(height) ~= "number" or width <= 0 or height <= 0
        or type(scale) ~= "number" or scale <= 0 then return nil, "text bounds unavailable" end
    -- Include the measured glyph extent and outline if either extends beyond the layout rectangle.
    local padX = math.max(0, width * scale - (bounds[3] - bounds[1])) / 2 + scale
    local padY = math.max(0, height * scale - (bounds[4] - bounds[2])) / 2 + scale
    bounds = { bounds[1] - padX, bounds[2] - padY, bounds[3] + padX, bounds[4] + padY }

    return { slot = zone.id, name = zone.name, label = label, x = dx, y = dy,
        center = { rect = bounds, x = 0, y = 0, distance = 0 }, scale = scale,
        zoneRect = { context.width * (map.ox + map.sx * zone.left),
            context.height * (map.oy + map.sy * zone.top), context.width * (map.ox + map.sx * zone.right),
            context.height * (map.oy + map.sy * zone.bottom) } }
end

local zoneSpacing, zoneMaxDisplacement = 4, 24
local zoneRepairBlockers, zoneRepairCandidates = 4, 8

local function ZoneBoundaryReason(bounds, clip, occupied)
    if bounds[1] < clip[1] or bounds[2] < clip[2] or bounds[3] > clip[3] or bounds[4] > clip[4] then
        return "text clips the covered artwork"
    end
    if #OverlappingSlots(bounds, occupied.legend) > 0 then return "overlap with legend" end
end

-- Try the native center first, then prefer in-zone anchors, fewer icons and shorter moves.
local function ZoneCandidates(item, clip, occupied)
    if item.candidates then return item.candidates end
    local candidates, bounds, zone = {}, item.center.rect, item.zoneRect
    local atCenter = not ZoneBoundaryReason(bounds, clip, occupied)
    for y = -zoneMaxDisplacement, zoneMaxDisplacement, zoneSpacing do
        for x = -zoneMaxDisplacement, zoneMaxDisplacement, zoneSpacing do
            local distance = x * x + y * y
            if distance > 0 and distance <= zoneMaxDisplacement * zoneMaxDisplacement then
                -- Anchor Y increases down, while measured screen Y increases up.
                local sx, sy = x * item.scale, -y * item.scale
                local moved = { bounds[1] + sx, bounds[2] + sy, bounds[3] + sx, bounds[4] + sy }
                if not ZoneBoundaryReason(moved, clip, occupied) then
                    local ax, ay = item.x + x, item.y + y
                    local inside = ax >= zone[1] and ax <= zone[3] and ay >= zone[2] and ay <= zone[4]
                    local icons = #OverlappingSlots(moved, occupied.taxi) + #OverlappingSlots(moved, occupied.quests)
                    candidates[#candidates + 1] = { rect = moved, x = x, y = y, distance = distance,
                        inside = inside, icons = icons }
                end
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.inside ~= b.inside then return a.inside end
        if a.icons ~= b.icons then return a.icons < b.icons end
        if a.distance ~= b.distance then return a.distance < b.distance end
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    if atCenter then table.insert(candidates, 1, item.center) end
    item.candidates = candidates
    return candidates
end

-- Include edge contact and optionally substitute one accepted label during repair.
local function ZoneRectsOverlap(a, b)
    return a[1] <= b[3] and a[3] >= b[1] and a[2] <= b[4] and a[4] >= b[2]
end

local function ZoneFits(candidate, names, ignore, replacement)
    local rect = candidate.rect
    if replacement and ZoneRectsOverlap(rect, replacement.rect) then return false end
    for _, name in ipairs(names) do
        if name ~= ignore and ZoneRectsOverlap(rect, name.rect) then return false end
    end
    return true
end

-- Repair only a center conflict, and only commit a move that makes room for both labels.
local function RepairZoneName(item, candidates, clip, occupied, names)
    local tried = 0
    for _, blocker in ipairs(names) do
        if not blocker.repairedFor and ZoneRectsOverlap(item.center.rect, blocker.rect) then
            if tried == zoneRepairBlockers then return end
            tried = tried + 1
            local attempts = 0
            for _, candidate in ipairs(candidates) do
                if ZoneFits(candidate, names, blocker) then
                    attempts = attempts + 1
                    for _, alternate in ipairs(ZoneCandidates(blocker, clip, occupied)) do
                        if ZoneFits(alternate, names, blocker, candidate) then
                            blocker.placement, blocker.rect, blocker.repairedFor = alternate, alternate.rect, item.slot
                            return candidate
                        end
                    end
                    if attempts == zoneRepairCandidates then break end
                end
            end
        end
    end
end

-- Preserve accepted placements unless a bounded repair makes another label displayable.
local function PlaceZoneName(item, clip, occupied, names)
    local centerReason = ZoneBoundaryReason(item.center.rect, clip, occupied)
    item.conflicts = OverlappingSlots(item.center.rect, names)
    if not centerReason and #item.conflicts == 0 then
        item.placement, item.rect = item.center, item.center.rect
        return
    end
    local candidates = ZoneCandidates(item, clip, occupied)
    local placement
    for _, candidate in ipairs(candidates) do
        if ZoneFits(candidate, names) then placement = candidate; break end
    end
    placement = placement or RepairZoneName(item, candidates, clip, occupied, names)
    if placement then
        item.placement, item.rect = placement, placement.rect
        return
    end
    local reason = centerReason or ("label overlap with zone map IDs " .. table.concat(item.conflicts, ", "))
    return reason .. "; no acceptable position within " .. zoneMaxDisplacement .. " UI units"
end

-- Publish only final anchors and overlap evidence, including labels moved by the repair pass.
local function ShowZoneName(context, item, occupied)
    local placement = item.placement
    local x, y = item.x + placement.x, item.y + placement.y
    if placement.distance > 0 then
        item.label:ClearAllPoints()
        item.label:SetPoint("CENTER", context.inset, "TOPLEFT", x, -y)
    end
    item.label:SetAlpha(1)
end

-- Only qualified enhanced artwork enables permanent zone names, independently of the preference.
UpdateZoneNames = function()
    if not session.zoneNamesEnabled then return end

    local job = artworkJob
    local context = job and job.ready and ArtworkContext()
    if not context or not SameArtworkContext(context, job.context) or not ArtworkLayersMatch(job, context) then
        HideZoneNames("waiting for qualified enhanced artwork")
        return
    end
    local map, rect = context.mapping, context.rect
    local w, h = rect[3] - rect[1], rect[4] - rect[2]
    local clip = ArtworkIntersection(rect, { rect[1] + w * map.ox, rect[4] - h * (map.oy + map.sy),
        rect[1] + w * (map.ox + map.sx), rect[4] - h * map.oy })

    if not clip then HideZoneNames("qualified artwork coverage unavailable"); return end

    local zones = NativeZonePositions(map.source)
    if not zones then HideZoneNames("native zone catalog unavailable or exceeds bound"); return end
    local occupied = { taxi = {}, quests = {}, legend = {} }
    local slots = Read(NumTaxiNodes)
    if ID(slots) and slots <= maxSlots then
        occupied.taxi = Traffic(context.taxi, slots)
    end
    for _, marker in ipairs(markerPool) do
        if marker.quest and Public(marker:IsVisible()) == true then
            local bounds = ScreenRect(marker)
            if bounds then
                occupied.quests[#occupied.quests + 1] = { slot = marker.quest.id, rect = bounds }
            end
        end
    end
    if legend and Public(legend:IsVisible()) == true then
        local bounds = ScreenRect(legend)
        if not bounds then HideZoneNames("legend geometry unavailable"); return end
        occupied.legend[1] = { slot = "legend", rect = bounds }
    end
    local names = {}
    local qualificationFailure

    for _, zone in ipairs(zones) do
        local used = #names + 1
        local label
        if not qualificationFailure then label, qualificationFailure = ZoneLabel(context.taxi, used) end
        local why = qualificationFailure
        local item
        if label then item, why = MeasureZoneName(context, zone, label) end
        if item then why = PlaceZoneName(item, clip, occupied, names) end
        if why then
            if label then label:Hide() end

        else
            names[#names + 1] = item
        end
    end
    for _, item in ipairs(names) do
        ShowZoneName(context, item)
    end
    for i = #names + 1, #zoneLabels do zoneLabels[i]:Hide() end

end

-- Show the cyan legend entry only when shared FlightRouting is available.
local function CyanRouteAvailable()
    if type(OUS.FindShortestRoute) ~= "function" or type(OUS.SetFlightRoutingSuppressedHover) ~= "function"
        or not Public(_G.OdysseusRouteLineContainer) then return false end
    local _, loaded = Read(C_AddOns and C_AddOns.IsAddOnLoaded, addonName)
    return loaded == true
end

local function CreateLegend(frame)
    legend = CreateFrame("Frame", nil, frame)
    legend:EnableMouse(false)
    legend:EnableMouseWheel(false)
    legend:Hide()
    -- Keep both legend surfaces above the optional base artwork at the same frame level.
    local border = legend:CreateTexture(nil, "BORDER", nil, -1)
    border:SetAllPoints()
    border:SetColorTexture(unpack(midnightBorder))
    local background = legend:CreateTexture(nil, "BORDER")
    background:SetPoint("TOPLEFT", 1, -1)
    background:SetPoint("BOTTOMRIGHT", -1, 1)
    background:SetColorTexture(unpack(midnightBackground))
    legend.rows = {}
    for _, key in ipairs({ "flight", "direction", "travel", "landing" }) do
        local style = lineStyles[key]
        local line = legend:CreateTexture(nil, "ARTWORK")
        line:SetColorTexture(unpack(style.color))
        line:SetSize(22, style.thickness)
        local text = legend:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetText(style.text)
        text:SetTextColor(0.91, 0.91, 0.95)
        legend.rows[#legend.rows + 1] = { line = line, text = text, style = style }
    end
end

-- Try the bottom-left first, then other lower-artwork positions clear of markers and taxi controls.
local function LegendAnchor(rect, scale, width, height, occupied)
    local artWidth, artHeight = (rect[3] - rect[1]) / scale, (rect[4] - rect[2]) / scale
    local inset = 8
    local freeWidth = artWidth - width - 2 * inset
    if freeWidth < 0 or height + 2 * inset > artHeight then return end
    for _, y in ipairs({ inset, inset + height + 4 }) do
        if y + height + inset <= artHeight and y + height <= artHeight / 3 then
            for _, fraction in ipairs({ 0, 0.5, 1 }) do
                local x = inset + fraction * freeWidth
                local left, bottom = rect[1] + x * scale, rect[2] + y * scale
                local candidate = { left, bottom, left + width * scale, bottom + height * scale }
                if #OverlappingSlots(candidate, occupied) == 0 then return x, y end
            end
        end
    end
end

local function LegendContext()
    local frame = Public(_G.TaxiFrame)
    local art = frame and Public(frame.InsetBg)
    local count = session.overlaySlotCount
    if not session.legendEnabled or not session.overlayEnabled or not session.active or session.system ~= 1 or InCombatLockdown()
        or not art or frame ~= session.overlayFrame or not ID(count) or Visible("TaxiFrame") ~= true
        or Visible("FlightMapFrame") == true
        or Read(GetTaxiMapID) ~= session.overlayMap
        or Read(NumTaxiNodes) ~= count then return end
    return frame, art
end

-- Build at refresh or settings boundaries so individual hover transitions cannot move the legend.
local function UpdateLegend(hits, unknown, lowest, markers)

    local frame, art = LegendContext()
    if not frame then
        HideLegend(session.legendEnabled and "no valid scanned taxi overlay" or "disabled")
        return
    end
    local rect = ScreenRect(art)
    local scale = Read(frame.GetEffectiveScale, frame)
    local strata = Read(frame.GetFrameStrata, frame)
    local routeMap = Public(_G.TaxiRouteMap)
    local routeLevel = routeMap and Public(routeMap:GetFrameLevel())
    local level = Public(frame:GetFrameLevel())
    if not rect or type(scale) ~= "number" or scale <= 0 or type(strata) ~= "string" or unknown ~= 0
        or type(level) ~= "number" or type(lowest) ~= "number" or lowest <= level
        or type(routeLevel) ~= "number" or routeLevel <= level then
        HideLegend("safe map geometry or layering unavailable")
        return
    end
    -- Reserve original quest positions so a new marker layout never feeds back into the legend.
    local occupied = {}
    for _, hit in ipairs(hits) do occupied[#occupied + 1] = hit end
    for _, marker in ipairs(markers) do occupied[#occupied + 1] = marker end
    if not legend then CreateLegend(frame) end
    if Public(legend:GetParent()) ~= frame then HideLegend("native taxi frame changed"); return end
    legend:SetFrameStrata(strata)
    legend:SetFrameLevel(level)
    if Public(legend:GetFrameLevel()) ~= level then HideLegend("safe legend frame level unavailable"); return end
    local cyan = CyanRouteAvailable()
    local width, height = 0, 6

    for i, row in ipairs(legend.rows) do
        local show = (i == 1 and cyan) or (i == 2 and session.options.questMarkers and session.options.questDirection)
            or (i >= 3 and session.options.questMarkers and session.options.questTravel
                and (i == 3 or session.options.questLanding))
        row.line:SetShown(show)
        row.text:SetShown(show)
        if show then
            local textWidth = row.text:GetUnboundedStringWidth()
            local rowHeight = math.max(13, row.text:GetStringHeight() + 2)
            row.line:ClearAllPoints()
            row.line:SetPoint("LEFT", legend, "TOPLEFT", 8, -height - rowHeight / 2)
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", row.line, "RIGHT", 6, 0)
            width = math.max(width, 44 + math.ceil(textWidth))
            height = height + rowHeight

        end
    end
    if height == 6 then HideLegend(); return end
    height = height + 6
    local x, y = LegendAnchor(rect, scale, width, height, occupied)
    if not x then HideLegend("no free lower artwork position"); return end
    legend:ClearAllPoints()
    legend:SetSize(width, height)
    legend:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", x, y)
    legend:Show()

end

local function DescribeOverlap(slots)
    if not slots then return "unavailable" end
    if #slots == 0 then return "none detected" end
    return table.concat(slots, ", ")
end

-- Native quest reads can succeed with nil watch or super-track state.
local function ClickCall(callable, ...)
    if type(callable) ~= "function" then return false end
    local ok, value = pcall(callable, ...)
    if not ok or not Available(value) then return false end
    return true, value
end

local function QuestClickState(questID)
    local watchOK, watch = ClickCall(C_QuestLog.GetQuestWatchType, questID)
    local trackOK, tracked = ClickCall(C_SuperTrack.GetSuperTrackedQuestID)
    if not watchOK or not trackOK or (watch ~= nil and watch ~= 0 and watch ~= 1)
        or (tracked ~= nil and tracked ~= 0 and not ID(tracked)) then return end
    return { watch = watch, tracked = tracked }
end

-- Validate live identity and hit geometry again before any quest action.
local function ClickBlocker(marker)
    if InCombatLockdown() or not session.active or not session.overlayEnabled or not session.refreshArmed
        or Visible("TaxiFrame") ~= true then return "inactive taxi session or combat" end
    local quest = marker.quest
    if markerPool[marker.poolIndex] ~= marker or not quest or not ID(quest.id)
        or marker.openNumber ~= session.opens or Public(marker:IsVisible()) ~= true then return "stale marker" end
    if not marker.click then return "click disabled" end
    if Read(marker.IsMouseClickEnabled, marker) ~= true then
        return "click input state unavailable"
    end
    local map = Read(GetTaxiMapID)
    if not ID(map) or marker.map ~= map then return "taxi map changed" end
    if Read(C_QuestLog.IsOnQuest, quest.id) ~= true
        or Read(C_QuestLog.IsQuestTask, quest.id) ~= false
        or Read(C_QuestLog.IsWorldQuest, quest.id) ~= false
        or Read(C_QuestLog.IsQuestDisabledForSession, quest.id) ~= false then
        return "quest unavailable, restricted or no longer active"
    end
    local rows = Read(C_QuestLog.GetQuestsOnMap, map)
    local matched
    for i = 1, Count(type(rows) == "table" and #rows or nil, maxRows) do
        local poi = Public(rows[i])
        if Field(poi, "questID") == quest.id and Field(poi, "isQuestStart") == false
            and Field(poi, "isMapIndicatorQuest") == false
            and Field(poi, "x") == marker.rawX and Field(poi, "y") == marker.rawY then
            matched = true
            break
        end
    end
    if not matched then return "original native POI unavailable" end
    local count = Read(NumTaxiNodes)
    if not ID(count) or count > maxSlots then return "native taxi geometry unavailable" end
    local hits, unknown = Traffic(_G.TaxiFrame, count)
    local overlaps = OverlappingSlots(ScreenRect(marker, true), hits)
    if overlaps and #overlaps > 0 then return "native taxi button priority: " .. DescribeOverlap(overlaps) end
    if not overlaps or unknown > 0 then return "native hit geometry incomplete" end
end

-- Reproduce the verified native ordering without calling a stock POI mixin on a custom button.
local function RequestQuestAction(id, before, shift, chatLink)
    local owner = session
    if before.tracked == id then
        ClickCall(C_SuperTrack.ClearAllSuperTracked)
        return
    end
    if chatLink then
        local chat = _G.ChatFrameUtil
        local ok, inserted = ClickCall(chat and chat.TryInsertQuestLinkForQuestID, id)
        if not ok or inserted == true then return end
    end
    if shift and before.watch ~= nil then
        local util = _G.QuestUtil
        if Read(util and util.CanRemoveQuestWatch) == true then
            ClickCall(C_QuestLog.RemoveQuestWatch, id)
        end
        return
    end
    if type(C_SuperTrack.SetSuperTrackedQuestID) ~= "function" then

        return
    end
    if before.watch == nil then
        local ok, watched = ClickCall(C_QuestLog.AddQuestWatch, id)
        if not ok or type(watched) ~= "boolean" then return end
        if session ~= owner or not owner.active or not owner.overlayEnabled or InCombatLockdown() then

            return
        end
    end
    ClickCall(C_SuperTrack.SetSuperTrackedQuestID, id)
end

OnQuestClick = function(marker, button, down)
    if not session or not session.options.questInteraction or button ~= "LeftButton" or down
        or ClickBlocker(marker) then return end
    local shift = Read(IsShiftKeyDown)
    local alt = Read(IsAltKeyDown)
    local ctrl = Read(IsControlKeyDown)
    local bindingOK, chatLink = ClickCall(IsModifiedClick, "CHATLINK")
    if type(shift) ~= "boolean" or type(alt) ~= "boolean" or type(ctrl) ~= "boolean"
        or not bindingOK or (chatLink ~= nil and type(chatLink) ~= "boolean") or ((alt or ctrl) and not chatLink) then
        return
    end
    local id = marker.quest.id
    local before = QuestClickState(id)
    if not before then return end
    RequestQuestAction(id, before, shift, chatLink)
    QueueOverlayRefresh()
end

-- Project native 71309 taxi POIs in stable order and measure their unshifted footprints.
local function CollectMarkerPositions(quests, width, height, art, scale)
    local positions = {}
    table.sort(quests, function(a, b) return a.id < b.id end)
    local half = markerSizeRange.max * scale / 2
    for _, quest in ipairs(quests) do
        local seen = {}
        table.sort(quest.taxiPOIs, function(a, b)
            if a.x ~= b.x then return a.x < b.x end
            return a.y < b.y
        end)
        for _, poi in ipairs(quest.taxiPOIs) do
            local x = math.floor(poi.x * width + 0.5)
            local y = math.floor((1 - poi.y) * height + 0.5)
            local key = x * (height + 1) + y
            if not seen[key] then
                seen[key] = true
                local sx, sy = art[1] + x * scale, art[2] + y * scale
                positions[#positions + 1] = { quest = quest, poi = poi, x = x, y = y,
                    rect = { sx - half, sy - half, sx + half, sy + half } }
            end
        end
    end
    return positions
end

local markerOffsets
local markerSpacing = 2
local markerMaxDisplacement = markerSizeRange.max + 4
local markerClearance = 0.5

-- Apply the margin on one side of the comparison, including for previously placed markers.
local function MarkerOverlaps(bounds, rect, clearance)
    return bounds[1] - clearance <= rect[3] and bounds[3] + clearance >= rect[1]
        and bounds[2] - clearance <= rect[4] and bounds[4] + clearance >= rect[2]
end

-- Share the collision contract between padded predictions and exact measured hit rectangles.
local function MarkerFits(bounds, art, occupied, clearance)
    if not bounds or bounds[1] < art[1] or bounds[2] < art[2]
        or bounds[3] > art[3] or bounds[4] > art[4] then return false end
    for _, hit in ipairs(occupied) do
        if MarkerOverlaps(bounds, hit.rect, clearance) then return false end
    end
    return true
end

-- Try the east, southeast and south rays first. Taxi artwork Y increases north.
local function MarkerOffsets()
    if not markerOffsets then
        markerOffsets = {}
        for dy = -markerMaxDisplacement, markerMaxDisplacement, markerSpacing do
            for dx = -markerMaxDisplacement, markerMaxDisplacement, markerSpacing do
                local distance = dx * dx + dy * dy
                if distance > 0 and distance <= markerMaxDisplacement * markerMaxDisplacement then
                    local priority = 4
                    if dx > 0 and dy == 0 then priority = 1
                    elseif dx > 0 and dy == -dx then priority = 2
                    elseif dx == 0 and dy < 0 then priority = 3 end
                    markerOffsets[#markerOffsets + 1] = { x = dx, y = dy, distance = distance, priority = priority }
                end
            end
        end
        table.sort(markerOffsets, function(a, b)
            if a.priority ~= b.priority then return a.priority < b.priority end
            if a.distance ~= b.distance then return a.distance < b.distance end
            if a.y ~= b.y then return a.y < b.y end
            return a.x < b.x
        end)
    end
    return markerOffsets
end

-- Qualify the same maximum footprint at every size and recheck the rendered hit rectangle before enabling input.
local function PlaceQuestMarkers(positions, art, artRect, scale, occupied, markerSize)
    local clearance = markerClearance * scale
    local function Accept(marker, dx, dy)
        local rect, sx, sy = marker.rect, dx * scale, dy * scale
        local predicted = { rect[1] + sx, rect[2] + sy, rect[3] + sx, rect[4] + sy }
        if not MarkerFits(predicted, artRect, occupied, clearance) then return false end
        local frame = marker.frame
        frame:SetSize(markerSizeRange.max, markerSizeRange.max)
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", art, "BOTTOMLEFT", marker.x + dx, marker.y + dy)
        frame:Show()
        local measured = ScreenRect(frame, true)
        if not measured then frame:Hide(); return false end
        local reserved = { math.min(predicted[1], measured[1]), math.min(predicted[2], measured[2]),
            math.max(predicted[3], measured[3]), math.max(predicted[4], measured[4]) }
        if not MarkerFits(reserved, artRect, occupied, 0) then
            frame:Hide()
            return false
        end
        if markerSize ~= markerSizeRange.max then
            frame:SetSize(markerSize, markerSize)
            local rendered = ScreenRect(frame, true)
            if not rendered or rendered[1] < reserved[1] or rendered[2] < reserved[2]
                or rendered[3] > reserved[3] or rendered[4] > reserved[4] then
                frame:Hide()
                return false
            end
        end
        marker.accepted = true
        occupied[#occupied + 1] = { rect = reserved }
        return true
    end
    for _, marker in ipairs(positions) do
        Accept(marker, 0, 0)
    end
    for _, marker in ipairs(positions) do
        if not marker.accepted then
            for _, offset in ipairs(MarkerOffsets()) do
                if Accept(marker, offset.x, offset.y) then break end
            end
        end
    end
end

-- Render only placements that leave the native flight buttons free.
local function DrawOverlay(taxiMap, quests, slots, counts, total, modern)
    local previousOwner = tooltipOwner
    local previousQuestID = previousOwner and previousOwner.quest and previousOwner.quest.id
    HideOverlay("hidden")

    if not session.overlayEnabled then return end
    local taxiFrame = Public(_G.TaxiFrame)
    local art = taxiFrame and Public(taxiFrame.InsetBg)
    if InCombatLockdown() or not session.active or Visible("TaxiFrame") ~= true or not ID(taxiMap)
        or not art or Public(art:GetParent()) ~= taxiFrame then

        return
    end
    local _, _, artW, artH = Read(art.GetRect, art)
    local width, height = Public(_G.TAXI_MAP_WIDTH), Public(_G.TAXI_MAP_HEIGHT)

    if width ~= 580 or height ~= 580 or type(artW) ~= "number" or type(artH) ~= "number" or artW <= 0 or artH <= 0 then

        return
    end
    local slotCount = total == #slots and #slots or 0
    local hits, unknown, level, _, lowestButtonLevel = Traffic(taxiFrame, slotCount)
    if not level then return end
    session.overlayMap, session.overlaySlotCount, session.overlayFrame = taxiMap, slotCount, taxiFrame
    local artRect = ScreenRect(art)
    local scale = Read(taxiFrame.GetEffectiveScale, taxiFrame)
    if not artRect or type(scale) ~= "number" or scale <= 0 then return end
    local markerSize = session.options.questMarkerSize
    local positions = CollectMarkerPositions(quests, width, height, artRect, scale)
    UpdateLegend(hits, unknown, lowestButtonLevel, positions)

    -- Incomplete native geometry cannot establish a safe hit region.
    if unknown == 0 and slotCount > 0 then
        local occupied = {}
        for _, hit in ipairs(hits) do occupied[#occupied + 1] = hit end
        if legend and Public(legend:IsVisible()) == true then
            local rect = ScreenRect(legend)
            if not rect then return end
            occupied[#occupied + 1] = { slot = "legend", rect = rect }
        end
        for index, placement in ipairs(positions) do
            local marker = Marker(index, taxiFrame)
            if Public(marker:GetParent()) ~= taxiFrame then HideOverlay(); return end
            marker:EnableMouse(false)
            marker:Hide()
            marker:SetFrameLevel(level)
            placement.frame = marker
        end
        PlaceQuestMarkers(positions, art, artRect, scale, occupied, markerSize)
        local nodes, current = ProximityNodes(slots, counts, total, modern)
        local atlasSizes = {}
        for _, placement in ipairs(positions) do
            if placement.accepted then
                local marker = placement.frame
                marker.quest = placement.quest
                marker.map, marker.openNumber = taxiMap, session.opens
                marker.rawX, marker.rawY = placement.poi.x, placement.poi.y
                marker.proximity = ClosestPOI(marker.rawX, marker.rawY, width, height, nodes, current)
                marker.proximitySlotCount, marker.nativeButtonLevel = slotCount, lowestButtonLevel
                ApplyArtwork(marker, marker.quest, atlasSizes, markerSize)
                ConfigureHover(marker)
            end
        end
    end
    if session.zoneNamesEnabled then UpdateZoneNames() end

    if previousOwner and previousOwner.hover and previousOwner.quest and previousOwner.quest.id == previousQuestID then
        local foci = Read(GetMouseFoci)
        if Field(foci, 1) == previousOwner then ShowQuestTooltip(previousOwner) end
    end
end

-- Rebuild the live overlay only after Blizzard has laid out the native taxi panel.
local function RefreshTaxi()
    if not session or not session.overlayEnabled or not session.active or session.system ~= 1
        or InCombatLockdown() or Visible("TaxiFrame") ~= true or Visible("FlightMapFrame") == true then return end
    local taxiMap = Read(GetTaxiMapID)
    if not artworkMaps[taxiMap] or (session.taxiMap and session.taxiMap ~= taxiMap) then
        session.refreshArmed = false
        HideOverlay()
        HideArtwork()
        return
    end
    session.taxiMap, session.refreshArmed = taxiMap, true
    local slots, counts, total = LegacySlots()
    local quests = session.options.questMarkers and CollectQuests(taxiMap) or {}
    local modern = #quests > 0 and Modern(taxiMap) or {}
    DrawOverlay(taxiMap, quests, slots, counts, total, modern)
    if session.artworkEnabled then UpdateArtwork() end
    if session.idleOpenPending then ApplyIdlePolicy(true) end
end

-- Keep only one deferred refresh and invalidate it on close, combat or settings changes.
QueueOverlayRefresh = function()
    if not session or not session.overlayEnabled or not session.active or session.refreshTimer
        or InCombatLockdown() then return end
    local owner, open = session, session.opens
    local timer
    timer = C_Timer.NewTimer(0, function()
        if session ~= owner or owner.opens ~= open or owner.refreshTimer ~= timer then return end
        owner.refreshTimer = nil
        RefreshTaxi()
    end)
    owner.refreshTimer = timer
end

-- Clear owned input, visual state and outstanding work at native lifecycle boundaries.
local function ClearPresentation()
    if session.refreshTimer then session.refreshTimer:Cancel(); session.refreshTimer = nil end
    session.refreshArmed, session.idleOpenPending, session.artworkAttempted = false, nil, nil
    HideOverlay()
    HideArtwork()
end

local function StopObservation()
    observer:UnregisterAllEvents()
    session = nil
end

local function OnTaxiEvent(_, event, argument)
    if event == "PLAYER_REGEN_ENABLED" then
        if session.restorePending then
            ReleaseIdlePaths()
            session.restorePending = nil
        end
        if not session.overlayEnabled then StopObservation(); return end
        engine.ApplySettings()
    elseif event == "PLAYER_REGEN_DISABLED" then
        nativePreview = nil
        ClearPresentation()
    elseif event == "TAXIMAP_OPENED" then
        nativePreview, nativeHover, idleOwner = nil, nil, nil
        ClearPresentation()
        session.opens = session.opens + 1
        session.system, session.taxiMap = Public(argument), nil
        session.active = session.system == 1
        session.nativeHoverSeen = false
        session.idleOpenPending = session.cleanIdle
        QueueOverlayRefresh()
    elseif event == "TAXIMAP_CLOSED" or event == "PLAYER_ENTERING_WORLD" then
        nativePreview, nativeHover, idleOwner = nil, nil, nil
        session.active, session.restorePending = false, nil
        ClearPresentation()
        if not session.overlayEnabled then StopObservation() end
    elseif session.overlayEnabled and session.refreshArmed and refreshEvents[event] then
        if event == "TAXI_NODE_STATUS_CHANGED" then
            nativePreview, nativeHover = nil, nil
            ClearQuestTooltip()
            for _, marker in ipairs(markerPool) do
                marker.hover, marker.click = false, false
                marker:EnableMouse(false)
            end
        end
        QueueOverlayRefresh()
    end
end

-- Normalize numeric preferences from both SavedVariables and the themed control.
local function NormalizeMarkerSize(value)
    value = Public(value)
    if type(value) ~= "number" or value ~= value then return end
    return math.floor(math.max(markerSizeRange.min, math.min(markerSizeRange.max, value)) + 0.5)
end

-- Return normalized preferences without rewriting saved values or unrelated module settings.
function engine.GetSettings()
    local settings = {}
    local saved = OdysseusDB and OdysseusDB.foreverFlightMap
    for key, default in pairs(OUS.foreverFlightMapDefaults) do
        local value = type(saved) == "table" and saved[key]
        if key == "routeVisibility" then
            settings[key] = policies[value] and value or default
        elseif key == "questMarkerSize" then
            settings[key] = NormalizeMarkerSize(value) or default
        elseif type(saved) == "table" and type(value) == "boolean" then
            settings[key] = value
        else
            settings[key] = default
        end
    end
    return settings
end

-- Expose the saved account-wide module state to the configuration layer.
function engine.IsEnabled()
    return OdysseusDB ~= nil and OdysseusDB.modules ~= nil and OdysseusDB.modules.foreverFlightMap == true
end

-- Activate enhancements only on the verified Forever build with the module enabled.
function engine.ApplySettings()
    local version, build, _, interface = GetBuildInfo()
    local supported = version == expectedVersion and tostring(build) == expectedBuild and interface == expectedInterface
        and type(issecretvalue) == "function" and type(canaccessvalue) == "function" and type(GetTimePreciseSec) == "function"
        and type(C_Timer.NewTimer) == "function"
    local enabled = supported and engine.IsEnabled()
    if not session and not enabled then return end
    local options = engine.GetSettings()
    if not session then
        session = { opens = 0, active = false }
        observer:RegisterEvent("TAXIMAP_OPENED")
        observer:RegisterEvent("TAXIMAP_CLOSED")
        observer:RegisterEvent("PLAYER_ENTERING_WORLD")
        observer:RegisterEvent("PLAYER_REGEN_DISABLED")
        observer:RegisterEvent("PLAYER_REGEN_ENABLED")
    end
    for event in pairs(refreshEvents) do
        local geometryEvent = event == "TAXI_NODE_STATUS_CHANGED"
            and (options.enhancedArtwork or options.legend or options.routeVisibility ~= "blizzard")
        if enabled and (options.questMarkers or geometryEvent) then
            observer:RegisterEvent(event)
        else
            observer:UnregisterEvent(event)
        end
    end
    local oldPolicy = session.options and session.options.routeVisibility
    local wasClean = session.cleanIdle
    local artworkChanged = session.artworkEnabled ~= options.enhancedArtwork
    if not enabled or (oldPolicy == "cleanIdle" and options.routeVisibility ~= "cleanIdle") then
        if idleOwner and InCombatLockdown() then session.restorePending = true else ReleaseIdlePaths() end
    end
    nativePreview = nil
    session.options, session.overlayEnabled = options, enabled
    session.artworkEnabled = options.enhancedArtwork
    session.zoneNamesEnabled = options.enhancedArtwork and options.zoneNames
    session.legendEnabled = options.legend
    session.nativeCleanup, session.cleanIdle = false, false
    if enabled and options.routeVisibility ~= "blizzard" and not InCombatLockdown() then
        local restore = Public(_G.DrawOneHopLines)
        if type(restore) == "function" and type(TaxiIsDirectFlight) == "function" and InstallCleanupHooks() then
            cleanupRestore = restore
            session.nativeCleanup = options.routeVisibility == "restore"
            session.cleanIdle = options.routeVisibility == "cleanIdle"
        end
    end
    if not enabled then
        ClearPresentation()
        if not session.restorePending then StopObservation() end
        return
    end
    if artworkChanged then
        session.artworkAttempted = nil
        HideArtwork()
    end
    if not session.zoneNamesEnabled then HideZoneNames() end
    HideOverlay()
    if session.cleanIdle and not wasClean and session.active then ApplyIdlePolicy(false) end
    QueueOverlayRefresh()
end

-- Write only validated configuration changes, then reconcile the live native session.
function engine.SetOption(key, value)
    local default = OUS.foreverFlightMapDefaults[key]
    if not OdysseusDB or default == nil then return false end
    if key == "questMarkerSize" then
        value = NormalizeMarkerSize(value)
        if not value then return false end
    elseif (key == "routeVisibility" and not policies[value])
        or (key ~= "routeVisibility" and type(value) ~= "boolean") then return false end
    OdysseusDB.foreverFlightMap = type(OdysseusDB.foreverFlightMap) == "table" and OdysseusDB.foreverFlightMap or {}
    OdysseusDB.foreverFlightMap[key] = value
    engine.ApplySettings()
    return true
end

-- Use the established account-wide module toggle.
function engine.SetEnabled(enabled)
    if type(enabled) ~= "boolean" or not OdysseusDB or not OdysseusDB.modules then return false end
    OdysseusDB.modules.foreverFlightMap = enabled
    engine.ApplySettings()
    return true
end

observer:RegisterEvent("PLAYER_LOGIN")
observer:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOGIN" then
        self:UnregisterEvent(event)
        engine.ApplySettings()
    else
        OnTaxiEvent(self, event, ...)
    end
end)
