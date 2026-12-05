local ADDON_NAME, CF = ...

-- The Courier window, in Bulwark's look (UI/Kit.lua). Two modes:
--   live:     at a mailbox; docked right of Blizzard's mail frame (or of an opened mail); tick, pick, send.
--   snapshot: anywhere else; read-only view of a character's mailbox as last seen (Modules/Snapshot.lua),
--             with a character picker in the banner; movable.
local W = CF:RegisterModule("Window")
local Utils, Kit = CF.Utils, CF.Kit
local C = Kit.C
local L = CF.L

local WIDTH, HEIGHT = 390, 548
local BANNER_H = 56
local ROW_H, ROWS = 24, 13
local LIST_TOP = -(BANNER_H + 68)
local FOOTER_H = 96

local win
local infoTicker
local toggle, UpdateToggle -- the "Courier" button on Blizzard's mail frame (SetUpBlizzard)
local rows = {}
local offset = 0
local visible = {}         -- filtered groups
local src                  -- the data shown: CF.Inbox (live) or a snapshot view
W.selected = {}            -- [itemID] = units to send (live mode)
W.viewChar = nil           -- whose snapshot is shown away from a mailbox

local function Live() return CF.Inbox.isOpen end

-- Data for this refresh: the live inbox, or the chosen character's snapshot (days recomputed from now).
local function Resolve()
    if Live() then
        src = CF.Inbox
        return src
    end
    local list = CF.Snapshot:List()
    local valid = false
    for _, s in ipairs(list) do if s.name == W.viewChar then valid = true end end
    if not valid then
        W.viewChar = nil
        for _, s in ipairs(list) do if s.name == CF.me then W.viewChar = s.name end end
        W.viewChar = W.viewChar or (list[1] and list[1].name)
    end
    src = W.viewChar and CF.Snapshot:View(W.viewChar) or nil
    return src
end

local function Ago(at)
    local s = time() - (at or time())
    if s < 90 then return L["AGO_NOW"] end
    if s < 3600 then return string.format(L["AGO_MIN"], math.floor(s / 60)) end
    if s < 86400 then return string.format(L["AGO_HOURS"], math.floor(s / 3600)) end
    return string.format(L["AGO_DAYS"], math.floor(s / 86400))
end

---------------------------------------------------------------------------------------------------
-- Filtering and refresh
---------------------------------------------------------------------------------------------------
local function CategoryLabel(key) return L["CAT_" .. key] end

local function Filter()
    local text = strtrim(win.search:GetText() or ""):lower()
    local cat = CF.db.category or "ALL"
    visible = {}
    for _, g in ipairs(src and src.groups or {}) do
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

local function PaintRow(row)
    local g = row.group
    local sel = Live() and g and W.selected[g.itemID]
    local urgent = g and g.urgent > 0
    if sel then
        row.bg:SetColorTexture(C.selected[1], C.selected[2], C.selected[3], C.selected[4])
    elseif urgent then
        row.bg:SetColorTexture(C.redBg[1], C.redBg[2], C.redBg[3], C.redBg[4])
    else
        row.bg:SetColorTexture(0, 0, 0, 0)
    end
    row.marker:SetShown(sel or urgent)
    local m = sel and C.gold or C.red
    row.marker:SetColorTexture(m[1], m[2], m[3], 1)
end

local function UpdateRows()
    local live = Live()
    for i, row in ipairs(rows) do
        local g = visible[offset + i]
        row.group = g
        if g then
            row.icon:SetTexture(g.icon)
            row.name:SetText(g.name)
            row.name:SetTextColor(Utils.QualityColor(g.quality))
            row.count:SetText(string.format(L["ROW_COUNT"], g.count))
            local sel = live and W.selected[g.itemID]
            row.check:SetShown(live)
            row.check:SetChecked(sel ~= nil and sel ~= false)
            if sel then
                row.qty:Show()
                if not row.qty.focused then row.qty:SetText(tostring(sel)) end
            else
                row.qty:Hide()
            end
            row.icon:ClearAllPoints()
            row.icon:SetPoint("LEFT", row, "LEFT", live and 26 or 8, 0)
            if g.urgent > 0 then
                row.days:SetText(string.format(L["ROW_EXPIRING"], g.urgent, math.max(0, math.floor(g.minDays or 0))))
                row.days:Show()
            else
                row.days:Hide()
            end
            PaintRow(row)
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
    local empty
    if not src then
        empty = L["NO_SNAPSHOT"]
    elseif live and not CF.Inbox.scanned then
        empty = L["LOADING"]
    elseif #src.groups == 0 then
        empty = L["EMPTY"]
    elseif total == 0 then
        empty = L["EMPTY_FILTER"]
    end
    win.empty:SetText(empty or "")
    win.empty:SetShown(empty ~= nil)
end

-- Top line: expiring items, skipped COD/GM mail, mail not loaded yet (the server sends more about once a minute).
local function UpdateInfo()
    local info = {}
    if src and src.urgentItems > 0 then
        info[#info + 1] = "|cffFF5555" .. string.format(L["INFO_EXPIRING"], src.urgentItems,
            CF.db.expiryWarnDays or 3) .. "|r"
    end
    if src and src.skipped > 0 then info[#info + 1] = string.format(L["SKIPPED"], src.skipped) end
    if Live() then
        local more = CF.Inbox:MoreMailIn()
        if more then
            local when = (more == 0 or CF.Inbox.fetching) and L["MORE_NOW"] or string.format(L["MORE_IN"], more)
            info[#info + 1] = string.format(L["MAILS_SHOWN"], CF.Inbox.shown, CF.Inbox.total, when)
        end
    elseif src and src.total > src.shown then
        info[#info + 1] = string.format(L["MAILS_SEEN"], src.shown, src.total)
    end
    win.info:SetText(table.concat(info, "  ·  "))
end

local function UpdateBanner()
    -- The info line takes the rest of the header row: after "All" (live) or after the character picker (snapshot).
    win.info:ClearAllPoints()
    win.info:SetPoint("TOPRIGHT", -14, -BANNER_H - 46)
    win.info:SetPoint("LEFT", Live() and win.allLabel or win.charPick, "RIGHT", 10, 0)
    if Live() then
        win.subtitle:SetText(string.format(L["SUB_LIVE"], CF.me or "?"))
        win.charPick:Hide()
    else
        if src then
            win.subtitle:SetText(string.format(L["SUB_SNAPSHOT"], Ago(src.at)))
        else
            win.subtitle:SetText(L["SUB_NONE"])
        end
        win.charPick:Refresh()
        win.charPick:SetShown(src ~= nil)
    end
end

local function UpdateFooter()
    UpdateInfo()
    local live = Live()
    win.liveFooter:SetShown(live)
    win.note:SetShown(not live)
    if not live then
        if src and Utils.SameName(src.owner, CF.me) then
            win.note:SetText(L["NOTE_SNAPSHOT_ME"])
        elseif src then
            win.note:SetText(string.format(L["NOTE_SNAPSHOT_OTHER"], src.owner))
        else
            win.note:SetText(L["NOTE_NONE"])
        end
        return
    end
    local job = CF.Dispatcher.job
    if job then
        win.summary:SetText(job.status or "")
        Kit.SetTextColor(win.summary, C.goldText)
        win.send:SetLabel(L["STOP"])
        win.send:SetActive(true)
        return
    end
    win.send:SetLabel(L["SEND"])
    local plan = CF.Dispatcher:Plan(win.to:GetText(), W.selected)
    W.plan = plan
    if plan.count == 0 and CF.Dispatcher.lastResult then
        win.summary:SetText(CF.Dispatcher.lastResult)
        Kit.SetTextColor(win.summary, C.text)
    elseif plan.count == 0 then
        win.summary:SetText(L["SUMMARY_NONE"])
        Kit.SetTextColor(win.summary, C.muted)
    else
        local text = string.format(L["SUMMARY"], plan.count, plan.stacks, plan.mails, Utils.Money(plan.postage), plan.free)
        if plan.leftoverUnits > 0 then
            text = text .. " " .. string.format(L["SUMMARY_LEFTOVER"], plan.leftoverUnits)
        end
        if plan.problem then
            text = text .. "\n|cffFF5555" .. plan.problem .. "|r"
        end
        win.summary:SetText(text)
        Kit.SetTextColor(win.summary, C.text)
    end
    win.send:SetActive(not plan.problem)
end

function W:Refresh()
    if not (win and win:IsShown()) then return end
    Resolve()
    if Live() then CleanSelection() end
    Filter()
    UpdateRows()
    win.all:SetShown(Live())
    win.allLabel:SetShown(Live())
    win.search:UpdatePlaceholder()
    win.catButton:Refresh()
    UpdateBanner()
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
    row:SetPoint("RIGHT", win, "RIGHT", -20, 0)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0, 0, 0, 0)
    Kit.Fill(row, C.hover, "HIGHLIGHT")
    row.marker = row:CreateTexture(nil, "ARTWORK")
    row.marker:SetPoint("TOPLEFT")
    row.marker:SetPoint("BOTTOMLEFT")
    row.marker:SetWidth(2)

    row.check = Kit.Check(row, "CourierForeverRow" .. i .. "Check", function(on)
        if row.group then Select(row.group, on) end
        W:Refresh()
    end)
    row.check:SetPoint("LEFT", 6, 0)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", 26, 0)

    row.qty = Kit.EditBox(row, 46, "CourierForeverRow" .. i .. "Qty")
    row.qty:SetHeight(18)
    row.qty:SetTextInsets(6, 6, 0, 0)
    row.qty:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.qty:SetNumeric(true)
    row.qty:SetMaxLetters(5)
    row.qty:SetJustifyH("RIGHT")
    row.qty:HookScript("OnTextChanged", function(self, userInput)
        if not userInput or not row.group then return end
        local n = tonumber(self:GetText())
        if n and n > 0 then
            W.selected[row.group.itemID] = math.min(n, row.group.count)
            UpdateFooter()
        end
    end)
    row.qty:HookScript("OnEditFocusLost", function() W:Refresh() end)
    Kit.Tooltip(row.qty, L["TIP_QTY_TITLE"], L["TIP_QTY"])

    row.count = Kit.Text(row, 11, C.muted)
    row.count:SetPoint("RIGHT", row, "RIGHT", -54, 0)
    row.count:SetWidth(48)
    row.count:SetJustifyH("RIGHT")

    row.days = Kit.Text(row, 11, C.red)
    row.days:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
    row.days:SetJustifyH("RIGHT")

    row.name = Kit.Text(row, 12)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row.days, "LEFT", -4, 0)
    row.name:SetWordWrap(false)

    row:SetScript("OnClick", function()
        if row.group and Live() then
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

local function CursorY(frame)
    local _, y = GetCursorPosition()
    if type(y) ~= "number" then return nil end
    return y / frame:GetEffectiveScale()
end

-- Scroll bar: drag the thumb, or click the track to page up/down.
local function BuildScrollBar()
    local sb = CreateFrame("Button", "CourierForeverScrollBar", win)
    sb:SetWidth(8)
    sb:SetHeight(ROWS * ROW_H)
    sb:SetPoint("TOPRIGHT", win, "TOPRIGHT", -7, LIST_TOP)
    Kit.Fill(sb, C.line)
    local thumb = CreateFrame("Button", "CourierForeverScrollThumb", sb)
    thumb:SetWidth(8)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetPoint("TOPLEFT", 1, 0)
    thumb.tex:SetPoint("BOTTOMRIGHT", -1, 0)
    thumb.tex:SetColorTexture(C.goldDim[1], C.goldDim[2], C.goldDim[3], C.goldDim[4])
    thumb:SetScript("OnEnter", function(self) self.tex:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1) end)
    thumb:SetScript("OnLeave", function(self)
        self.tex:SetColorTexture(C.goldDim[1], C.goldDim[2], C.goldDim[3], C.goldDim[4])
    end)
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
    return sb
end

local function RecipientOptions()
    local list = {}
    for _, r in ipairs(CF.Roster:GetRecipients()) do
        local c = r.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[r.class]
        list[#list + 1] = {
            key = r.name, label = r.own and r.name or (r.name .. "  |cff888888" .. L["TYPED"] .. "|r"),
            color = c and { c.r, c.g, c.b } or nil,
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

local function CharacterOptions()
    local list = {}
    for _, s in ipairs(CF.Snapshot:List()) do
        local c = s.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[s.class]
        list[#list + 1] = {
            key = s.name, label = s.name .. "  |cff888888" .. Ago(s.at) .. "|r", short = s.name,
            color = c and { c.r, c.g, c.b } or nil,
        }
    end
    return list
end

local function SaveBrowsePosition()
    local left, top = win:GetLeft(), win:GetTop()
    if left and top then CF.db.browsePos = { left, top } end
end

local function Build()
    win = CreateFrame("Frame", "CourierForeverWindow", UIParent)
    win:Hide()
    win:SetSize(WIDTH, HEIGHT)
    win:SetFrameStrata("HIGH")
    win:SetToplevel(true)
    win:SetClampedToScreen(true)
    win:SetMovable(true)
    win:EnableMouse(true)
    Kit.Fill(win, C.bg)
    Kit.Border(win, C.goldDim, "OVERLAY")
    table.insert(UISpecialFrames, "CourierForeverWindow") -- Esc closes it

    -- Banner: logo, name, mode line; character picker (snapshot mode); close. Drag handle away from a mailbox.
    local banner = CreateFrame("Frame", nil, win)
    banner:SetPoint("TOPLEFT", 1, -1)
    banner:SetPoint("TOPRIGHT", -1, -1)
    banner:SetHeight(BANNER_H)
    Kit.Gradient(Kit.Fill(banner, C.bannerBot), "VERTICAL", C.bannerBot, C.bannerTop)
    banner:EnableMouse(true)
    banner:RegisterForDrag("LeftButton")
    banner:SetScript("OnDragStart", function() if not Live() then win:StartMoving() end end)
    banner:SetScript("OnDragStop", function()
        win:StopMovingOrSizing()
        if not Live() then SaveBrowsePosition() end
    end)
    win.banner = banner

    local logo = banner:CreateTexture(nil, "ARTWORK")
    logo:SetSize(40, 40)
    logo:SetPoint("LEFT", 10, 0)
    logo:SetTexture(Kit.MEDIA .. "icon")
    local title = Kit.Text(banner, 20, C.goldText)
    title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -3)
    title:SetText(L["ADDON_TITLE"])
    win.subtitle = Kit.Text(banner, 11, C.muted)
    win.subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 1, -3)

    local close = CreateFrame("Button", "CourierForeverClose", banner, "UIPanelCloseButtonNoScripts")
    close:SetPoint("TOPRIGHT", -4, -4)
    close:SetScript("OnClick", function()
        win:Hide()
        if Live() then CF.db.autoOpen = false end -- closed by the player at a mailbox: stays closed next time
    end)

    Kit.FadeLine(win, -BANNER_H - 1, C.gold)

    -- Toolbar: search, category
    win.search = Kit.EditBox(win, 196, "CourierForeverSearch", L["SEARCH"], true)
    win.search:SetPoint("TOPLEFT", 12, -BANNER_H - 12)
    win.search:HookScript("OnTextChanged", function()
        offset = 0
        W:Refresh()
    end)
    function win.search:OnCleared()
        offset = 0
        W:Refresh()
    end
    win.catButton = Kit.Dropdown(win, 156, CategoryOptions, function() return CF.db.category or "ALL" end,
        function(key)
            CF.db.category = key
            offset = 0
            W:Refresh()
        end, "CourierForeverCategory")
    win.catButton:SetPoint("TOPRIGHT", -12, -BANNER_H - 11)

    -- Header row: select all, info
    win.all = Kit.Check(win, "CourierForeverSelectAll", function(on)
        for _, g in ipairs(visible) do Select(g, on) end
        W:Refresh()
    end)
    win.all:SetPoint("TOPLEFT", 16, -BANNER_H - 44)
    Kit.Tooltip(win.all, L["SELECT_ALL"], L["SELECT_ALL_TIP"])
    win.allLabel = Kit.Text(win, 11, C.muted)
    win.allLabel:SetPoint("LEFT", win.all, "RIGHT", 6, 0)
    win.allLabel:SetText(L["SELECT_ALL"])
    -- Snapshot mode: whose mailbox, in the header row (the live mode's "All" row) [in-game 2026-12-05: in the banner
    -- it collided with the title and the close button].
    win.charPick = Kit.Dropdown(win, 196, CharacterOptions, function() return W.viewChar end, function(key)
        W.viewChar = key
        offset = 0
        W:Refresh()
    end, "CourierForeverCharacter", 240)
    win.charPick:SetHeight(22)
    win.charPick:SetPoint("TOPLEFT", 12, -BANNER_H - 41)
    win.charPick:Hide()

    win.info = Kit.Text(win, 11, C.muted)
    win.info:SetPoint("TOPRIGHT", -14, -BANNER_H - 46)
    win.info:SetJustifyH("RIGHT")
    win.info:SetWordWrap(false)
    Kit.HLine(win, LIST_TOP + 2, C.line, 10)

    for i = 1, ROWS do BuildRow(i) end
    win.empty = Kit.Text(win, 12, C.muted)
    win.empty:SetPoint("TOP", win, "TOP", 0, LIST_TOP - 24)
    win.empty:SetWidth(WIDTH - 60)
    win.empty:SetJustifyH("CENTER")
    win.scrollBar = BuildScrollBar()
    win:EnableMouseWheel(true)
    win:SetScript("OnMouseWheel", function(_, delta) SetOffset(offset - delta * 3) end)

    -- Footer panel
    local footer = CreateFrame("Frame", nil, win)
    footer:SetPoint("BOTTOMLEFT", 1, 1)
    footer:SetPoint("BOTTOMRIGHT", -1, 1)
    footer:SetHeight(FOOTER_H)
    Kit.Fill(footer, C.panel)
    Kit.HLine(footer, 0, C.line)

    -- Live footer: recipient, summary, send
    local lf = CreateFrame("Frame", nil, footer)
    lf:SetAllPoints()
    win.liveFooter = lf
    local toLabel = Kit.Text(lf, 12, C.goldText)
    toLabel:SetPoint("TOPLEFT", 14, -16)
    toLabel:SetText(L["TO"])
    win.to = Kit.EditBox(lf, 232, "CourierForeverTo", L["TO_PLACEHOLDER"])
    win.to:SetPoint("LEFT", toLabel, "RIGHT", 10, 0)
    win.to:SetMaxLetters(77)
    win.to:HookScript("OnTextChanged", function() UpdateFooter() end)
    Kit.Tooltip(win.to, L["TO"], L["TO_TIP"])
    win.toPick = Kit.Button(lf, "", 26, function()
        Kit.OpenList(win.to, RecipientOptions(), strtrim(win.to:GetText() or ""), function(key)
            win.to:SetText(key)
            win.to:ClearFocus()
            win.to:UpdatePlaceholder()
            UpdateFooter()
        end, 260, L["NO_RECIPIENTS"])
    end, "CourierForeverToPick")
    win.toPick:SetHeight(22)
    win.toPick:SetPoint("LEFT", win.to, "RIGHT", 4, 0)
    Kit.Chevron(win.toPick, C.goldText):SetPoint("CENTER", 0, 0)

    win.summary = Kit.Text(lf, 11, C.muted)
    win.summary:SetPoint("TOPLEFT", 14, -44)
    win.summary:SetPoint("RIGHT", lf, "RIGHT", -136, 0)
    win.summary:SetJustifyV("TOP")
    win.summary:SetHeight(44)
    win.summary:SetSpacing(2)

    win.send = Kit.Button(lf, L["SEND"], 112, function()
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
    end, "CourierForeverSend")
    win.send:SetHeight(28)
    win.send:SetPoint("BOTTOMRIGHT", -12, 12)

    -- Snapshot footer: what this is and how to act on it
    win.note = Kit.Text(footer, 12, C.muted)
    win.note:SetPoint("TOPLEFT", 14, -16)
    win.note:SetPoint("RIGHT", footer, "RIGHT", -14, 0)
    win.note:SetJustifyV("TOP")
    win.note:SetSpacing(3)

    win:SetScript("OnShow", function() UpdateToggle() end)
    win:SetScript("OnHide", function()
        Kit.CloseList()
        if infoTicker then infoTicker:Cancel() end
        infoTicker = nil
        UpdateToggle()
    end)
end

---------------------------------------------------------------------------------------------------
-- Placement, show / hide
---------------------------------------------------------------------------------------------------

-- Live: dock next to Blizzard's mail frame, or next to an opened mail (Blizzard places OpenMailFrame 46 px right
-- of MailFrame, under Courier [in-game 2026-12-05]). Snapshot: where the player last dragged it, else centered.
local function Place()
    if not win then return end
    win:ClearAllPoints()
    if Live() and OpenMailFrame and OpenMailFrame:IsShown() then
        win:SetPoint("TOPLEFT", OpenMailFrame, "TOPRIGHT", 4, 0)
    elseif Live() and MailFrame then
        win:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
    elseif CF.db.browsePos then
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", CF.db.browsePos[1], CF.db.browsePos[2])
    else
        win:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
end

function UpdateToggle()
    if not toggle then return end
    if W:IsShown() then toggle:LockHighlight() else toggle:UnlockHighlight() end
end

-- Show/hide by the player. At a mailbox the choice is remembered for the next visit.
function W:Toggle()
    if W:IsShown() then
        W:Hide()
        if Live() then CF.db.autoOpen = false end
    else
        W:Show()
        if Live() then CF.db.autoOpen = true end
    end
end

-- Once, when the mail frame exists: a "Courier" button beside Blizzard's Inbox / Send Mail tabs, and re-docking
-- when a mail is opened or closed. Only HookScript and a child button: Blizzard's own scripts stay untouched.
local blizzardSetUp = false
local function SetUpBlizzard()
    if blizzardSetUp or not MailFrame then return end
    blizzardSetUp = true
    if OpenMailFrame and OpenMailFrame.HookScript then
        OpenMailFrame:HookScript("OnShow", Place)
        OpenMailFrame:HookScript("OnHide", Place)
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
    Place()
    if Live() and strtrim(win.to:GetText() or "") == "" then
        win.to:SetText(CF.Roster:LastRecipient() or "")
        win.to:UpdatePlaceholder()
    end
    win:Show()
    W:Refresh()
    -- Once a second: day counts / "seen N ago", the "more mail in Ns" countdown, and fetching the rest of the mail.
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
        if CF.db.autoOpen or W:IsShown() then W:Show() end -- an open snapshot window turns live and docks
        UpdateToggle()
    end
end

function W:OnInitialize()
    CF.Inbox:OnChange(function() W:Refresh() end)
    CF.Inbox:OnClosed(function() W:Hide() end)
    CF.Dispatcher:OnChange(function() W:Refresh() end)
    CF:AddCommand("", function() W:Toggle() end)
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
    f:SetScript("OnEvent", OnEvent)
end
