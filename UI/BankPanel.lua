local ADDON_NAME, CF = ...

-- v0.7.0: the panel beside Blizzard's bank (only while it's open, and only when there's something to do: "no panel =
-- nothing to fetch or store"). Take out: the pull list (orders + your picks), one Take per item or Take all.
-- Put away: top up what the bank already holds, one row per item (v0.13.0): tick = goes to the bank, keep = how many stay in
-- the bags, Put = only this one. /courier bank opens the panel with nothing to do, to change a choice. Bank slots holding pull items, and their page tabs, get a gold frame.
local P = CF:RegisterModule("BankPanel")
local Kit = CF.Kit
local C = Kit.C
local L = CF.L

local WIDTH = 360
local BANNER_H = 44
local ROW_H = 34
local MAX_ROWS = 8
local STORE_ROWS = 8        -- put-away rows at most; fewer while many items are to be taken out (both lists: BOTH_ROWS)
local STORE_MIN = 4
local BOTH_ROWS = 12
local DOCK_X = 44         -- the bank's page tabs hang off its right edge (Camelot BankFrame: TOPRIGHT, x 0)

local panel
local rows = {}
local storeRows = {}
local storeOffset = 0     -- first put-away row shown (0-based)
local dismissed = false   -- closed with X: stays closed until the bank opens again
local pinned = false      -- /courier bank, or a choice made in the panel: stays open this visit with nothing left to do
local list, store = {}, {}

---------------------------------------------------------------------------------------------------
-- Highlights on Blizzard's bank buttons and page tabs (own frames laid over them; nothing of theirs is changed)
---------------------------------------------------------------------------------------------------
local holder
local slotMarks, tabMarks = {}, {}
local hooked = false

local function Mark(pool, i)
    local m = pool[i]
    if not m then
        m = CreateFrame("Frame", nil, holder)
        Kit.Fill(m, { C.gold[1], C.gold[2], C.gold[3], 0.18 }, "OVERLAY")
        Kit.Border(m, C.gold, "OVERLAY")
        m:EnableMouse(false)
        pool[i] = m
    end
    return m
end

local function ClearMarks()
    for _, pool in ipairs({ slotMarks, tabMarks }) do
        for _, m in ipairs(pool) do
            m:Hide()
            m:ClearAllPoints()
            m:SetParent(holder)
        end
    end
end

local function Lay(m, target)
    m:SetParent(target)
    m:ClearAllPoints()
    m:SetAllPoints(target)
    m:SetFrameLevel(target:GetFrameLevel() + 5)
    m:Show()
end

-- Page of a bank slot: Blizzard lays all character bank bags out in a row and pages them (BankPanel paging).
local function PagesOf(slots, perPage)
    local pages = {}
    local data = C_Bank.FetchPurchasedBankTabData and C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character)
    if type(data) ~= "table" then return pages end
    local offset = 0
    for _, tab in ipairs(data) do
        local n = C_Container.GetContainerNumSlots(tab.ID) or 0
        for slot = 1, n do
            if slots[tab.ID .. ":" .. slot] then pages[math.floor((offset + slot - 1) / perPage) + 1] = true end
        end
        offset = offset + n
    end
    return pages
end

local function ApplyMarks()
    ClearMarks()
    if not (panel and panel:IsShown()) then return end
    local bank = BankFrame
    local bp = bank and bank.BankPanel
    if not (bp and bp.EnumerateValidItems) then return end
    local slots = CF.Bank:HighlightSlots()
    if not next(slots) then return end
    local i = 0
    for button in bp:EnumerateValidItems() do
        local tab, slot = button:GetBankTabID(), button:GetContainerSlotID()
        if tab and slot and slots[tab .. ":" .. slot] and button:IsShown() then
            i = i + 1
            Lay(Mark(slotMarks, i), button)
        end
    end
    if bank.bankPageTabPool and bp.GetMaximumTotalSlotsPerPage then
        local pages = PagesOf(slots, bp:GetMaximumTotalSlotsPerPage())
        local j = 0
        for tab in bank.bankPageTabPool:EnumerateActive() do
            if tab.bankType == Enum.BankType.Character and tab.pageNumber and pages[tab.pageNumber] then
                j = j + 1
                Lay(Mark(tabMarks, j), tab)
            end
        end
    end
end

local function ApplyMarksSoon()
    C_Timer.After(0, function()
        local ok, err = pcall(ApplyMarks)
        if not ok and CF.db.debugBank then CF:Print("bank marks: %s", tostring(err)) end
    end)
end

-- Blizzard rebuilds the slot buttons on every page change and the page tabs on every refresh: lay the marks again.
local function HookMethod(t, name)
    if type(t) == "table" and type(t[name]) == "function" then pcall(hooksecurefunc, t, name, ApplyMarksSoon) end
end

local function Hook()
    if hooked or type(BankFrame) ~= "table" then return end
    hooked = true
    HookMethod(BankFrame.BankPanel, "GenerateItemSlotsForSelectedTab")
    HookMethod(BankFrame, "RefreshPageTabs")
end

---------------------------------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------------------------------
local function TextH(fs)
    local h = fs:GetStringHeight()
    return type(h) == "number" and math.max(14, h) or 14
end

local function Reasons(e)
    local parts = {}
    for _, o in ipairs(e.orders or {}) do parts[#parts + 1] = string.format(L["BANK_FOR"], o.requester, o.n) end
    if e.pick > 0 then parts[#parts + 1] = string.format(L["BANK_PICK"], e.pick) end
    return table.concat(parts, " · ")
end

-- Put-away rows on screen: fewer while the take-out list is long, so the panel fits the screen.
local function StoreShown()
    return math.max(STORE_MIN, math.min(STORE_ROWS, BOTH_ROWS - math.min(#list, MAX_ROWS)))
end

local function SetStoreOffset(n)
    storeOffset = math.floor(n + 0.5)
    P:Refresh() -- keeps it within the list
end

-- The keep box while it isn't being typed in.
local function ShowKeep(row)
    row.keep:SetText(row.entry and tostring(row.entry.keep) or "")
    row.keep:UpdatePlaceholder()
end

local function FillStoreRow(row, e, idle)
    local before = row.entry
    row.entry = e
    row.check:SetChecked(not e.off)
    row.check:SetEnabled(idle)
    row.icon:SetTexture(e.icon)
    row.icon:SetDesaturated(e.off)
    row.name:SetText(e.name)
    row.name:SetTextColor(CF.Utils.QualityColor(e.quality))
    row.name:SetAlpha(e.off and 0.5 or 1)
    row.have:SetText(string.format(L[e.off and "BANK_ALL_KEPT" or "BANK_IN_BAGS"], e.inBags))
    -- scrolled or the list changed under the cursor: what's typed next must not land on another item
    if row.keep.focused and (e.off or not before or before.itemID ~= e.itemID) then row.keep:ClearFocus() end
    if not row.keep.focused then ShowKeep(row) end
    row.keep:SetShown(not e.off)
    row.keepLabel:SetShown(not e.off)
    row.count:SetShown(not e.off)
    row.count:SetText(string.format(L["ROW_COUNT"], e.amount))
    Kit.SetTextColor(row.count, e.amount > 0 and C.goldText or C.muted)
    row.put:SetShown(not e.off)
    row.put:SetActive(idle and e.amount > 0)
    row:Show()
end

function P:Refresh()
    if not panel then return end
    local Bank = CF.Bank
    if not Bank:IsOpen() then
        panel:Hide()
        ClearMarks()
        return
    end
    local job = Bank.job
    if not job then
        list, store = Bank:PullList(), Bank:StoreRows()
    end
    local toStore = false
    for _, e in ipairs(store) do toStore = toStore or e.amount > 0 end
    local wanted = #list > 0 or toStore or job ~= nil or Bank.lastResult ~= nil or pinned
    if dismissed or not wanted then
        panel:Hide()
        ClearMarks()
        return
    end
    local y = -BANNER_H - 8

    -- Take out
    panel.takeHead:SetShown(#list > 0)
    panel.takeHead:SetPoint("TOPLEFT", 12, y)
    if #list > 0 then y = y - 20 end
    for i = 1, MAX_ROWS do
        local row, e = rows[i], list[i]
        row.entry = e or false
        if e then
            row:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, y)
            row.icon:SetTexture(e.icon)
            row.name:SetText(e.name)
            row.name:SetTextColor(CF.Utils.QualityColor(e.quality))
            row.why:SetText(Reasons(e))
            row.count:SetText(string.format(L["ROW_COUNT"], e.amount))
            row.take:SetActive(job == nil)
            row.drop:SetShown(e.pick > 0 and job == nil)
            row:Show()
            y = y - ROW_H
        else
            row:Hide()
        end
    end
    panel.more:SetShown(#list > MAX_ROWS)
    if #list > MAX_ROWS then
        panel.more:SetText(string.format(L["BANK_MORE"], #list - MAX_ROWS))
        panel.more:SetPoint("TOPLEFT", 14, y - 2)
        y = y - 16
    end
    panel.slots:SetShown(#list > 0)
    panel.takeAll:SetShown(#list > 0 or (job and job.kind == "pull"))
    if #list > 0 or (job and job.kind == "pull") then
        local need, free = Bank:SlotsNeeded(list)
        panel.slots:SetText(string.format(L["BANK_SLOTS"], need, free))
        Kit.SetTextColor(panel.slots, need > free and C.red or C.muted)
        panel.slots:SetPoint("TOPLEFT", 14, y - 8)
        panel.takeAll:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10, y - 2)
        y = y - 34
    end
    panel.takeAll:SetLabel(job and job.kind == "pull" and L["STOP"] or L["BANK_TAKE_ALL"])
    panel.takeAll:SetActive(job == nil or job.kind == "pull")

    -- Put away
    local storing = job and job.kind == "store"
    local anyStore = #store > 0 or storing
    panel.storeHead:SetShown(anyStore)
    panel.store:SetShown(anyStore)
    panel.storeBox:SetShown(#store > 0)
    panel.divider:SetShown(anyStore and #list > 0)
    if anyStore then
        if #list > 0 then
            panel.divider:SetPoint("TOPLEFT", 10, y)
            panel.divider:SetPoint("TOPRIGHT", -10, y)
            y = y - 8
        end
        panel.storeHead:SetPoint("TOPLEFT", 12, y)
        panel.store:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10, y + 4)
        y = y - 26
        panel.store:SetLabel(storing and L["STOP"] or L["BANK_PUT_AWAY"])
        panel.store:SetActive(storing or (job == nil and toStore))
    end
    local shown = StoreShown()
    storeOffset = math.max(0, math.min(storeOffset, #store - shown))
    for i = 1, STORE_ROWS do
        local e = i <= shown and store[storeOffset + i] or nil
        if e then
            FillStoreRow(storeRows[i], e, job == nil)
        else
            storeRows[i].entry = false
            storeRows[i]:Hide()
        end
    end
    if #store > 0 then
        local h = math.min(shown, #store) * ROW_H
        panel.storeBox:SetPoint("TOPLEFT", 0, y)
        panel.storeBox:SetHeight(h)
        panel.storeScroll:SetHeight(h - 2)
        y = y - h
    end
    panel.storeScroll:Update()
    local empty = #list == 0 and not anyStore and job == nil and Bank.lastResult == nil
    panel.empty:SetShown(empty)
    if empty then
        panel.empty:SetPoint("TOPLEFT", 14, y)
        y = y - TextH(panel.empty) - 6
    end

    -- Status / result
    local status = job and job.status or Bank.lastResult
    panel.status:SetShown(status ~= nil)
    if status then
        panel.status:SetText(status)
        panel.status:SetPoint("TOPLEFT", 14, y - 4)
        y = y - TextH(panel.status) - 8
    end

    panel:SetHeight(-y + 8)
    panel:ClearAllPoints()
    if type(BankFrame) == "table" and BankFrame.IsShown and BankFrame:IsShown() == true then
        panel:SetPoint("TOPLEFT", BankFrame, "TOPRIGHT", DOCK_X, 0)
    else
        panel:SetPoint("CENTER")
    end
    panel:Show()
    ApplyMarksSoon()
end

---------------------------------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------------------------------
local function BuildRow(i)
    local row = CreateFrame("Button", "CourierForeverBankRow" .. i, panel)
    row:SetSize(WIDTH - 16, ROW_H - 2)
    Kit.Fill(row, C.hover, "HIGHLIGHT")
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 4, 0)
    row.take = Kit.Button(row, L["BANK_TAKE"], 48, function()
        if row.entry then CF.Bank:StartPull({ row.entry }) end
    end, "CourierForeverBankRow" .. i .. "Take")
    row.take:SetHeight(20)
    row.take:SetPoint("RIGHT", -2, 0)
    Kit.Tooltip(row.take, L["BANK_TAKE"], L["BANK_TAKE_TIP"])
    row.count = Kit.Text(row, 11, C.goldText)
    row.count:SetPoint("RIGHT", row.take, "LEFT", -6, 0)
    row.drop = Kit.Button(row, "×", 18, function()
        if row.entry then CF.Bank:DropPick(row.entry.itemID) end
    end, "CourierForeverBankRow" .. i .. "Drop")
    row.drop:SetHeight(18)
    row.drop:SetPoint("RIGHT", row.count, "LEFT", -6, 0)
    Kit.Tooltip(row.drop, L["BANK_DROP"], L["BANK_DROP_TIP"])
    row.name = Kit.Text(row, 12)
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 2)
    row.name:SetPoint("RIGHT", row.drop, "LEFT", -4, 0)
    row.name:SetWordWrap(false)
    row.why = Kit.Text(row, 10, C.muted)
    row.why:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
    row.why:SetPoint("RIGHT", row.drop, "LEFT", -4, 0)
    row.why:SetWordWrap(false)
    row:SetScript("OnEnter", function()
        local e = row.entry
        if not e then return end
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        if e.link then GameTooltip:SetHyperlink(e.link) else GameTooltip:SetText(e.name) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(Reasons(e), 1, 0.82, 0.38, true)
        GameTooltip:AddLine(string.format(L["BANK_IN_BANK"], e.inBank), 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:Hide()
    rows[i] = row
end

local function BuildStoreRow(i)
    local name = "CourierForeverBankStoreRow" .. i
    local row = CreateFrame("Button", name, panel.storeBox)
    row:SetSize(WIDTH - 24, ROW_H - 2)
    row:SetPoint("TOPLEFT", 8, -(i - 1) * ROW_H)
    Kit.Fill(row, C.hover, "HIGHLIGHT")
    local function Toggle()
        local e = row.entry
        if not e or CF.Bank.job then return end
        pinned = true -- unticking the last one mustn't take the panel away
        CF.Bank:SetOff(e.itemID, not e.off)
    end
    row.check = Kit.Check(row, name .. "Check", Toggle)
    row.check:SetPoint("LEFT", 4, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 26, 0)
    row.put = Kit.Button(row, L["BANK_PUT"], 40, function()
        if row.entry then CF.Bank:StartPutAway({ row.entry }) end
    end, name .. "Put")
    row.put:SetHeight(20)
    row.put:SetPoint("RIGHT", -2, 0)
    Kit.Tooltip(row.put, L["BANK_PUT"], L["BANK_PUT_TIP"])
    row.count = Kit.Text(row, 11, C.goldText)
    row.count:SetPoint("RIGHT", row.put, "LEFT", -6, 0)
    row.count:SetWidth(38)
    row.count:SetJustifyH("RIGHT")
    row.keep = Kit.EditBox(row, 40, name .. "Keep")
    row.keep:SetHeight(18)
    row.keep:SetTextInsets(5, 5, 0, 0)
    row.keep:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
    row.keep:SetNumeric(true)
    row.keep:SetMaxLetters(5)
    row.keep:SetJustifyH("RIGHT")
    row.keep:HookScript("OnTextChanged", function(self, userInput)
        if not userInput or not row.entry or CF.Bank.job then return end
        pinned = true
        CF.Bank:SetKeep(row.entry.itemID, self:GetText())
    end)
    row.keep:HookScript("OnEditFocusLost", function() ShowKeep(row) end)
    Kit.Tooltip(row.keep, L["BANK_KEEP_TIP_TITLE"], L["BANK_KEEP_TIP"])
    row.keepLabel = Kit.Text(row, 10, C.muted)
    row.keepLabel:SetPoint("RIGHT", row.keep, "LEFT", -4, 0)
    row.keepLabel:SetText(L["BANK_KEEP"])
    row.name = Kit.Text(row, 12)
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 2)
    row.name:SetPoint("RIGHT", row.keepLabel, "LEFT", -4, 0)
    row.name:SetWordWrap(false)
    row.have = Kit.Text(row, 10, C.muted)
    row.have:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
    row.have:SetPoint("RIGHT", row.keepLabel, "LEFT", -4, 0)
    row.have:SetWordWrap(false)
    row:SetScript("OnClick", Toggle)
    row:SetScript("OnEnter", function()
        local e = row.entry
        if not e then return end
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        if e.link then GameTooltip:SetHyperlink(e.link) else GameTooltip:SetText(e.name) end
        GameTooltip:AddLine(" ")
        if e.reserved > 0 then GameTooltip:AddLine(string.format(L["BANK_RESERVED"], e.reserved), 1, 0.82, 0.38, true) end
        GameTooltip:AddLine(L["BANK_TICK_TIP"], 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.entry = false
    row:Hide()
    storeRows[i] = row
end

local function Build()
    holder = CreateFrame("Frame", nil, UIParent)
    holder:Hide()
    panel = CreateFrame("Frame", "CourierForeverBank", UIParent)
    panel:Hide()
    panel:SetWidth(WIDTH)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    Kit.Fill(panel, C.bg)
    Kit.Border(panel, C.goldDim, "OVERLAY")

    local banner = CreateFrame("Frame", nil, panel)
    banner:SetPoint("TOPLEFT", 1, -1)
    banner:SetPoint("TOPRIGHT", -1, -1)
    banner:SetHeight(BANNER_H)
    Kit.Gradient(Kit.Fill(banner, C.bannerBot), "VERTICAL", C.bannerBot, C.bannerTop)
    local logo = banner:CreateTexture(nil, "ARTWORK")
    logo:SetSize(30, 30)
    logo:SetPoint("LEFT", 8, 0)
    logo:SetTexture(Kit.MEDIA .. "icon")
    local title = Kit.Text(banner, 16, C.goldText)
    title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 8, -1)
    title:SetText(L["ADDON_TITLE"])
    local sub = Kit.Text(banner, 10, C.muted)
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 1, -2)
    sub:SetText(L["BANK_SUB"])
    local close = CreateFrame("Button", "CourierForeverBankClose", banner, "UIPanelCloseButtonNoScripts")
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function()
        dismissed, pinned = true, false
        panel:Hide()
        ClearMarks()
    end)

    panel.takeHead = Kit.Text(panel, 12, C.goldText)
    panel.takeHead:SetText(L["BANK_TAKE_OUT"])
    for i = 1, MAX_ROWS do BuildRow(i) end
    panel.more = Kit.Text(panel, 10, C.muted)
    panel.slots = Kit.Text(panel, 11, C.muted)
    panel.slots:SetWidth(WIDTH - 130)
    panel.slots:SetJustifyH("LEFT")
    panel.takeAll = Kit.Button(panel, L["BANK_TAKE_ALL"], 96, function()
        if CF.Bank.job then CF.Bank:Stop(L["STOP_USER"]) else CF.Bank:StartPull() end
    end, "CourierForeverBankTakeAll")
    panel.takeAll:SetHeight(24)
    Kit.Tooltip(panel.takeAll, L["BANK_TAKE_ALL"], L["BANK_TAKE_ALL_TIP"])

    panel.divider = panel:CreateTexture(nil, "ARTWORK")
    panel.divider:SetHeight(1)
    panel.divider:SetColorTexture(C.line[1], C.line[2], C.line[3], C.line[4])
    panel.storeHead = Kit.Text(panel, 12, C.goldText)
    panel.storeHead:SetText(L["BANK_PUT_AWAY_HEAD"])
    panel.store = Kit.Button(panel, L["BANK_PUT_AWAY"], 96, function()
        if CF.Bank.job then CF.Bank:Stop(L["STOP_USER"]) else CF.Bank:StartPutAway() end
    end, "CourierForeverBankPutAway")
    panel.store:SetHeight(24)
    Kit.Tooltip(panel.store, L["BANK_PUT_AWAY"], L["BANK_PUT_AWAY_TIP"])
    panel.storeBox = CreateFrame("Frame", "CourierForeverBankStore", panel)
    panel.storeBox:SetWidth(WIDTH)
    for i = 1, STORE_ROWS do BuildStoreRow(i) end
    panel.storeScroll = Kit.ScrollBar(panel.storeBox, "CourierForeverBankStoreScrollBar", {
        Total = function() return #store end,
        Shown = StoreShown,
        Offset = function() return storeOffset end,
        SetOffset = SetStoreOffset,
    })
    panel.storeScroll:SetPoint("TOPRIGHT", -5, 0)
    panel.storeScroll:Hide()
    panel.storeBox:EnableMouseWheel(true)
    panel.storeBox:SetScript("OnMouseWheel", function(_, delta) SetStoreOffset(storeOffset - delta) end)
    panel.empty = Kit.Text(panel, 11, C.muted)
    panel.empty:SetWidth(WIDTH - 28)
    panel.empty:SetText(L["BANK_STORE_EMPTY"])

    panel.status = Kit.Text(panel, 11, C.text)
    panel.status:SetWidth(WIDTH - 28)
    panel.status:SetJustifyH("LEFT")
    panel.status:SetSpacing(2)
end

function P:GetFrame() return panel end

function P:OnInitialize()
    CF.Inventory:OnBank(function(open)
        if open then
            dismissed, pinned, storeOffset = false, false, 0
            Hook()
        end
    end)
    CF.Bank:OnChange(function() P:Refresh() end)
    CF:AddCommand("bank", function()
        if not CF.Bank:IsOpen() then
            CF:Print(L["BANK_NEED_OPEN"])
            return
        end
        dismissed, pinned = false, true
        P:Refresh()
    end)
end

function P:OnEnable()
    Build()
end
