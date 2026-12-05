local ADDON_NAME, CF = ...

-- The Courier window: docked to the right of Blizzard's mail frame, which stays untouched.
local W = CF:RegisterModule("Window")
local Utils = CF.Utils
local L = CF.L

local WIDTH, HEIGHT = 360, 470
local ROW_H, ROWS = 22, 13
local LIST_TOP = -82

local win
local infoTicker
local toggle, UpdateToggle -- the "Courier" button on Blizzard's mail frame (SetUpBlizzard)
local rows = {}
local offset = 0
local visible = {}      -- filtered groups
W.selected = {}         -- [itemID] = units to send

---------------------------------------------------------------------------------------------------
-- Small picker list (own buttons; Blizzard's dropdown menus crashed the client: kb/gotchas.md#menu-crash)
---------------------------------------------------------------------------------------------------
local picker, catcher
local PICK_ROWS = 14

local function ClosePicker()
    if picker then picker:Hide() end
    if catcher then catcher:Hide() end
end

-- options = { { key =, label =, r =, g =, b = }, ... }; onPick(option)
local function OpenPicker(owner, options, onPick, emptyText)
    if not picker then
        catcher = CreateFrame("Button", "CourierForeverPickerCatcher", UIParent)
        catcher:SetAllPoints(UIParent)
        catcher:SetFrameStrata("FULLSCREEN")
        catcher:SetScript("OnClick", ClosePicker)
        picker = CreateFrame("Frame", "CourierForeverPicker", UIParent, "BackdropTemplate")
        picker:SetFrameStrata("FULLSCREEN_DIALOG")
        picker:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        picker:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
        picker.buttons = {}
        for i = 1, PICK_ROWS do
            local b = CreateFrame("Button", nil, picker)
            b:SetHeight(18)
            b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 18)
            b:SetPoint("RIGHT", -6, 0)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.text:SetPoint("LEFT", 4, 0)
            b.text:SetPoint("RIGHT", -4, 0)
            b.text:SetJustifyH("LEFT")
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 0.82, 0, 0.15)
            picker.buttons[i] = b
        end
        picker.empty = picker:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        picker.empty:SetPoint("TOPLEFT", 10, -8)
        picker.empty:SetPoint("RIGHT", -10, 0)
        picker.empty:SetJustifyH("LEFT")
    end
    local n = math.min(#options, PICK_ROWS)
    for i, b in ipairs(picker.buttons) do
        local o = options[i]
        if o and i <= n then
            b.text:SetText(o.label)
            b.text:SetTextColor(o.r or 1, o.g or 1, o.b or 1)
            b:SetScript("OnClick", function()
                ClosePicker()
                onPick(o)
            end)
            b:Show()
        else
            b:Hide()
        end
    end
    if n == 0 then
        picker.empty:SetText(emptyText or "")
        picker.empty:Show()
    else
        picker.empty:Hide()
    end
    picker:SetSize(math.max(owner:GetWidth(), 200), n == 0 and 44 or (12 + n * 18))
    picker:ClearAllPoints()
    picker:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
    catcher:Show()
    picker:Show()
end

---------------------------------------------------------------------------------------------------
-- Filtering and refresh
---------------------------------------------------------------------------------------------------
local function CategoryLabel(key) return L["CAT_" .. key] end

local function Filter()
    local text = win and strtrim(win.search:GetText() or ""):lower() or ""
    local cat = CF.db.category or "ALL"
    visible = {}
    for _, g in ipairs(CF.Inbox.groups) do
        local okCat = (cat == "ALL") or (g.category == cat) or (cat == "EXPIRING" and g.urgent > 0)
        local okText = (text == "") or (g.name:lower():find(text, 1, true) ~= nil)
        if okCat and okText then visible[#visible + 1] = g end
    end
    local maxOffset = math.max(0, #visible - ROWS)
    if offset > maxOffset then offset = maxOffset end
end

-- Drop selections for items that left the mailbox; clamp amounts to what's there.
local function CleanSelection()
    for id, qty in pairs(W.selected) do
        local g = CF.Inbox.byID[id]
        if not g then
            W.selected[id] = nil
        elseif qty > g.count then
            W.selected[id] = g.count
        end
    end
end

local function UpdateRows()
    for i, row in ipairs(rows) do
        local g = visible[offset + i]
        row.group = g
        if g then
            row.icon:SetTexture(g.icon)
            row.name:SetText(g.name)
            row.name:SetTextColor(Utils.QualityColor(g.quality))
            row.count:SetText(string.format(L["ROW_COUNT"], g.count))
            local sel = W.selected[g.itemID]
            row.check:SetChecked(sel ~= nil)
            if sel then
                row.qty:Show()
                if not row.qty:HasFocus() then row.qty:SetText(tostring(sel)) end
            else
                row.qty:Hide()
            end
            -- Expiring soon: red-tinted row + "15 in 2d" (units in mail that expires within the warning window)
            if g.urgent > 0 then
                row.days:SetText(string.format(L["ROW_EXPIRING"], g.urgent, math.max(0, math.floor(g.minDays or 0))))
                row.days:Show()
                row.urgentBg:Show()
            else
                row.days:Hide()
                row.urgentBg:Hide()
            end
            row:Show()
        else
            row:Hide()
        end
    end
    -- Scroll bar
    local total = #visible
    local sb = win.scrollBar
    if total > ROWS then
        local track = ROWS * ROW_H
        local h = math.max(20, track * ROWS / total)
        local y = (track - h) * offset / (total - ROWS)
        sb.thumb:SetHeight(h)
        sb.thumb:ClearAllPoints()
        sb.thumb:SetPoint("TOP", sb, "TOP", 0, -y)
        sb:Show()
    else
        sb:Hide()
    end
    if not CF.Inbox.isOpen then
        win.empty:SetText(L["LOADING"])
        win.empty:Show()
    elseif #CF.Inbox.groups == 0 then
        win.empty:SetText(L["EMPTY"])
        win.empty:Show()
    elseif total == 0 then
        win.empty:SetText(L["EMPTY_FILTER"])
        win.empty:Show()
    else
        win.empty:Hide()
    end
end

-- Top line: expiring items, skipped COD/GM mail, mail not loaded yet (the server sends more about once a minute).
local function UpdateInfo()
    local inbox = CF.Inbox
    local info = {}
    if inbox.urgentItems > 0 then
        info[#info + 1] = "|cffFF5555" .. string.format(L["INFO_EXPIRING"], inbox.urgentItems,
            CF.db.expiryWarnDays or 3) .. "|r"
    end
    if inbox.skipped > 0 then info[#info + 1] = string.format(L["SKIPPED"], inbox.skipped) end
    local more = inbox.isOpen and inbox:MoreMailIn()
    if more then
        local when = (more == 0 or inbox.fetching) and L["MORE_NOW"] or string.format(L["MORE_IN"], more)
        info[#info + 1] = string.format(L["MAILS_SHOWN"], inbox.shown, inbox.total, when)
    end
    win.info:SetText(table.concat(info, "  ·  "))
end

local function UpdateFooter()
    UpdateInfo()

    local job = CF.Dispatcher.job
    if job then
        win.summary:SetText(job.status or "")
        win.summary:SetTextColor(1, 0.82, 0)
        win.send:SetText(L["STOP"])
        win.send:Enable()
        return
    end
    win.send:SetText(L["SEND"])
    local plan = CF.Dispatcher:Plan(win.to:GetText(), W.selected)
    W.plan = plan
    if plan.count == 0 and CF.Dispatcher.lastResult then
        win.summary:SetText(CF.Dispatcher.lastResult)
        win.summary:SetTextColor(1, 1, 1)
    elseif plan.count == 0 then
        win.summary:SetText(L["SUMMARY_NONE"])
        win.summary:SetTextColor(0.7, 0.7, 0.7)
    else
        local text = string.format(L["SUMMARY"], plan.count, plan.stacks, plan.mails, Utils.Money(plan.postage), plan.free)
        if plan.leftoverUnits > 0 then
            text = text .. " " .. string.format(L["SUMMARY_LEFTOVER"], plan.leftoverUnits)
        end
        if plan.problem then
            text = text .. "\n|cffFF4444" .. plan.problem .. "|r"
        end
        win.summary:SetText(text)
        win.summary:SetTextColor(1, 1, 1)
    end
    if plan.problem then win.send:Disable() else win.send:Enable() end
end

function W:Refresh()
    if not (win and win:IsShown()) then return end
    CleanSelection()
    Filter()
    UpdateRows()
    win.catButton:SetText(CategoryLabel(CF.db.category or "ALL"))
    UpdateFooter()
end

---------------------------------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------------------------------
local function Select(g, on)
    if on then
        W.selected[g.itemID] = W.selected[g.itemID] or g.count
    else
        W.selected[g.itemID] = nil
    end
end

local function RowOnEnter(row)
    local g = row.group
    if not g then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if g.link then GameTooltip:SetHyperlink(g.link) else GameTooltip:SetText(g.name) end
    GameTooltip:AddLine(string.format(L["TIP_MAILS"], g.mails, g.stacks), 0.8, 0.8, 0.8)
    if g.urgent > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format(L["TIP_EXPIRING_HEADER"], g.urgent), 1, 0.33, 0.33)
        local list = {}
        for _, e in ipairs(g.entries) do
            if CF.Inbox:IsUrgent(e.days) then list[#list + 1] = e end
        end
        table.sort(list, function(a, b) return a.days < b.days end)
        for i, e in ipairs(list) do
            if i > 8 then
                GameTooltip:AddLine(string.format(L["TIP_MORE"], #list - 8), 0.7, 0.7, 0.7)
                break
            end
            GameTooltip:AddDoubleLine(string.format(L["TIP_MAIL_LINE"], tostring(e.subject or "?"),
                tostring(e.sender or "?")), string.format(L["TIP_MAIL_RIGHT"], e.count,
                math.max(0, math.floor(e.days))), 1, 1, 1, 1, 0.33, 0.33)
        end
    elseif g.minDays then
        GameTooltip:AddLine(string.format(L["TIP_EXPIRES"], math.max(0, math.floor(g.minDays))), 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function BuildRow(i)
    local row = CreateFrame("Button", "CourierForeverRow" .. i, win)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", win, "TOPLEFT", 10, LIST_TOP - (i - 1) * ROW_H)
    row:SetPoint("RIGHT", win, "RIGHT", -16, 0)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    row.urgentBg = row:CreateTexture(nil, "BACKGROUND")
    row.urgentBg:SetAllPoints()
    row.urgentBg:SetColorTexture(0.85, 0.1, 0.1, 0.22)
    row.urgentBg:Hide()

    row.check = CreateFrame("CheckButton", "CourierForeverRow" .. i .. "Check", row, "UICheckButtonTemplate")
    row.check:SetSize(22, 22)
    row.check:SetPoint("LEFT", 0, 0)
    row.check:SetScript("OnClick", function(self)
        if row.group then Select(row.group, self:GetChecked()) end
        W:Refresh()
    end)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", row.check, "RIGHT", 2, 0)

    row.qty = CreateFrame("EditBox", "CourierForeverRow" .. i .. "Qty", row, "InputBoxTemplate")
    row.qty:SetSize(40, 18)
    row.qty:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.qty:SetAutoFocus(false)
    row.qty:SetNumeric(true)
    row.qty:SetMaxLetters(5)
    row.qty:SetScript("OnTextChanged", function(self, userInput)
        if not userInput or not row.group then return end
        local n = tonumber(self:GetText())
        if n and n > 0 then
            W.selected[row.group.itemID] = math.min(n, row.group.count)
            UpdateFooter()
        end
    end)
    row.qty:SetScript("OnEditFocusLost", function() W:Refresh() end)
    row.qty:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.qty:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["TIP_QTY"], 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    row.qty:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetPoint("RIGHT", row, "RIGHT", -50, 0)
    row.count:SetWidth(44)
    row.count:SetJustifyH("RIGHT")

    row.days = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.days:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
    row.days:SetTextColor(1, 0.27, 0.27)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.days, "LEFT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:SetScript("OnClick", function()
        if row.group then
            Select(row.group, W.selected[row.group.itemID] == nil)
            W:Refresh()
        end
    end)
    row:SetScript("OnEnter", RowOnEnter)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = row
end

local function SetOffset(n)
    local maxOffset = math.max(0, #visible - ROWS)
    n = math.min(maxOffset, math.max(0, math.floor(n + 0.5)))
    if n ~= offset then
        offset = n
        UpdateRows()
    end
end

local function Scroll(delta)
    SetOffset(offset - delta * 3)
end

local function CursorY(frame)
    local _, y = GetCursorPosition()
    if type(y) ~= "number" then return nil end
    return y / frame:GetEffectiveScale()
end

-- Scroll bar: drag the thumb, or click the track to page up/down.
local function BuildScrollBar()
    local sb = CreateFrame("Button", "CourierForeverScrollBar", win)
    sb:SetWidth(10)
    sb:SetHeight(ROWS * ROW_H)
    sb:SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, LIST_TOP)
    local bg = sb:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.06)

    local thumb = CreateFrame("Button", "CourierForeverScrollThumb", sb)
    thumb:SetWidth(10)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetPoint("TOPLEFT", 2, 0)
    thumb.tex:SetPoint("BOTTOMRIGHT", -2, 0)
    thumb.tex:SetColorTexture(1, 0.82, 0, 0.5)
    thumb:SetScript("OnEnter", function(self) self.tex:SetColorTexture(1, 0.82, 0, 0.9) end)
    thumb:SetScript("OnLeave", function(self) self.tex:SetColorTexture(1, 0.82, 0, 0.5) end)

    local function DragUpdate(self)
        local y = CursorY(self)
        if not y or not self.drag then return end
        local range = sb:GetHeight() - self:GetHeight()
        if range <= 0 then return end
        SetOffset(self.drag.offset + (self.drag.y - y) * (#visible - ROWS) / range)
    end
    thumb:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local y = CursorY(self)
        if not y then return end
        self.drag = { y = y, offset = offset }
        self:SetScript("OnUpdate", DragUpdate)
    end)
    local function StopDrag(self)
        self.drag = nil
        self:SetScript("OnUpdate", nil)
    end
    thumb:SetScript("OnMouseUp", StopDrag)
    thumb:SetScript("OnHide", StopDrag)

    sb:SetScript("OnMouseDown", function(self)
        local y, top = CursorY(self), thumb:GetTop()
        if not y or not top then return end
        if y > top then SetOffset(offset - (ROWS - 1)) else SetOffset(offset + (ROWS - 1)) end
    end)
    sb.thumb = thumb
    sb.SetOffset = SetOffset -- for tests
    return sb
end

local function RecipientOptions()
    local list = {}
    for _, r in ipairs(CF.Roster:GetRecipients()) do
        local c = r.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[r.class]
        list[#list + 1] = {
            key = r.name, label = r.own and r.name or (r.name .. "  |cff888888(typed)|r"),
            r = c and c.r, g = c and c.g, b = c and c.b,
        }
    end
    return list
end

local function CategoryOptions()
    local list = {}
    for _, c in ipairs(CF.Categories) do
        if not c.hidden then list[#list + 1] = { key = c.key, label = CategoryLabel(c.key) } end
    end
    return list
end

local function Build()
    win = CreateFrame("Frame", "CourierForeverWindow", UIParent, "BasicFrameTemplateWithInset")
    win:SetSize(WIDTH, HEIGHT)
    win:SetFrameStrata("HIGH")
    win:EnableMouse(true)
    win.TitleText:SetText(L["ADDON_TITLE"])
    win:SetClampedToScreen(true)
    win:SetScript("OnHide", function()
        ClosePicker()
        if infoTicker then infoTicker:Cancel() end
        infoTicker = nil
        UpdateToggle()
    end)
    win:SetScript("OnShow", function() UpdateToggle() end)
    -- Closing Courier with its own X counts as "keep it closed" (the Courier button brings it back)
    if win.CloseButton then
        win.CloseButton:HookScript("OnClick", function() CF.db.autoOpen = false end)
    end

    win.search = CreateFrame("EditBox", "CourierForeverSearch", win, "SearchBoxTemplate")
    win.search:SetSize(190, 20)
    win.search:SetPoint("TOPLEFT", 16, -32)
    win.search:SetAutoFocus(false)
    win.search:HookScript("OnTextChanged", function()
        offset = 0
        W:Refresh()
    end)

    win.catButton = CreateFrame("Button", "CourierForeverCategory", win, "UIPanelButtonTemplate")
    win.catButton:SetSize(130, 22)
    win.catButton:SetPoint("TOPRIGHT", -12, -31)
    win.catButton:SetScript("OnClick", function(self)
        OpenPicker(self, CategoryOptions(), function(o)
            CF.db.category = o.key
            offset = 0
            W:Refresh()
        end)
    end)

    win.all = CreateFrame("CheckButton", "CourierForeverSelectAll", win, "UICheckButtonTemplate")
    win.all:SetSize(22, 22)
    win.all:SetPoint("TOPLEFT", 10, -56)
    win.all.label = win.all:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    win.all.label:SetPoint("LEFT", win.all, "RIGHT", 2, 0)
    win.all.label:SetText(L["SELECT_ALL"])
    win.all:SetScript("OnClick", function(self)
        for _, g in ipairs(visible) do Select(g, self:GetChecked()) end
        W:Refresh()
    end)
    win.all:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["SELECT_ALL_TIP"], 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    win.all:SetScript("OnLeave", function() GameTooltip:Hide() end)

    win.info = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    win.info:SetPoint("LEFT", win.all.label, "RIGHT", 12, 0)
    win.info:SetPoint("RIGHT", win, "RIGHT", -14, 0)
    win.info:SetJustifyH("RIGHT")

    for i = 1, ROWS do BuildRow(i) end

    win.empty = win:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    win.empty:SetPoint("TOP", win, "TOP", 0, LIST_TOP - 20)

    win.scrollBar = BuildScrollBar()

    win:EnableMouseWheel(true)
    win:SetScript("OnMouseWheel", function(_, delta) Scroll(delta) end)

    -- Footer: recipient, summary, send
    local footerTop = LIST_TOP - ROWS * ROW_H - 10
    win.toLabel = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    win.toLabel:SetPoint("TOPLEFT", 16, footerTop - 4)
    win.toLabel:SetText(L["TO"])

    win.to = CreateFrame("EditBox", "CourierForeverTo", win, "InputBoxTemplate")
    win.to:SetSize(200, 20)
    win.to:SetPoint("LEFT", win.toLabel, "RIGHT", 10, 0)
    win.to:SetAutoFocus(false)
    win.to:SetMaxLetters(77)
    win.to:SetScript("OnTextChanged", function() UpdateFooter() end)
    win.to:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    win.to:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["TO_TIP"], 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    win.to:SetScript("OnLeave", function() GameTooltip:Hide() end)

    win.toPick = CreateFrame("Button", "CourierForeverToPick", win, "UIPanelButtonTemplate")
    win.toPick:SetSize(26, 22)
    win.toPick:SetPoint("LEFT", win.to, "RIGHT", 4, 0)
    win.toPick:SetText("v")
    win.toPick:SetScript("OnClick", function()
        OpenPicker(win.to, RecipientOptions(), function(o)
            win.to:SetText(o.key)
            win.to:ClearFocus()
            UpdateFooter()
        end, L["NO_RECIPIENTS"])
    end)

    win.summary = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    win.summary:SetPoint("TOPLEFT", 16, footerTop - 32)
    win.summary:SetPoint("RIGHT", win, "RIGHT", -14, 0)
    win.summary:SetJustifyH("LEFT")
    win.summary:SetJustifyV("TOP")
    win.summary:SetHeight(44)

    win.send = CreateFrame("Button", "CourierForeverSend", win, "UIPanelButtonTemplate")
    win.send:SetSize(120, 24)
    win.send:SetPoint("BOTTOMRIGHT", -12, 12)
    win.send:SetScript("OnClick", function()
        if CF.Dispatcher.job then
            CF.Dispatcher:Stop(L["STOP_USER"])
            return
        end
        local plan = CF.Dispatcher:Plan(win.to:GetText(), W.selected)
        if CF.Dispatcher:Start(plan) then
            CF.Roster:SetLastRecipient(plan.recipient)
            W.selected = {}
        end
        W:Refresh()
    end)

    win:Hide()
end

---------------------------------------------------------------------------------------------------
-- Show / hide
---------------------------------------------------------------------------------------------------
-- Dock next to Blizzard's mail frame, or next to an opened mail (Blizzard places OpenMailFrame 46 px right of
-- MailFrame, under Courier [in-game 2026-12-05]). Clamped to the screen so a narrow screen can't push it off.
local function Dock()
    if not win then return end
    win:ClearAllPoints()
    if OpenMailFrame and OpenMailFrame:IsShown() then
        win:SetPoint("TOPLEFT", OpenMailFrame, "TOPRIGHT", 4, 0)
    elseif MailFrame then
        win:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
    else
        win:SetPoint("CENTER")
    end
end

function UpdateToggle()
    if not toggle then return end
    if W:IsShown() then toggle:LockHighlight() else toggle:UnlockHighlight() end
end

-- Show/hide by the player (button, /courier, Courier's X): remembered for the next mailbox visit.
function W:Toggle()
    if W:IsShown() then
        W:Hide()
        CF.db.autoOpen = false
    else
        W:Show()
        CF.db.autoOpen = true
    end
end

-- Once, when the mail frame exists: a "Courier" button beside Blizzard's Inbox / Send Mail tabs, and re-docking
-- when a mail is opened or closed. Only HookScript and a child button: Blizzard's own scripts stay untouched.
local blizzardSetUp = false
local function SetUpBlizzard()
    if blizzardSetUp or not MailFrame then return end
    blizzardSetUp = true
    if OpenMailFrame and OpenMailFrame.HookScript then
        OpenMailFrame:HookScript("OnShow", Dock)
        OpenMailFrame:HookScript("OnHide", Dock)
    end
    toggle = CreateFrame("Button", "CourierForeverToggle", MailFrame, "UIPanelButtonTemplate")
    toggle:SetSize(90, 22)
    if MailFrameTab2 then
        toggle:SetPoint("LEFT", MailFrameTab2, "RIGHT", 6, 2)
    else
        toggle:SetPoint("TOPRIGHT", MailFrame, "BOTTOMRIGHT", -6, -4)
    end
    toggle:SetText(L["ADDON_TITLE"])
    toggle:SetScript("OnClick", function() W:Toggle() end)
    toggle:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["TOGGLE_TIP"], 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)
    UpdateToggle()
end

function W:Show()
    if not win then Build() end
    Dock()
    if strtrim(win.to:GetText() or "") == "" then
        win.to:SetText(CF.Roster:LastRecipient() or "")
    end
    win:Show()
    W:Refresh()
    -- Once a second: the "more mail in Ns" countdown, and fetch the rest of the mail when the server allows.
    if not infoTicker then
        infoTicker = C_Timer.NewTicker(1, function()
            CF.Inbox:FetchMoreIfAllowed()
            if win:IsShown() then UpdateInfo() end
        end)
    end
end

function W:Hide()
    if win then win:Hide() end
end

function W:IsShown()
    return win ~= nil and win:IsShown()
end

function W:GetFrame() return win end

local function OnEvent(_, event)
    if event == "MAIL_SHOW" then
        SetUpBlizzard()
        if CF.db.autoOpen then W:Show() end
        UpdateToggle()
    elseif event == "MAIL_CLOSED" then
        W:Hide()
    end
end

function W:OnInitialize()
    CF.Inbox:OnChange(function() W:Refresh() end)
    CF.Inbox:OnClosed(function() W:Hide() end)
    CF.Dispatcher:OnChange(function() W:Refresh() end)
    CF:AddCommand("", function()
        if not (MailFrame and MailFrame:IsShown()) then
            CF:Print(L["NEED_MAILBOX"])
        else
            W:Toggle()
        end
    end)
    CF:AddCommand("auto", function(rest)
        rest = strtrim(rest or ""):lower()
        if rest == "on" then
            CF.db.autoOpen = true
        elseif rest == "off" then
            CF.db.autoOpen = false
        else
            CF.db.autoOpen = not CF.db.autoOpen
        end
        CF:Print(L["AUTO_SET"], CF.db.autoOpen and L["ON"] or L["OFF"])
    end)
end

function W:OnEnable()
    local f = CreateFrame("Frame", "CF_WindowEvents")
    f:RegisterEvent("MAIL_SHOW")
    f:RegisterEvent("MAIL_CLOSED")
    f:SetScript("OnEvent", OnEvent)
end
