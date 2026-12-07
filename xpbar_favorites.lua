-- ============================================================
-- Addon   : OdysseusUtilitySuite
-- File    : xpbar_favorites.lua
-- Version : 2026.10.09
-- Desc    : Favorite reputation pinning for XP/rep bar
-- ============================================================

-- ==========================================
-- 1. ODYSSEUS UTILITY SUITE: XP FAVORITES & SMART HOVER
-- ==========================================
local _, OUS = ...
local Session = OUS.XPBarSession
local xpBar = OUS.xpBarFrame
local GetFactionDetails = OUS.GetFactionDetails

-- Share the Config scrollbar artwork and input behavior within the two Favorites views.
local function BuildFavoritesScrollbar(scrollFrame)
    local T = OUS.Theme
    local S = T.Scroll
    local col = T.Colors
    local slider = CreateFrame("Slider", scrollFrame:GetName() .. "ScrollBar", scrollFrame)
    scrollFrame.ScrollBar = slider
    slider:SetWidth(S.trackW)
    slider:SetPoint("TOPLEFT", scrollFrame, "TOPRIGHT", 6, 0)
    slider:SetPoint("BOTTOMLEFT", scrollFrame, "BOTTOMRIGHT", 6, 0)
    slider:SetOrientation("VERTICAL")
    slider:EnableMouse(true)
    slider:EnableMouseWheel(true)
    slider:SetHitRectInsets(-S.hitInset, -S.hitInset, 0, 0)
    slider:SetFrameLevel(scrollFrame:GetFrameLevel() + 1)
    slider:SetValueStep(1)
    slider:SetObeyStepOnDrag(false)
    slider:SetMinMaxValues(0, 0)

    -- Cropped portrait masks form rounded caps without changing the input geometry.
    local function CreateCapsule(parent, width, inset, layer, color)
        local caps = {}
        for index, point in ipairs({ "TOP", "BOTTOM" }) do
            local cap = parent:CreateTexture(nil, layer)
            cap:SetSize(width, width / 2)
            cap:SetPoint(point, parent, point, 0, index == 1 and -inset or inset)
            local mask = parent:CreateMaskTexture()
            mask:SetTexture(S.capMask, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints(cap)
            mask:SetTexCoord(0, 1, (index - 1) / 2, index / 2)
            cap:AddMaskTexture(mask)
            cap:SetColorTexture(unpack(color))
            caps[index] = cap
        end
        local middle = parent:CreateTexture(nil, layer)
        middle:SetPoint("TOPLEFT", caps[1], "BOTTOMLEFT")
        middle:SetPoint("BOTTOMRIGHT", caps[2], "TOPRIGHT")
        middle:SetColorTexture(unpack(color))
        return { caps[1], middle, caps[2] }
    end

    CreateCapsule(slider, S.railW, 0, "BACKGROUND", col.border)
    CreateCapsule(slider, S.railW - 2, 1, "BORDER", col.bgDark)

    slider:SetThumbTexture(T.Tex("ScrollThumb"))
    local thumb = slider:GetThumbTexture()
    thumb:SetSize(S.trackW, S.thumbH)
    thumb:SetColorTexture(1, 1, 1, 0)
    local thumbArt = CreateFrame("Frame", nil, slider)
    thumbArt:SetAllPoints(thumb)
    thumbArt:EnableMouse(false)
    CreateCapsule(thumbArt, S.trackW, 0, "BACKGROUND", col.border)
    local thumbFill = CreateCapsule(thumbArt, S.trackW - 2, 1, "ARTWORK", col.accent)
    CreateCapsule(thumbArt, S.shineW, S.shineInset, "OVERLAY", col.highlight)
    for _, offset in ipairs({ -3, 0, 3 }) do
        local grip = thumbArt:CreateTexture(nil, "OVERLAY", nil, 1)
        grip:SetSize(S.trackW - 6, 1)
        grip:SetPoint("CENTER", thumbArt, "CENTER", 0, offset)
        grip:SetColorTexture(unpack(col.border))
    end

    local updating, hovered, pressed, enabled = false, false, false, false
    local targetOffset, startOffset, wheelElapsed
    local smoothWrite = false

    -- Discard wheel intent whenever another interaction owns the scroll position.
    local function StopWheelMotion()
        targetOffset, startOffset, wheelElapsed = nil, nil, nil
        slider:SetScript("OnUpdate", nil)
    end

    -- The capsule follows the transparent native thumb without receiving input.
    local function UpdateAppearance()
        local color = col.textDisabled
        if enabled then
            color = pressed and col.scrollThumbDragging or (hovered and col.scrollThumbHover or col.accent)
        end
        for _, region in ipairs(thumbFill) do region:SetColorTexture(unpack(color)) end
    end

    -- Consume the native range; do not infer it from the declared child height.
    local function RefreshScrollbar()
        if updating then return end
        updating = true

        local range = math.max(0, scrollFrame:GetVerticalScrollRange())
        local offset = scrollFrame:GetVerticalScroll()
        local clamped = math.max(0, math.min(offset, range))
        local trackHeight = math.max(1, slider:GetHeight())
        local thumbHeight = math.min(trackHeight, S.thumbH)
        if thumb:GetHeight() ~= thumbHeight then thumb:SetHeight(thumbHeight) end

        local minValue, maxValue = slider:GetMinMaxValues()
        if minValue ~= 0 or maxValue ~= range then slider:SetMinMaxValues(0, range) end
        if slider:GetValue() ~= clamped then slider:SetValue(clamped) end
        -- Favorites scrolling waits out combat without changing the existing frame guards.
        if offset ~= clamped and not InCombatLockdown() then scrollFrame:SetVerticalScroll(clamped) end
        enabled = range > 0 and not InCombatLockdown()
        slider:SetEnabled(enabled)
        slider:SetShown(range > 0)
        if not enabled then pressed = false end
        UpdateAppearance()
        updating = false
    end

    -- Content and geometry changes keep the offset but drop obsolete wheel targets.
    local function ReconcileScrollbar()
        StopWheelMotion()
        RefreshScrollbar()
    end

    -- One bounded update handler interpolates wheel intent, never native dragging.
    local function AdvanceWheelMotion(_, elapsed)
        if not targetOffset or InCombatLockdown() then ReconcileScrollbar(); return end
        local range = math.max(0, scrollFrame:GetVerticalScrollRange())
        targetOffset = math.max(0, math.min(targetOffset, range))
        wheelElapsed = math.min(S.wheelDuration, wheelElapsed + elapsed)
        local progress = wheelElapsed / S.wheelDuration
        local eased = 1 - (1 - progress) ^ 3
        local offset = math.max(0, math.min(startOffset + (targetOffset - startOffset) * eased, range))
        if scrollFrame:GetVerticalScroll() ~= offset then
            smoothWrite = true
            scrollFrame:SetVerticalScroll(offset)
            smoothWrite = false
        end
        if progress >= 1 then StopWheelMotion() end
    end

    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        if InCombatLockdown() or pressed or not slider:IsShown() then
            StopWheelMotion()
            return
        end
        local range = math.max(0, self:GetVerticalScrollRange())
        local current = self:GetVerticalScroll()
        local step = delta < 0 and S.scrollStep or -S.scrollStep
        local target = math.max(0, math.min((targetOffset or current) + step, range))
        if target == current then StopWheelMotion(); return end
        targetOffset, startOffset, wheelElapsed = target, current, 0
        if not slider:GetScript("OnUpdate") then slider:SetScript("OnUpdate", AdvanceWheelMotion) end
    end)

    slider:SetScript("OnValueChanged", function(_, value)
        if updating or not enabled then return end
        if InCombatLockdown() then RefreshScrollbar(); return end
        StopWheelMotion()
        local range = math.max(0, scrollFrame:GetVerticalScrollRange())
        local offset = math.max(0, math.min(value, range))
        if scrollFrame:GetVerticalScroll() ~= offset then scrollFrame:SetVerticalScroll(offset) end
    end)
    slider:SetScript("OnMouseWheel", function(_, delta)
        local handler = scrollFrame:GetScript("OnMouseWheel")
        if handler then handler(scrollFrame, delta) end
    end)
    slider:SetScript("OnEnter", function() hovered = true; UpdateAppearance() end)
    slider:SetScript("OnLeave", function() hovered = false; UpdateAppearance() end)
    slider:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" and enabled then
            StopWheelMotion()
            pressed = true
            UpdateAppearance()
        end
    end)
    slider:SetScript("OnMouseUp", function() pressed = false; UpdateAppearance() end)
    slider:SetScript("OnHide", function()
        StopWheelMotion()
        hovered = false
        pressed = false
        UpdateAppearance()
    end)
    slider:SetScript("OnSizeChanged", ReconcileScrollbar)
    scrollFrame:HookScript("OnVerticalScroll", function()
        if not smoothWrite then StopWheelMotion() end
        RefreshScrollbar()
    end)
    scrollFrame:HookScript("OnScrollRangeChanged", ReconcileScrollbar)
    scrollFrame:HookScript("OnSizeChanged", ReconcileScrollbar)
    scrollFrame:SetScript("OnShow", ReconcileScrollbar)
    scrollFrame:HookScript("OnHide", StopWheelMotion)
    scrollFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    scrollFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    scrollFrame:SetScript("OnEvent", ReconcileScrollbar)
    RefreshScrollbar()
end

-- ==========================================
-- 2. FAVORITES SELECTION FRAME
-- ==========================================
OUS.factionSelectFrame = CreateFrame("Frame", "OdysseusFactionSelectFrame", UIParent, "BackdropTemplate")
local factionSelectFrame = OUS.factionSelectFrame
factionSelectFrame:SetSize(460, 500)
factionSelectFrame:SetPoint("CENTER")
factionSelectFrame:SetFrameStrata("DIALOG")
factionSelectFrame:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = false, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 }})
factionSelectFrame:SetBackdropColor(0.07, 0.05, 0.1, 0.98)
factionSelectFrame:SetBackdropBorderColor(0.5, 0.3, 0.7, 1)
factionSelectFrame:Hide()
factionSelectFrame:SetMovable(true)
factionSelectFrame:SetClampedToScreen(true)
factionSelectFrame:EnableMouse(true)
factionSelectFrame:RegisterForDrag("LeftButton")
factionSelectFrame:SetScript("OnDragStart", factionSelectFrame.StartMoving)
factionSelectFrame:SetScript("OnDragStop", factionSelectFrame.StopMovingOrSizing)
tinsert(UISpecialFrames, factionSelectFrame:GetName())

factionSelectFrame.headerBg = factionSelectFrame:CreateTexture(nil, "BACKGROUND", nil, 2)
factionSelectFrame.headerBg:SetPoint("TOPLEFT", 4, -4)
factionSelectFrame.headerBg:SetPoint("TOPRIGHT", -4, -4)
factionSelectFrame.headerBg:SetHeight(30)
factionSelectFrame.headerBg:SetColorTexture(1, 1, 1, 1)
factionSelectFrame.headerBg:SetGradient("HORIZONTAL", CreateColor(0.3, 0.1, 0.5, 0.8), CreateColor(0.07, 0.05, 0.1, 0.8))

factionSelectFrame.title = factionSelectFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
factionSelectFrame.title:SetPoint("TOP", 0, -8)
factionSelectFrame.title:SetText("Select Favorites to Track")
factionSelectFrame.title:SetFont("Fonts\\FRIZQT__.TTF", 14, "OUTLINE")

local fsCloseBtn = CreateFrame("Button", nil, factionSelectFrame, "UIPanelCloseButton")
fsCloseBtn:SetPoint("TOPRIGHT", -2, -2)

local fsSaveBtn = CreateFrame("Button", nil, factionSelectFrame, "UIPanelButtonTemplate")
fsSaveBtn:SetSize(120, 26)
fsSaveBtn:SetPoint("BOTTOMRIGHT", -15, 15)
fsSaveBtn:SetText("Save Favorites")

local fsCancelBtn = CreateFrame("Button", nil, factionSelectFrame, "UIPanelButtonTemplate")
fsCancelBtn:SetSize(100, 26)
fsCancelBtn:SetPoint("RIGHT", fsSaveBtn, "LEFT", -10, 0)
fsCancelBtn:SetText("Cancel")
fsCancelBtn:SetScript("OnClick", function() factionSelectFrame:Hide() end)

local fsScroll = CreateFrame("ScrollFrame", "OdysseusFactionScroll", factionSelectFrame)
fsScroll:SetPoint("TOPLEFT", 15, -45)
fsScroll:SetPoint("BOTTOMRIGHT", -35, 50)
-- Build after the later-loaded OUS2 theme is available.
fsScroll:SetScript("OnShow", BuildFavoritesScrollbar)
local fsScrollChild = CreateFrame("Frame")
fsScroll:SetScrollChild(fsScrollChild)

local fsButtons = {}
local tempFavorites = {}

local function ApplyFactionBarColor(statusBar, info)
    if info.hasRewardPending then
        statusBar:SetStatusBarColor(0.2, 0.8, 0.4, 1)
    elseif string.find(info.standingText, "Renown") then
        statusBar:SetStatusBarColor(0.0, 0.6, 0.8, 1)
    elseif string.find(info.standingText, "Paragon") then
        statusBar:SetStatusBarColor(0.5, 0.3, 0.8, 1)
    elseif info.reaction and FACTION_BAR_COLORS and FACTION_BAR_COLORS[info.reaction] then
        local c = FACTION_BAR_COLORS[info.reaction]
        statusBar:SetStatusBarColor(c.r, c.g, c.b, 1)
    else
        statusBar:SetStatusBarColor(0.5, 0.5, 0.5, 1)
    end
end

local function SetFactionBarText(fontString, info)
    local displayCur = info.isMaxed and info.maxRep or info.curRep
    fontString:SetText(OUS.FormatLargeNumber(displayCur) .. " / " .. OUS.FormatLargeNumber(info.maxRep))
end

local function RefreshFactionSelectTree()
    if not C_Reputation or not C_Reputation.GetNumFactions then return end
    for _, btn in pairs(fsButtons) do btn:Hide() end
    local yOffset = 0
    local numFactions = C_Reputation.GetNumFactions()

    for i = 1, numFactions do
        local data = C_Reputation.GetFactionDataByIndex(i)
        if data and not data.isHidden then ---@diagnostic disable-line: undefined-field
            local btn = fsButtons[i]
            if not btn then
                btn = CreateFrame("Button", nil, fsScrollChild, "BackdropTemplate")
                btn:SetSize(380, 26)
                btn:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeFile = "Interface\\Buttons\\WHITE8x8", tile = false, edgeSize = 1, insets = { left = 0, right = 0, top = 0, bottom = 0 }})
                btn:SetBackdropColor(0, 0, 0, 0.4)
                btn:SetBackdropBorderColor(0.2, 0.2, 0.2, 1)

                btn.expand = CreateFrame("Button", nil, btn)
                btn.expand:SetSize(16, 16)
                btn.expand:SetNormalFontObject("GameFontNormal")

                btn.check = CreateFrame("CheckButton", nil, btn, "ChatConfigCheckButtonTemplate")
                btn.check:SetSize(24, 24)
                btn.check:SetHitRectInsets(0, 0, 0, 0)

                btn.wbIcon = btn:CreateTexture(nil, "OVERLAY")
                btn.wbIcon:SetSize(14, 14)
                pcall(function() btn.wbIcon:SetAtlas("warbands-icon") end)

                btn.facIcon = btn:CreateTexture(nil, "OVERLAY")
                btn.facIcon:SetSize(16, 16)

                btn.bar = CreateFrame("StatusBar", nil, btn)
                btn.bar:SetSize(100, 14)
                btn.bar:SetPoint("RIGHT", -5, 0)
                btn.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
                btn.bar.bg = btn.bar:CreateTexture(nil, "BACKGROUND")
                btn.bar.bg:SetAllPoints()
                btn.bar.bg:SetColorTexture(0.1, 0.1, 0.1, 0.8)
                btn.bar.txt = btn.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                btn.bar.txt:SetPoint("CENTER")
                btn.bar.txt:SetFont("Fonts\\FRIZQT__.TTF", 9, "OUTLINE")
                btn.bar:EnableMouse(false)

                btn.txt = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                btn.txt:SetJustifyH("LEFT")
                btn.txt:SetFont("Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
                btn.txt:SetPoint("RIGHT", btn.bar, "LEFT", -5, 0)
                btn.txt:SetWordWrap(false)

                local function RowHoverOn()
                    btn:SetBackdropColor(0.2, 0.15, 0.3, 0.8)
                    btn:SetBackdropBorderColor(0.6, 0.2, 0.8, 1)
                    local info = GetFactionDetails(btn.data.factionID)
                    if info then
                        GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
                        local iconStr = ""
                        if info.textureKit then iconStr = "|A:UI-MajorFaction-"..info.textureKit..":18:18|a " elseif info.icon then iconStr = "|T"..info.icon..":18:18:0:0|t " end
                        GameTooltip:SetText(iconStr .. info.name, 0.6, 0.2, 0.8)
                        GameTooltip:AddLine(info.standingText .. " - " .. OUS.FormatLargeNumber(info.curRep) .. " / " .. OUS.FormatLargeNumber(info.maxRep), 1, 1, 1)
                        if info.hasRewardPending then GameTooltip:AddLine("Paragon Reward Ready!", 0, 1, 0) end
                        if info.description and info.description ~= "" then
                            GameTooltip:AddLine(" ")
                            GameTooltip:AddLine(info.description, 0.8, 0.8, 0.8, true)
                        end
                        GameTooltip:Show()
                    end
                end

                local function RowHoverOff()
                    btn:SetBackdropColor(0, 0, 0, 0.4)
                    btn:SetBackdropBorderColor(0.2, 0.2, 0.2, 1)
                    GameTooltip:Hide()
                end

                btn:SetScript("OnEnter", RowHoverOn)
                btn:SetScript("OnLeave", RowHoverOff)
                btn.check:HookScript("OnEnter", RowHoverOn)
                btn.check:HookScript("OnLeave", RowHoverOff)
                fsButtons[i] = btn
            end

            btn.data = data
            btn.check:SetChecked(tempFavorites[data.factionID] == true)
            local indent = data.isHeader and 5 or 25
            if data.isHeader and data.isHeaderWithRep then indent = 15 end
            btn.expand:ClearAllPoints()
            btn.expand:SetPoint("LEFT", indent, 0)
            btn.check:ClearAllPoints()
            btn.check:SetPoint("LEFT", btn.expand, "RIGHT", 0, 0)

            if data.isAccountWide then
                btn.wbIcon:SetPoint("LEFT", btn.check, "RIGHT", 2, 0)
                btn.wbIcon:Show()
                btn.facIcon:SetPoint("LEFT", btn.wbIcon, "RIGHT", 4, 0)
            else
                btn.wbIcon:Hide()
                btn.facIcon:SetPoint("LEFT", btn.check, "RIGHT", 4, 0)
            end

            local info = GetFactionDetails(data.factionID)
            if info and info.textureKit then
                local s = pcall(function() btn.facIcon:SetAtlas("UI-MajorFaction-" .. info.textureKit) end)
                if not s then btn.facIcon:SetTexture(info.icon) end
            elseif info and info.icon then
                btn.facIcon:SetTexture(info.icon)
            end

            if data.isHeader and not data.isHeaderWithRep then btn.facIcon:Hide() else btn.facIcon:Show() end
            btn.txt:SetPoint("LEFT", btn.facIcon, "RIGHT", 4, 0)

            if data.isHeader and not data.isHeaderWithRep then
                btn.bar:Hide()
                btn.expand:Show()
                btn.expand:SetText(data.isCollapsed and "[+]" or "[-]")
                btn.expand:SetScript("OnClick", function()
                    if data.isCollapsed then C_Reputation.ExpandFactionHeader(i) else C_Reputation.CollapseFactionHeader(i) end
                    RefreshFactionSelectTree()
                end)
                btn.txt:SetText("|cFFB088FF" .. data.name .. "|r")
            else
                if data.isHeader then
                    btn.expand:Show()
                    btn.expand:SetText(data.isCollapsed and "[+]" or "[-]")
                    btn.expand:SetScript("OnClick", function()
                        if data.isCollapsed then C_Reputation.ExpandFactionHeader(i) else C_Reputation.CollapseFactionHeader(i) end
                        RefreshFactionSelectTree()
                    end)
                else
                    btn.expand:Hide()
                end

                btn.txt:SetText(data.name)

                if info then
                    btn.bar:Show()
                    btn.bar:SetMinMaxValues(0, info.maxRep)
                    btn.bar:SetValue(info.curRep)
                    ApplyFactionBarColor(btn.bar, info)
                    SetFactionBarText(btn.bar.txt, info)
                else
                    btn.bar:Hide()
                end
            end

            btn.check:SetScript("OnClick", function(self)
                local isChecked = self:GetChecked()
                tempFavorites[data.factionID] = isChecked
                if data.isHeader then
                    for j = i + 1, C_Reputation.GetNumFactions() do
                        local childData = C_Reputation.GetFactionDataByIndex(j)
                        if not childData then break end
                        if childData.isHeader and (childData.isChild == data.isChild or (not childData.isChild and data.isChild)) then break end
                        tempFavorites[childData.factionID] = isChecked
                    end
                    RefreshFactionSelectTree()
                end
            end)

            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", 0, -yOffset)
            btn:Show()
            yOffset = yOffset + 28
        end
    end
    fsScrollChild:SetSize(380, yOffset)
end

-- Public OUS2 bridge for opening the existing Favorites selector safely.
function OUS.OpenXPBarFavoritesSelector()
    if InCombatLockdown and InCombatLockdown() then
        if OUS.LogDebug then
            OUS.LogDebug("XPBar", "Favorites selector blocked during combat.")
        end
        return false
    end
    if not factionSelectFrame or not RefreshFactionSelectTree then
        return false
    end

    OdysseusDB = OdysseusDB or {}
    OdysseusDB.xpBar = OdysseusDB.xpBar or {}
    tempFavorites = OUS.DeepCopyTable(OdysseusDB.xpBar.favFactions or {})
    RefreshFactionSelectTree()
    factionSelectFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    factionSelectFrame:SetFrameLevel(100)
    factionSelectFrame:Show()
    return true
end

-- ==========================================
-- 3. FAVORITES SAVE HANDLER
-- ==========================================
fsSaveBtn:SetScript("OnClick", function()
    if not OdysseusDB.xpBar.favFactions then OdysseusDB.xpBar.favFactions = {} end
    OdysseusDB.xpBar.favFactions = OUS.DeepCopyTable(tempFavorites)
    factionSelectFrame:Hide()
    OUS.LogDebug("XPBar", "Favorites list updated and saved.")
end)

-- ==========================================
-- 4. HOVER DASHBOARD
-- ==========================================
OUS.favHoverFrame = CreateFrame("Frame", "OdysseusFavRepFrame", UIParent, "BackdropTemplate")
local favFrame = OUS.favHoverFrame
favFrame:SetSize(400, 200)
-- Keep dashboard children below the reputation tooltip's TOOLTIP strata.
favFrame:SetFrameStrata("FULLSCREEN_DIALOG")
favFrame:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = false, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 }})
favFrame:SetBackdropColor(0.05, 0.03, 0.08, 0.95)
favFrame:SetBackdropBorderColor(0.6, 0.2, 0.8, 1)
favFrame:Hide()

local combatGuard = CreateFrame("Frame")
combatGuard:RegisterEvent("PLAYER_REGEN_DISABLED")
combatGuard:SetScript("OnEvent", function()
    if Session.favTimer then
        Session.favTimer:Cancel()
        Session.favTimer = nil
    end
    favFrame:Hide()
end)

-- FEATURE: Enable mouse detection on the frame so our Smart Timer knows when you are inside it!
favFrame:EnableMouse(true)

favFrame:SetScript("OnEnter", function()
    -- If they move into the frame, cancel the timer so it stays open forever!
        if Session.favTimer then
            Session.favTimer:Cancel()
            Session.favTimer = nil
        end
    OUS.WakeBars()
end)

favFrame:SetScript("OnLeave", function()
    -- If they leave the frame, close it instantly (0.2s grace period)
    if Session.favTimer then Session.favTimer:Cancel() end
    Session.favTimer = C_Timer.NewTimer(0.2, function()
        if not favFrame:IsMouseOver() and not xpBar:IsMouseOver() then
            favFrame:Hide()
            OUS.SleepBars()
        end
    end)
end)

local favTitle = favFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
favTitle:SetPoint("TOP", 0, -8)
favTitle:SetText("|cFFB088FFOdysseus Favorites Dashboard|r")

local favScroll = CreateFrame("ScrollFrame", "OdysseusFavScroll", favFrame)
favScroll:SetPoint("TOPLEFT", 10, -25)
favScroll:SetPoint("BOTTOMRIGHT", -30, 10)

favScroll:SetScript("OnShow", BuildFavoritesScrollbar)

local favScrollChild = CreateFrame("Frame")
favScroll:SetScrollChild(favScrollChild)
local favRows = {}

-- Section header for the pending rewards section, created once and repositioned each refresh
local favPendingHeader = favScrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
favPendingHeader:SetFont("Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
favPendingHeader:SetJustifyH("LEFT")
favPendingHeader:SetTextColor(1, 0.85, 0)
favPendingHeader:SetText("|A:levelup-icon-bag:13:13|a Pending Rewards")
favPendingHeader:Hide()

-- Builds and places a single hover row at the given pool index and yOffset.
-- Returns the row frame (created lazily).
local function BuildHoverRow(index, data, info, yOffset)
    local row = favRows[index]
    if not row then
        row = CreateFrame("Button", nil, favScrollChild, "BackdropTemplate")
        row:SetSize(340, 26)
        row:RegisterForClicks("AnyUp")
        row:SetBackdrop({ bgFile = "Interface\\ChatFrame\\ChatFrameBackground", edgeFile = "Interface\\Buttons\\WHITE8x8", tile = false, edgeSize = 1, insets = { left = 0, right = 0, top = 0, bottom = 0 }})
        row:SetBackdropColor(0, 0, 0, 0.4)
        row:SetBackdropBorderColor(0.2, 0.2, 0.2, 1)

        row.wbIcon = row:CreateTexture(nil, "OVERLAY")
        row.wbIcon:SetSize(14, 14)
        pcall(function() row.wbIcon:SetAtlas("warbands-icon") end)

        row.facIcon = row:CreateTexture(nil, "OVERLAY")
        row.facIcon:SetSize(16, 16)

        row.bar = CreateFrame("StatusBar", nil, row)
        row.bar:SetSize(100, 14)
        row.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")

        row.bar.bg = row.bar:CreateTexture(nil, "BACKGROUND")
        row.bar.bg:SetAllPoints()
        row.bar.bg:SetColorTexture(0.1, 0.1, 0.1, 0.8)

        row.bar.txt = row.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.bar.txt:SetPoint("CENTER")
        row.bar.txt:SetFont("Fonts\\FRIZQT__.TTF", 9, "OUTLINE")
        row.bar:EnableMouse(false)

        row.txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.txt:SetJustifyH("LEFT")
        row.txt:SetFont("Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
        row.txt:SetWordWrap(false)

        -- Paragon reward pending indicator, shown to the right of the progress bar
        row.rewardIcon = row:CreateTexture(nil, "OVERLAY")
        row.rewardIcon:SetSize(16, 16)
        row.rewardIcon:SetAtlas("levelup-icon-bag")
        row.rewardIcon:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        row.rewardIcon:Hide()

        row:SetScript("OnEnter", function(self)
            -- Stop the frame from closing while we look at a specific row tooltip
            if Session.favTimer then
                Session.favTimer:Cancel()
                Session.favTimer = nil
            end
            self:SetBackdropColor(0.2, 0.15, 0.3, 0.8)
            self:SetBackdropBorderColor(0.6, 0.2, 0.8, 1)
            OUS.WakeBars()

            local rInfo = GetFactionDetails(self.factionID)
            if rInfo then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local iconStr = ""
                if rInfo.textureKit then iconStr = "|A:UI-MajorFaction-"..rInfo.textureKit..":18:18|a " elseif rInfo.icon then iconStr = "|T"..rInfo.icon..":18:18:0:0|t " end
                GameTooltip:SetText(iconStr .. rInfo.name, 0.6, 0.2, 0.8)
                GameTooltip:AddLine(rInfo.standingText .. " - " .. OUS.FormatLargeNumber(rInfo.curRep) .. " / " .. OUS.FormatLargeNumber(rInfo.maxRep), 1, 1, 1)
                if rInfo.hasRewardPending then GameTooltip:AddLine("Paragon Reward Ready!", 0, 1, 0) end
                if rInfo.description and rInfo.description ~= "" then GameTooltip:AddLine(" "); GameTooltip:AddLine(rInfo.description, 0.8, 0.8, 0.8, true) end
                GameTooltip:Show()
            end
        end)

        row:SetScript("OnLeave", function(self)
            self:SetBackdropColor(0, 0, 0, 0.4)
            self:SetBackdropBorderColor(0.2, 0.2, 0.2, 1)
            GameTooltip:Hide()

            -- Re-arm the closing timer in case we slid off the edge of the row and out of the frame
            if Session.favTimer then Session.favTimer:Cancel() end
            Session.favTimer = C_Timer.NewTimer(0.2, function()
                if not favFrame:IsMouseOver() and not xpBar:IsMouseOver() then
                    favFrame:Hide()
                    OUS.SleepBars()
                end
            end)
        end)
        favRows[index] = row
    end

    row.factionID = data.factionID
    if data.isAccountWide then
        row.wbIcon:SetPoint("LEFT", 5, 0)
        row.wbIcon:Show()
        row.facIcon:SetPoint("LEFT", row.wbIcon, "RIGHT", 4, 0)
    else
        row.wbIcon:Hide()
        row.facIcon:SetPoint("LEFT", 5, 0)
    end

    if info.textureKit then
        local s = pcall(function() row.facIcon:SetAtlas("UI-MajorFaction-" .. info.textureKit) end)
        if not s then row.facIcon:SetTexture(info.icon) end
    else
        row.facIcon:SetTexture(info.icon)
    end

    row.txt:SetPoint("LEFT", row.facIcon, "RIGHT", 4, 0)
    row.txt:SetText(info.name)
    row.bar:SetMinMaxValues(0, info.maxRep)
    row.bar:SetValue(info.curRep)

    ApplyFactionBarColor(row.bar, info)
    SetFactionBarText(row.bar.txt, info)

    -- Reposition bar and show/hide reward icon based on paragon state
    row.bar:ClearAllPoints()
    if info.hasRewardPending then
        row.bar:SetPoint("RIGHT", row.rewardIcon, "LEFT", -3, 0)
        row.rewardIcon:SetVertexColor(1, 0.85, 0)
        row.rewardIcon:Show()
    else
        row.bar:SetPoint("RIGHT", row, "RIGHT", -5, 0)
        row.rewardIcon:Hide()
    end

    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            local fData = OUS.FactionData and OUS.FactionData[self.factionID]
            if fData and fData.rewardNPC and fData.rewardNPC.mapID > 0 then
                local npc = fData.rewardNPC
                if TomTom and TomTom.AddWaypoint then TomTom:AddWaypoint(npc.mapID, npc.x/100, npc.y/100, { title = "Quartermaster", persistent = false, minimap = true, world = true }) end
                if C_Map.CanSetUserWaypointOnMap(npc.mapID) then
                    C_Map.ClearUserWaypoint()
                    local pt = UiMapPoint.CreateFromCoordinates(npc.mapID, npc.x/100, npc.y/100)
                    C_Map.SetUserWaypoint(pt)
                    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
                    PlaySound(SOUNDKIT.UI_MAP_WAYPOINT_CHAT_WIDGET_CLICK)
                    print("|cFF00FF00Odysseus:|r Waypoint set for Quartermaster!")
                else
                    print("|cFFFF0000Odysseus:|r Map API rejected the pin. Map ID " .. npc.mapID .. " might be invalid or instanced.")
                end
            else
                print("|cFF00FFFFOdysseus:|r No location data saved for this faction.")
            end
        else
            local cIndex = nil
            for j = 1, C_Reputation.GetNumFactions() do
                local d = C_Reputation.GetFactionDataByIndex(j)
                if d and d.factionID == data.factionID then cIndex = j; break end
            end
            if cIndex then
                C_Reputation.SetWatchedFactionByIndex(cIndex)
                Session.forceRepDisplay = false
                if OUS.UpdateBar then OUS.UpdateBar() end
                favFrame:Hide()
            end
        end
    end)

    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, -yOffset)
    row:Show()
    return row
end

-- ==========================================
-- 5. HOVER DASHBOARD RENDERING
-- ==========================================
local function RefreshHoverFavorites()
    if not OdysseusDB or not OdysseusDB.xpBar.favFactions then return end
    for _, row in pairs(favRows) do row:Hide() end
    favPendingHeader:Hide()

    if not C_Reputation or not C_Reputation.GetNumFactions then return end

    -- ---- Section 1: Favorited factions, preserving original faction list order ----
    local yOffset = 0
    local index = 1

    for i = 1, C_Reputation.GetNumFactions() do
        local data = C_Reputation.GetFactionDataByIndex(i)
        if data and OdysseusDB.xpBar.favFactions[data.factionID] then
            if not (data.isHeader and not data.isHeaderWithRep) then
                local info = GetFactionDetails(data.factionID)
                if info then
                    BuildHoverRow(index, data, info, yOffset)
                    yOffset = yOffset + 28
                    index = index + 1
                end
            end
        end
    end

    -- ---- Section 2: All factions with a pending paragon reward ----
    -- Collect pending factions not already shown as a favorite
    local pendingList = {}
    for i = 1, C_Reputation.GetNumFactions() do
        local data = C_Reputation.GetFactionDataByIndex(i)
        if data and not (data.isHeader and not data.isHeaderWithRep) then
            local info = GetFactionDetails(data.factionID)
            if info and info.hasRewardPending then
                table.insert(pendingList, { data = data, info = info })
            end
        end
    end
    table.sort(pendingList, function(a, b) return a.data.name < b.data.name end)

    if #pendingList > 0 then
        -- Place the section header at the current yOffset
        favPendingHeader:ClearAllPoints()
        -- Add a small gap above the header only when there were favorites above it
        local headerTop = (index > 1) and (yOffset + 6) or yOffset
        favPendingHeader:SetPoint("TOPLEFT", 4, -headerTop)
        favPendingHeader:Show()
        yOffset = headerTop + 18

        for _, entry in ipairs(pendingList) do
            BuildHoverRow(index, entry.data, entry.info, yOffset)
            yOffset = yOffset + 28
            index = index + 1
        end
    end

    -- Nothing at all to show — leave the frame hidden (caller decides visibility)
    if index == 1 then
        favScrollChild:SetSize(340, 0)
        favFrame:SetHeight(80)
        return
    end

    favScrollChild:SetSize(340, yOffset)
    favFrame:SetHeight(math.min(400, math.max(80, yOffset + 40)))
end

-- ==========================================
-- 6. XP BAR FAVORITES INTERACTIONS
-- ==========================================
xpBar:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" then
        local mod = OdysseusDB.xpBar.repMenuMod or "CTRL"
        local open = false
        if mod == "CTRL" and IsControlKeyDown() then open = true
        elseif mod == "SHIFT" and IsShiftKeyDown() then open = true
        elseif mod == "ALT" and IsAltKeyDown() then open = true
        elseif mod == "NONE" then open = true end

        if open then
            if factionSelectFrame:IsShown() then
                factionSelectFrame:Hide()
            else
                tempFavorites = OUS.DeepCopyTable(OdysseusDB.xpBar.favFactions or {})
                RefreshFactionSelectTree()
                factionSelectFrame:Show()
            end
        end
    end
end)

-- FEATURE: XP Bar Smart Hover Tracking
xpBar:HookScript("OnEnter", function()
    -- Avoid opening the favorites selector during combat.
    if InCombatLockdown and InCombatLockdown() then
        return
    end

    OUS.WakeBars()
    RefreshHoverFavorites()

    -- Show the frame when there is anything to display (favorites or pending rewards)
    local hasContent = false
    if OdysseusDB and OdysseusDB.xpBar.favFactions then
        for _, v in pairs(OdysseusDB.xpBar.favFactions) do
            if v then hasContent = true; break end
        end
    end
    if not hasContent and C_Reputation and C_Reputation.GetNumFactions then
        for i = 1, C_Reputation.GetNumFactions() do
            local data = C_Reputation.GetFactionDataByIndex(i)
            if data and not (data.isHeader and not data.isHeaderWithRep) then
                local info = GetFactionDetails(data.factionID)
                if info and info.hasRewardPending then hasContent = true; break end
            end
        end
    end

    if hasContent then
        favFrame:ClearAllPoints()
        local point = OdysseusDB.xpBar.xpBarPos.p or "BOTTOM"
        if string.find(point, "BOTTOM") then
            favFrame:SetPoint("BOTTOM", xpBar, "TOP", 0, 5)
        else
            favFrame:SetPoint("TOP", xpBar, "BOTTOM", 0, -5)
        end
        favFrame:Show()

        -- Start the 3-second auto-close timer if they just hover the bar without moving up
        if Session.favTimer then Session.favTimer:Cancel() end
        Session.favTimer = C_Timer.NewTimer(3.0, function()
            if not favFrame:IsMouseOver() and not xpBar:IsMouseOver() then
                favFrame:Hide()
                OUS.SleepBars()
            end
        end)
    end
end)

xpBar:HookScript("OnLeave", function()
    -- Give them 0.5s to move their mouse from the XP Bar into the Favorites Frame before closing it
    if Session.favTimer then Session.favTimer:Cancel() end
    Session.favTimer = C_Timer.NewTimer(0.5, function()
        if not favFrame:IsMouseOver() and not xpBar:IsMouseOver() then
            favFrame:Hide()
            OUS.SleepBars()
        end
    end)
end)
