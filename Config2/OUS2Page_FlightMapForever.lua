-- Addon   : OdysseusUtilitySuite
-- File    : Config2\OUS2Page_FlightMapForever.lua
-- Version : 2026.12.06
-- Desc    : OUS2 configuration for the native Forever Flight Map.
-- ================================================

local _, OUS = ...
local T = OUS.Theme
local C = OUS.Config2
local engine = OUS.ForeverFlightMap
if not engine or not T or not C or not C.pageContainer then return end

local page = CreateFrame("Frame", nil, C.pageContainer)
page:SetAllPoints()
page:Hide()

local padding, rowHeight, rowGap = 18, 44, 4
local y = -78
local rows = {}
local markerSizeControl, markerSizeLabel

-- Reflect effective availability while retaining the stored value in every control.
local function Refresh()
    local settings, enabled = engine.GetSettings(), engine.IsEnabled()
    for _, row in ipairs(rows) do
        local available = not row.key or (enabled and (not row.requires or row.requires(settings)))
        local checked
        if not row.key then checked = enabled
        elseif row.choice then checked = settings[row.key] == row.choice
        else checked = settings[row.key] end
        row.button:SetEnabled(available)
        row.check:SetTexture(T.Tex(checked and "CheckboxOn" or "CheckboxOff"))
        row.check:SetAlpha(available and 1 or 0.5)
        row.label:SetTextColor(unpack(available and (row.choice and checked and T.Colors.accent or T.Colors.text)
            or T.Colors.textDisabled))
        row.background:SetTexture(T.Tex(row.choice and checked and "CardSelected" or "CardNormal"))
        row.selected = row.choice and checked
    end
    local sizeAvailable = enabled and settings.questMarkers
    markerSizeControl:SetValue(settings.questMarkerSize, true)
    markerSizeControl.leftButton:SetEnabled(sizeAvailable)
    markerSizeControl.rightButton:SetEnabled(sizeAvailable)
    markerSizeControl.slider:SetEnabled(sizeAvailable)
    markerSizeControl.editBox:SetEnabled(sizeAvailable)
    markerSizeControl:SetAlpha(sizeAvailable and 1 or 0.5)
    markerSizeLabel:SetTextColor(unpack(sizeAvailable and T.Colors.text or T.Colors.textDisabled))
end

-- Match OUS2 section headers and divider alignment.
local function Section(text)
    y = y - 10
    local star = page:CreateTexture(nil, "ARTWORK")
    star:SetTexture(T.Tex("SectionStar"))
    star:SetSize(14, 14)
    star:SetPoint("TOPLEFT", page, "TOPLEFT", padding, y)

    local label = page:CreateFontString(nil, "OVERLAY", T.Fonts.sectionHeader)
    label:SetPoint("LEFT", star, "RIGHT", 6, 0)
    label:SetText(text)
    label:SetTextColor(unpack(T.Colors.header))

    local divider = page:CreateTexture(nil, "ARTWORK")
    divider:SetTexture(T.Tex("Divider"))
    divider:SetPoint("LEFT", label, "RIGHT", 10, 0)
    divider:SetPoint("RIGHT", page, "RIGHT", -padding, 0)
    divider:SetHeight(4)
    y = y - 24
end

-- Use the themed checkbox rows and the selected-card treatment for exclusive choices.
local function AddRow(text, help, key, requires, choice)
    local button = CreateFrame("Button", nil, page)
    button:SetHeight(rowHeight)
    button:SetPoint("TOPLEFT", page, "TOPLEFT", padding, y)
    button:SetPoint("TOPRIGHT", page, "TOPRIGHT", -padding, y)
    y = y - rowHeight - rowGap

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    local check = button:CreateTexture(nil, "ARTWORK")
    check:SetSize(20, 20)
    check:SetPoint("LEFT", button, "LEFT", T.Card.Padding, 0)
    local label = button:CreateFontString(nil, "OVERLAY", T.Fonts.normal)
    label:SetPoint("LEFT", check, "RIGHT", 7, 0)
    label:SetPoint("RIGHT", button, "RIGHT", -T.Card.Padding, 0)
    label:SetJustifyH("LEFT")
    label:SetText(text)

    local row = { button = button, background = background, check = check, label = label,
        key = key, requires = requires, choice = choice }
    rows[#rows + 1] = row
    button:SetScript("OnEnter", function()
        if button:IsEnabled() and not row.selected then background:SetTexture(T.Tex("CardHover")) end
        C.SetHelpText(help)
    end)
    button:SetScript("OnLeave", function()
        background:SetTexture(T.Tex(row.selected and "CardSelected" or "CardNormal"))
        C.ClearHelpText()
    end)
    button:SetScript("OnClick", function()
        if not button:IsEnabled() then return end
        if not key then engine.SetEnabled(not engine.IsEnabled())
        else engine.SetOption(key, choice or not engine.GetSettings()[key]) end
        Refresh()
    end)
end

local icon = page:CreateTexture(nil, "ARTWORK")
icon:SetTexture(T.Tex("IconFlightRouting"))
icon:SetSize(T.Icons.pageHeader, T.Icons.pageHeader)
icon:SetPoint("TOPLEFT", page, "TOPLEFT", padding, -14)
local title = page:CreateFontString(nil, "OVERLAY", T.Fonts.title)
title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 0)
title:SetText("Forever Flight Map")
title:SetTextColor(unpack(T.Colors.accent))
local subtitle = page:CreateFontString(nil, "OVERLAY", T.Fonts.small)
subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
subtitle:SetPoint("RIGHT", page, "RIGHT", -padding, 0)
subtitle:SetJustifyH("LEFT")
subtitle:SetText("Enhance the native Forever flight map with quest markers, travel guidance and detailed map artwork.")
subtitle:SetTextColor(unpack(T.Colors.textDim))
local divider = page:CreateTexture(nil, "ARTWORK")
divider:SetTexture(T.Tex("Divider"))
divider:SetPoint("TOPLEFT", page, "TOPLEFT", padding, -58)
divider:SetPoint("TOPRIGHT", page, "TOPRIGHT", -padding, -58)
divider:SetHeight(6)

local function HasMarkers(settings)
    return settings.questMarkers
end

-- Reuse the themed numeric control so dragging, arrows and direct entry share one setting.
local function AddMarkerSizeRow()
    local row = CreateFrame("Frame", nil, page)
    row:SetHeight(rowHeight)
    row:SetPoint("TOPLEFT", page, "TOPLEFT", padding, y)
    row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -padding, y)
    row:EnableMouse(true)
    y = y - rowHeight - rowGap

    local background = row:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetTexture(T.Tex("CardNormal"))
    markerSizeLabel = row:CreateFontString(nil, "OVERLAY", T.Fonts.normal)
    markerSizeLabel:SetPoint("LEFT", row, "LEFT", T.Card.Padding, 0)
    markerSizeLabel:SetText("Quest Marker Size")

    local range = engine.questMarkerSizeRange
    markerSizeControl = C.CreateScaleControl(row, range.min, range.max, range.step,
        engine.GetSettings().questMarkerSize, function(value)
            if engine.IsEnabled() and engine.GetSettings().questMarkers then
                engine.SetOption("questMarkerSize", value)
            end
        end)
    markerSizeControl:SetPoint("RIGHT", row, "RIGHT", -T.Card.Padding, 0)
    for _, control in ipairs({ row, markerSizeControl.leftButton, markerSizeControl.rightButton,
        markerSizeControl.slider, markerSizeControl.editBox }) do
        control:HookScript("OnEnter", function()
            C.SetHelpText("Set the marker width and height in UI units.")
        end)
        control:HookScript("OnLeave", C.ClearHelpText)
    end
end

AddRow("Enable Forever Flight Map", "Turn on the enhancements for the next native flight map opening.")
Section("Map Appearance")
AddRow("Enhanced Map Artwork", "Use detailed Blizzard map artwork on supported continents.", "enhancedArtwork")
AddRow("Show Zone Names", "Show localized zone names over enhanced artwork.", "zoneNames",
    function(settings) return settings.enhancedArtwork end)
AddRow("Show Flight Map Legend", "Explain the available route and guidance lines.", "legend")

Section("Quest Markers")
AddRow("Show Quest Markers", "Show ordinary active quest locations on the flight map.", "questMarkers")
AddMarkerSizeRow()
AddRow("Enable Quest Marker Interaction", "Allow native quest tracking, watch behavior and chat links on eligible markers.",
    "questInteraction", HasMarkers)
AddRow("Show Quest Tooltips", "Show the quest title and objectives on eligible marker hover.", "questTooltips", HasMarkers)
AddRow("Show Nearest Flight Point Information", "Show nearby known or reachable flight points in the quest tooltip.",
    "nearestFlight", function(settings) return settings.questMarkers and settings.questTooltips end)

Section("Quest Travel Guidance")
AddRow("Show Quest Direction", "Draw the lavender direction line from the current flight point on quest hover.",
    "questDirection", HasMarkers)
AddRow("Show Quest Travel Route", "Draw the green native flight path to the suggested reachable destination.",
    "questTravel", HasMarkers)
AddRow("Show Landing-to-Quest Segment",
    "Draw a direct indication from the landing point to the quest. It does not calculate a walking route.",
    "questLanding", function(settings) return settings.questMarkers and settings.questTravel end)

Section("Native Flight Routes")
local policyLabel = page:CreateFontString(nil, "OVERLAY", T.Fonts.normal)
policyLabel:SetPoint("TOPLEFT", page, "TOPLEFT", padding, y)
policyLabel:SetText("Route Visibility Policy")
policyLabel:SetTextColor(unpack(T.Colors.text))
y = y - 24
AddRow("Blizzard Default", "Keep Blizzard's native route visibility behavior.", "routeVisibility", nil, "blizzard")
AddRow("Restore on Mouse Leave", "Restore native one-hop paths after leaving a qualified destination preview.",
    "routeVisibility", nil, "restore")
AddRow("Clean Idle", "Hide qualified idle paths while keeping destination previews available.",
    "routeVisibility", nil, "cleanIdle")

-- Extend only this page's shared scrollbar range and restore it on exit.
local previousHeight
page:SetScript("OnShow", function()
    previousHeight = C.pageContainer:GetHeight()
    C.pageContainer:SetHeight(math.max(previousHeight, -y + padding))
    C.RefreshScrollbar()
end)
page:SetScript("OnHide", function()
    if previousHeight then
        C.pageContainer:SetHeight(previousHeight)
        previousHeight = nil
        C.RefreshScrollbar()
    end
end)

Refresh()
C.RegisterPage("FlightMapForever", page, Refresh)
