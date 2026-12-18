local ADDON_NAME, CF = ...

-- The Courier window, in Bulwark's look (UI/Kit.lua). Banner, tab bar (Items | Orders), page, footer.
-- Items tab, two modes:
--   live:     at a mailbox; docked right of Blizzard's mail frame (or of an opened mail); the mailbox plus what this
--             character's bags can send. Tick, then Send (pick a recipient) or Take (into this character's bags).
--             A Gold row on top when mail carries gold (Take only). Gold strips above the list when this character
--             can fill someone's standing order (Fill), or holds the items in its bank.
--   snapshot: anywhere else; a character's mailbox, bags and bank (or everyone's) as last seen; tick + amounts →
--             Order (standing order for the logged-in character); movable.
-- A place filter (everywhere / mailbox / bags / bank) sits between search and category.
-- Orders tab: every open standing order with progress, who holds the items, cancel.
local W = CF:RegisterModule("Window")
local Utils, Kit = CF.Utils, CF.Kit
local C = Kit.C
local L = CF.L

local WIDTH = 430
local BANNER_H, TABS_H = 56, 30
local TOP = BANNER_H + TABS_H
local ROW_H, MAX_ROWS = 24, 13
local LIST_TOP = -(TOP + 68)
local STRIP_H, MAX_STRIPS = 30, 2
local FOOTER_H = 96
local HEIGHT = -LIST_TOP + MAX_ROWS * ROW_H + 10 + FOOTER_H
local ORDER_ROW_H = 44
local GOLD_ICON = "Interface\\Icons\\INV_Misc_Coin_01"

local win
local infoTicker
local toggle, UpdateToggle -- the "Courier" button on Blizzard's mail frame (SetUpBlizzard)
local rows = {}
local orderRows = {}
local strips = {}
local offset, orderOffset = 0, 0
local orderTotal = 0       -- order rows' entries (stock rules + orders), for the scroll bar
local UpdateOrders
local rowsShown = MAX_ROWS
local visible = {}         -- filtered groups
local src                  -- the data shown: CF.Inbox (live) or a snapshot view
W.selected = {}            -- [itemID] = units to send or take (live)
W.takeGold = false         -- the Gold row is ticked (live; Take only)
W.orderSel = {}            -- [itemID] = units to order (snapshot)
W.pullSel = {}             -- [itemID] = units to take out of your own bank next visit (own snapshot; v0.7.0)
W.viewChar = nil           -- whose snapshot is shown away from a mailbox (or CF.Snapshot.ALL)
W.tab = "items"
local PLACES = { "mail", "bags", "bank" }

local function Live() return CF.Inbox.isOpen end
local OwnSnapshot
local function Sel()
    if Live() then return W.selected end
    if OwnSnapshot() then return W.pullSel end
    return W.orderSel
end

-- Data for this refresh: the live inbox, or the chosen character's snapshot (days recomputed from now).
local function Resolve()
    if Live() then
        src = CF.Inventory:LiveView()
        return src
    end
    local list = CF.Snapshot:List()
    local valid = W.viewChar == CF.Snapshot.ALL and #list > 0
    for _, s in ipairs(list) do if s.name == W.viewChar then valid = true end end
    if not valid then
        -- Default: your own mailbox if it was ever seen; else everyone combined (offline search), else the only one.
        W.viewChar = nil
        for _, s in ipairs(list) do if s.name == CF.me and s.mailAt then W.viewChar = s.name end end
        if not W.viewChar and #list > 1 then W.viewChar = CF.Snapshot.ALL end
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

-- Snapshot of the logged-in character's own mailbox: nothing to order from there; its bank items can be marked to
-- take out at the next bank visit (Pull at bank).
function OwnSnapshot()
    return src ~= nil and not src.isAll and Utils.SameName(src.owner, CF.me)
end

-- Units of your own bank a row can be marked for (own snapshot only; not soulbound: those never leave the bank).
local function BankUnits(g)
    if not g or type(g.itemID) ~= "number" then return 0 end
    local h = CF.Inventory:Holdings(g.itemID)[CF.me]
    return h and h.bankFree or 0
end

---------------------------------------------------------------------------------------------------
-- Items page: filtering and refresh
---------------------------------------------------------------------------------------------------
local function CategoryLabel(key) return L["CAT_" .. key] end

-- Live: a Gold row (pseudo item) when mail carries gold Courier may take.
local goldGroup
local function GoldGroup()
    if not Live() or (CF.Inbox.money or 0) <= 0 then return nil end
    goldGroup = goldGroup or { isGold = true, itemID = "gold", icon = GOLD_ICON, quality = 1, urgent = 0,
        stacks = 0, entries = {} }
    goldGroup.name = L["GOLD"]
    goldGroup.count = CF.Inbox.money
    goldGroup.mails = CF.Inbox.moneyMails or 0
    return goldGroup
end

-- The place filter in effect: live mode has no bank (only what can go in the mail now).
local function Where()
    local p = CF.db.place or "ALL"
    if Live() and p == "bank" then p = "ALL" end
    return p
end

-- Units of a group in the chosen place (all places: the whole count).
local function Shown(g)
    local p = Where()
    if p == "ALL" or not g.places then return g.count end
    return g.places[p] or 0
end

local function Filter()
    local text = strtrim(win.search:GetText() or ""):lower()
    local cat = CF.db.category or "ALL"
    local place = Where()
    visible = {}
    local gold = GoldGroup()
    if gold and cat == "ALL" and (place == "ALL" or place == "mail")
        and (text == "" or gold.name:lower():find(text, 1, true)) then visible[1] = gold end
    for _, g in ipairs(src and src.groups or {}) do
        g.shown = Shown(g)
        local okCat = (cat == "ALL") or (g.category == cat) or (cat == "EXPIRING" and g.urgent > 0)
        local okText = (text == "") or (g.name:lower():find(text, 1, true) ~= nil)
        if okCat and okText and g.shown > 0 then visible[#visible + 1] = g end
    end
    local maxOffset = math.max(0, #visible - rowsShown)
    -- After Fill: scroll to the first filled row unless it's on screen [user, 2026-12-18: Fill "does nothing": the
    -- ticked row was 146th of 163, far below the visible rows].
    if W.reveal then
        for i, g in ipairs(visible) do
            if W.reveal[g.itemID] then
                if i <= offset or i > offset + rowsShown then offset = i - 1 end
                break
            end
        end
        W.reveal = nil
    end
    if offset > maxOffset then offset = maxOffset end
end

-- Live: drop selections for items that left the mailbox; clamp amounts to what's there.
local function CleanSelection()
    if (CF.Inbox.money or 0) <= 0 then W.takeGold = false end
    for id, qty in pairs(W.selected) do
        local g = src and src.byID[id]
        if not g then
            W.selected[id] = nil
        elseif qty > g.count then
            W.selected[id] = g.count
        end
    end
end

local function Selectable()
    return Live() or src ~= nil
end

-- This row can be ticked (own snapshot: only what's in your bank).
local function RowSelectable(g)
    if not Selectable() or not g then return false end
    if not Live() and OwnSnapshot() then return BankUnits(g) > 0 end
    return true
end

local function IsTicked(g)
    if g.isGold then return Live() and W.takeGold end
    return Sel()[g.itemID]
end

-- The All box mirrors the list: ticked only while every row shown is ticked [user, 2026-12-17: it stayed ticked
-- after switching the category from Expiring soon to All, so the next click would have unticked everything].
local function SyncAll()
    local on = #visible > 0
    for _, g in ipairs(visible) do
        if not IsTicked(g) then
            on = false
            break
        end
    end
    win.all:SetChecked(on)
end

local function PaintRow(row)
    local g = row.group
    local sel = g and RowSelectable(g) and IsTicked(g)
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
    local selectable = Selectable()
    for i, row in ipairs(rows) do
        local g = (i <= rowsShown) and visible[offset + i] or nil
        row.group = g or false
        if g then
            row.icon:SetTexture(g.icon)
            row.name:SetText(g.name)
            if g.isGold then
                Kit.SetTextColor(row.name, C.goldText)
                row.count:SetWidth(150)
                row.count:SetText(Utils.Money(g.count))
            else
                row.name:SetTextColor(Utils.QualityColor(g.quality))
                row.count:SetWidth(48)
                row.count:SetText(string.format(L["ROW_COUNT"], g.shown or g.count))
            end
            -- Where it is (all places shown): "mail, bags, bank"
            local where = {}
            if g.places and Where() == "ALL" then
                for _, p in ipairs(PLACES) do
                    if (g.places[p] or 0) > 0 then where[#where + 1] = L["PLACE_" .. p:upper()] end
                end
            end
            row.where:SetText(#where > 0 and table.concat(where, ", ") or "")
            local canTick = RowSelectable(g)
            local sel = canTick and IsTicked(g)
            row.check:SetShown(canTick)
            row.check:SetChecked(sel ~= nil and sel ~= false)
            if sel and not g.isGold then
                row.qty:Show()
                if not row.qty.focused then row.qty:SetText(tostring(sel)) end
            else
                row.qty:Hide()
            end
            row.icon:ClearAllPoints()
            row.icon:SetPoint("LEFT", row, "LEFT", selectable and 26 or 8, 0)
            if g.urgent > 0 and Where() ~= "bags" and Where() ~= "bank" then
                row.days:SetText(string.format(L["ROW_EXPIRING"], g.urgent, math.max(0, math.floor(g.minDays or 0))))
                row.days:Show()
            else
                row.days:SetText("")
                row.days:Hide()
            end
            PaintRow(row)
            row:Show()
        else
            row:Hide()
        end
    end
    local total = #visible
    win.scrollBar:Update()
    local empty
    if not src then
        empty = L["NO_SNAPSHOT"]
    elseif Live() and not CF.Inbox.scanned then
        empty = L["LOADING"]
    elseif #src.groups == 0 and total == 0 then
        empty = Live() and L["EMPTY"] or L["EMPTY_SNAPSHOT"]
    elseif total == 0 then
        empty = L["EMPTY_FILTER"]
    end
    win.empty:SetText(empty or "")
    win.empty:SetShown(empty ~= nil)
end

-- Standing-order strips (live): one per requester this mailbox can help, above the list; the list shrinks.
local function UpdateStrips()
    local here = Live() and CF.Orders:ForHere() or {}
    local n = math.min(#here, MAX_STRIPS)
    for i = 1, MAX_STRIPS do
        local s = strips[i]
        local r = here[i]
        s.req = r or false
        if r and i <= n then
            s.text:SetText(string.format(L["ORDER_STRIP"], r.requester, CF.Orders:Describe(r)))
            s.fill:SetActive((r.here or 0) > 0) -- only in the bank: fetch it first
            s:Show()
        else
            s:Hide()
        end
    end
    local top = LIST_TOP - n * STRIP_H
    rowsShown = MAX_ROWS - math.ceil(n * STRIP_H / ROW_H)
    for i, row in ipairs(rows) do
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", win, "TOPLEFT", 10, top - (i - 1) * ROW_H)
        row:SetPoint("RIGHT", win, "RIGHT", -20, 0)
    end
    win.scrollBar:ClearAllPoints()
    win.scrollBar:SetPoint("TOPRIGHT", win, "TOPRIGHT", -7, top)
    win.scrollBar:SetHeight(rowsShown * ROW_H)
end

-- Fill: tick what the requester still needs (up to what's here) and address the mail.
local function Fill(r)
    W.selected = {}
    for _, it in ipairs(r.items) do
        local n = math.min(it.remaining, it.here)
        if n > 0 then W.selected[it.order.itemID] = n end
    end
    W.reveal = W.selected
    win.to:SetText(r.requester)
    win.to:UpdatePlaceholder()
    W:Refresh()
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
    win.info:ClearAllPoints()
    win.info:SetPoint("TOPRIGHT", -14, -TOP - 46)
    win.info:SetPoint("LEFT", Live() and win.allLabel or win.charPick, "RIGHT", 10, 0)
    if Live() then
        win.subtitle:SetText(string.format(L["SUB_LIVE"], CF.me or "?"))
        win.charPick:Hide()
    else
        if src and src.isAll then
            win.subtitle:SetText(string.format(L["SUB_ALL"], src.characters))
        elseif src then
            local mail = src.mailAt and string.format(L["SEEN_MAIL"], Ago(src.mailAt)) or L["NOT_SEEN_MAIL"]
            local bank = src.bankAt and string.format(L["SEEN_BANK"], Ago(src.bankAt)) or L["NOT_SEEN_BANK"]
            win.subtitle:SetText(mail .. " · " .. bank)
        else
            win.subtitle:SetText(L["SUB_NONE"])
        end
        win.charPick:Refresh()
        win.charPick:SetShown(src ~= nil and W.tab == "items")
    end
end

-- Footer. Live items: recipient, summary, Send. Snapshot items: note + Order. Orders tab: note.
local function UpdateFooter()
    UpdateInfo()
    local live = Live()
    local orders = W.tab == "orders"
    local routes = W.tab == "routes"
    win.liveFooter:SetShown(live and not orders and not routes)
    win.note:SetShown(orders or routes or not live)
    win.orderBtn:SetShown(not live and not orders and not routes and src ~= nil)
    win.stockBtn:SetShown(win.orderBtn:IsShown() and not OwnSnapshot())
    win.routeSend:SetShown(routes and live)
    win.note:SetPoint("RIGHT", win.note:GetParent(), "RIGHT",
        (win.orderBtn:IsShown() or win.routeSend:IsShown()) and -136 or -14, 0)
    if routes then
        local text, s = CF.RoutesUI:FooterText()
        win.note:SetText(text)
        local running = CF.Routes.queue ~= nil
        win.routeSend:SetLabel(running and L["STOP"] or L["ROUTE_SEND"])
        win.routeSend:SetActive(running or (s ~= nil and s.recipients > 0 and not s.problem and not CF.Dispatcher.job))
        return
    end
    if orders then
        win.note:SetText(L["ORDERS_NOTE"])
        return
    end
    if not live then
        if not src then
            win.note:SetText(L["NOTE_NONE"])
        elseif OwnSnapshot() then
            win.note:SetText(string.format(L["ORDER_NOTE_OWN"], CF.me or "?"))
        else
            win.note:SetText(string.format(L["ORDER_NOTE"], CF.me or "?"))
        end
        win.orderBtn:SetLabel(OwnSnapshot() and L["PULL_BTN"] or L["ORDER_BTN"])
        win.orderBtn:SetActive(next(Sel()) ~= nil)
        win.stockBtn:SetActive(next(Sel()) ~= nil)
        return
    end
    local job = CF.Dispatcher.job
    if job then
        -- The running job's button turns into Stop; the other one waits.
        local taking = job.kind == "take"
        win.summary:SetText(job.status or "")
        Kit.SetTextColor(win.summary, C.goldText)
        win.send:SetLabel(taking and L["SEND"] or L["STOP"])
        win.send:SetActive(not taking)
        win.take:SetLabel(taking and L["STOP"] or L["TAKE"])
        win.take:SetActive(taking)
        return
    end
    win.send:SetLabel(L["SEND"])
    win.take:SetLabel(L["TAKE"])
    local plan = CF.Dispatcher:Plan(win.to:GetText(), W.selected)
    local take = CF.Dispatcher:PlanTake(W.selected, W.takeGold)
    W.plan, W.takePlan = plan, take
    win.take:SetActive(not take.problem)
    local hasTo = strtrim(win.to:GetText() or "") ~= ""
    if plan.count == 0 and take.gold == 0 and CF.Dispatcher.lastResult then
        win.summary:SetText(CF.Dispatcher.lastResult)
        Kit.SetTextColor(win.summary, C.text)
    elseif plan.count == 0 and take.gold == 0 then
        win.summary:SetText(L["SUMMARY_NONE"])
        Kit.SetTextColor(win.summary, C.muted)
    elseif not hasTo or plan.count == 0 then
        -- No recipient (or only gold ticked): what Take would do.
        local parts = {}
        if take.count > 0 then
            parts[#parts + 1] = string.format(L["TAKE_SUMMARY"], take.count, take.stacks, take.slots)
        end
        if take.gold > 0 then
            parts[#parts + 1] = string.format(L["TAKE_SUMMARY_GOLD"], Utils.Money(take.gold), take.goldMails)
        end
        if take.extra > 0 then parts[#parts + 1] = string.format(L["TAKE_SUMMARY_EXTRA"], take.extra) end
        local text = table.concat(parts, " ")
        if take.problem then
            text = text .. "\n|cffFF5555" .. take.problem .. "|r"
        elseif take.bagsWarn then
            text = text .. "\n|cffFF5555" .. string.format(L["TAKE_BAGS_WARN"], take.free) .. "|r"
        elseif plan.count > 0 and not hasTo then
            text = text .. "\n|cff999999" .. L["TAKE_HINT_SEND"] .. "|r"
        end
        win.summary:SetText(text)
        Kit.SetTextColor(win.summary, C.text)
    else
        local text = string.format(L["SUMMARY"], plan.count, plan.stacks, plan.mails, Utils.Money(plan.postage), plan.free)
        if (plan.bagUnits or 0) > 0 then
            text = text .. " " .. string.format(L["SUMMARY_BAGS"], plan.bagUnits)
        end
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

---------------------------------------------------------------------------------------------------
-- Orders page
---------------------------------------------------------------------------------------------------
local ORDER_ROWS = 9

-- "has 25: bags 5 · bank 20 · on the way 10" for a minimum stock rule
local function StockText(x)
    if not CF.Stock:BankSeen(x.owner) then return string.format(L["STOCK_WAIT_BANK"], x.owner) end
    local have, h, transit = CF.Stock:Have(x.owner, x.itemID)
    local where = h and CF.Inventory:Describe(h) or ""
    if transit > 0 then
        where = (where ~= "" and where .. " · " or "") .. string.format(L["STOCK_TRANSIT_N"], transit)
    end
    return where ~= "" and string.format(L["STOCK_HAS"], have, where) or string.format(L["STOCK_HAS_NONE"], have)
end

function UpdateOrders()
    -- minimum stock rules first (settings), then the orders
    local list = {}
    for _, x in ipairs(CF.Stock:List()) do list[#list + 1] = { rule = x } end
    for _, o in ipairs(CF.Orders:All()) do list[#list + 1] = { order = o } end
    orderTotal = #list
    local maxOffset = math.max(0, #list - ORDER_ROWS)
    if orderOffset > maxOffset then orderOffset = maxOffset end
    win.orderScroll:Update()
    for i, row in ipairs(orderRows) do
        local entry = list[orderOffset + i]
        local o, x = entry and entry.order, entry and entry.rule
        row.order, row.rule = o or false, x or false
        row.cancelTip = x and L["STOCK_REMOVE_TIP"] or L["ORDER_CANCEL_TIP"]
        if x then
            local r = x.rule
            row.icon:SetTexture(r.icon)
            row.name:SetText(r.name or "?")
            row.name:SetTextColor(Utils.QualityColor(r.quality))
            row.forText:SetText(string.format(L["STOCK_FOR"], x.owner))
            local have = CF.Stock:Have(x.owner, x.itemID)
            row.progress:SetText(string.format("%d / %d", have, r.qty))
            Kit.SetTextColor(row.progress, have >= r.qty and C.green or C.goldText)
            row.held:SetText(StockText(x))
            row.suggest = false
            row:SetAlpha(1)
            row:Show()
        elseif o then
            row.icon:SetTexture(o.icon or select(5, C_Item.GetItemInfoInstant(o.itemID)))
            row.name:SetText(o.name)
            row.name:SetTextColor(Utils.QualityColor(o.quality))
            local forText = string.format(o.auto and L["ORDER_FOR_AUTO"] or L["ORDER_FOR"], o.requester)
            if o.makes and o.makesFor then
                forText = string.format(L["ORDER_FOR_MAKES_FOR"], o.requester, CF.Inventory:ItemName(o.makes), o.makesFor)
            elseif o.makes then
                forText = string.format(L["ORDER_FOR_MAKES"], o.requester, CF.Inventory:ItemName(o.makes))
            end
            row.forText:SetText(forText)
            if o.done then
                row.progress:SetText(L["ORDER_DONE_TAG"])
                Kit.SetTextColor(row.progress, C.green)
            else
                row.progress:SetText(string.format("%d / %d", o.filled, o.qty))
                Kit.SetTextColor(row.progress, C.goldText)
            end
            local held = CF.Orders:HeldText(o)
            local s = CF.Crafts:Suggest(o)
            local st = not s and CF.Crafts:Status(o)
            row.suggest = s or false
            if s then
                row.held:SetText(string.format(L["CRAFT_HINT"], s.short, s.crafter, CF.Crafts:ReagentsText(s)))
            elseif st then
                if Utils.SameName(st.crafter, CF.me) then
                    row.held:SetText(string.format(L["CRAFT_STATUS_YOU"], st.left, math.min(st.ready, st.left)))
                else
                    row.held:SetText(string.format(L["CRAFT_STATUS"], st.crafter, st.left, CF.Crafts:ProgressText(st)))
                end
            else
                row.held:SetText(held and string.format(L["ORDER_HELD"], held) or L["ORDER_HELD_NONE"])
            end
            row:SetAlpha(o.done and 0.6 or 1)
        end
        if entry then
            row.craft:SetShown(row.suggest and true or false)
            row.held:SetPoint("RIGHT", row, "RIGHT", row.suggest and -146 or -96, 0)
            row:Show()
        else
            row:Hide()
        end
    end
    win.ordersEmpty:SetShown(#list == 0)
    win.tabOrders.label:SetText(#CF.Orders:Open() > 0
        and string.format(L["TAB_ORDERS_N"], #CF.Orders:Open()) or L["TAB_ORDERS"])
end

local function PaintTabs()
    for key, tab in pairs({ items = win.tabItems, orders = win.tabOrders, routes = win.tabRoutes }) do
        local active = W.tab == key
        local c = active and C.selected or (tab.hover and C.hover or { 0, 0, 0, 0 })
        tab.bg:SetColorTexture(c[1], c[2], c[3], c[4])
        tab.bar:SetShown(active)
        Kit.SetTextColor(tab.label, active and C.goldText or C.text)
    end
    win.itemsPage:SetShown(W.tab == "items")
    win.ordersPage:SetShown(W.tab == "orders")
    win.routesPage:SetShown(W.tab == "routes")
end

function W:Refresh()
    if not (win and win:IsShown()) then return end
    Resolve()
    if Live() then CleanSelection() end
    PaintTabs()
    UpdateStrips()
    Filter()
    SyncAll()
    UpdateRows()
    win.all:SetShown(Live())
    win.allLabel:SetShown(Live())
    win.search:UpdatePlaceholder()
    win.catButton:Refresh()
    win.placeButton:Refresh()
    UpdateBanner()
    UpdateOrders()
    CF.RoutesUI:Update()
    UpdateFooter()
end

function W:SelectTab(key)
    W.tab = key
    Kit.CloseList()
    W:Refresh()
end

---------------------------------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------------------------------
local function Select(g, on)
    if g.isGold then
        W.takeGold = Live() and on or false
        return
    end
    local sel = Sel()
    if on then
        if not Live() and OwnSnapshot() then
            sel[g.itemID] = sel[g.itemID] or BankUnits(g)
        else
            sel[g.itemID] = sel[g.itemID] or g.shown or g.count
        end
    else
        sel[g.itemID] = nil
    end
end

local function RowOnEnter(row)
    local g = row.group
    if not g then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if g.isGold then
        GameTooltip:SetText(L["GOLD"], 1, 0.82, 0)
        GameTooltip:AddLine(Utils.Money(g.count), 1, 1, 1)
        GameTooltip:AddLine(string.format(L["GOLD_TIP"], g.mails), 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
        return
    end
    -- With tooltip counts on, the item tooltip itself lists who holds it where (Modules/Inventory.lua).
    if g.link then GameTooltip:SetHyperlink(g.link) else GameTooltip:SetText(g.name) end
    GameTooltip:AddLine(" ")
    if g.mails > 0 then
        GameTooltip:AddLine(string.format(L["TIP_MAILS"], g.mails, g.stacks), 0.8, 0.8, 0.8)
    end
    if src and src.isLive and g.places and g.places.bags > 0 then
        GameTooltip:AddLine(string.format(L["TIP_BAGS"], g.places.bags), 0.8, 0.8, 0.8)
    end
    if not CF.db.tooltipCounts and g.held then
        local list = {}
        for name, h in pairs(g.held) do list[#list + 1] = { name = name, h = h, n = h.mail + h.bags + h.bank } end
        table.sort(list, function(a, b) return a.n > b.n end)
        for _, x in ipairs(list) do
            GameTooltip:AddDoubleLine(x.name, CF.Inventory:Describe(x.h), 1, 1, 1, 1, 0.82, 0.38)
        end
    end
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
            local left = e.owner and (src and src.isAll)
                and string.format(L["TIP_MAIL_LINE_ALL"], e.owner, tostring(e.subject or "?"))
                or string.format(L["TIP_MAIL_LINE"], tostring(e.subject or "?"), tostring(e.sender or "?"))
            GameTooltip:AddDoubleLine(left, string.format(L["TIP_MAIL_RIGHT"], e.count,
                math.max(0, math.floor(e.days))), 1, 1, 1, 1, 0.33, 0.33)
        end
    elseif g.minDays then
        GameTooltip:AddLine(string.format(L["TIP_EXPIRES"], math.max(0, math.floor(g.minDays))), 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function BuildRow(parent, i)
    local row = CreateFrame("Button", "CourierForeverRow" .. i, parent)
    row:SetHeight(ROW_H)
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
        if not userInput or not row.group or row.group.isGold then return end
        local n = tonumber(self:GetText())
        if n and n > 0 then
            -- Sending is capped by what's in the mailbox; an order may ask for more than is there now.
            if Live() then
                n = math.min(n, row.group.count)
            elseif OwnSnapshot() then
                n = math.min(n, BankUnits(row.group))
            end
            Sel()[row.group.itemID] = n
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

    row.where = Kit.Text(row, 10, C.muted)
    row.where:SetPoint("RIGHT", row.days, "LEFT", -6, 0)
    row.where:SetJustifyH("RIGHT")
    row.where:SetWordWrap(false)

    row.name = Kit.Text(row, 12)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row.where, "LEFT", -4, 0)
    row.name:SetWordWrap(false)

    row:SetScript("OnClick", function()
        if row.group and RowSelectable(row.group) then
            Select(row.group, not IsTicked(row.group))
            W:Refresh()
        end
    end)
    row:SetScript("OnEnter", RowOnEnter)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = row
end

local function SetOffset(n)
    local maxOffset = math.max(0, #visible - rowsShown)
    n = math.min(maxOffset, math.max(0, math.floor(n + 0.5)))
    if n ~= offset then
        offset = n
        UpdateRows()
    end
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

local function PlaceOptions()
    local list = { { key = "ALL", label = L["PLACE_ALL"] }, { key = "mail", label = L["PLACE_MAILBOX"] },
                   { key = "bags", label = L["PLACE_BAGS_LABEL"] } }
    if not Live() then list[#list + 1] = { key = "bank", label = L["PLACE_BANK_LABEL"] } end
    return list
end

local function CharacterOptions()
    local list = {}
    local snaps = CF.Snapshot:List()
    if #snaps > 1 then
        list[1] = { key = CF.Snapshot.ALL, label = string.format(L["ALL_CHARS_N"], #snaps), short = L["ALL_CHARS"],
                    color = C.goldText }
    end
    for _, s in ipairs(snaps) do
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

local function Tab(parent, key, text, x)
    local tab = CreateFrame("Button", "CourierForeverTab_" .. key, parent)
    tab:SetSize(120, TABS_H)
    tab:SetPoint("BOTTOMLEFT", x, 0)
    tab.bg = Kit.Fill(tab, { 0, 0, 0, 0 })
    tab.bar = tab:CreateTexture(nil, "OVERLAY")
    tab.bar:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1)
    tab.bar:SetPoint("BOTTOMLEFT", 6, 0)
    tab.bar:SetPoint("BOTTOMRIGHT", -6, 0)
    tab.bar:SetHeight(2)
    tab.label = Kit.Text(tab, 13)
    tab.label:SetPoint("CENTER")
    tab.label:SetText(text)
    tab:SetScript("OnEnter", function(self) self.hover = true; PaintTabs() end)
    tab:SetScript("OnLeave", function(self) self.hover = false; PaintTabs() end)
    tab:SetScript("OnClick", function() W:SelectTab(key) end)
    return tab
end

-- Removing an order or a stock rule asks first (user, 2026-12-17); Shift-click removes at once.
local CONFIRM = "COURIER_FOREVER_REMOVE"
StaticPopupDialogs[CONFIRM] = {
    text = "%s",
    button1 = L["CONFIRM_REMOVE"],
    button2 = L["CONFIRM_KEEP"],
    OnAccept = function(_, data) if type(data) == "function" then data() end end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local function Confirm(text, fn)
    if IsShiftKeyDown() then
        fn()
    else
        StaticPopup_Show(CONFIRM, text, nil, fn)
    end
end
W.Confirm = function(_, text, fn) Confirm(text, fn) end -- the Routes tab's rules (UI/Routes.lua)

local function BuildOrderRow(parent, i)
    local row = CreateFrame("Frame", "CourierForeverOrderRow" .. i, parent)
    row:SetHeight(ORDER_ROW_H)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, -10 - (i - 1) * (ORDER_ROW_H + 2))
    row:SetPoint("RIGHT", parent, "RIGHT", -20, 0) -- room for the scroll bar
    Kit.Fill(row, C.card)
    Kit.Border(row, C.cardBorder)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(26, 26)
    row.icon:SetPoint("LEFT", 8, 0)
    row.name = Kit.Text(row, 12)
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 2)
    row.forText = Kit.Text(row, 11, C.muted)
    row.forText:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
    row.forText:SetPoint("RIGHT", row, "RIGHT", -96, 0) -- stops left of the progress; the tooltip has it in full
    row.forText:SetJustifyH("LEFT")
    row.forText:SetWordWrap(false)
    row.held = Kit.Text(row, 10, C.muted)
    row.held:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, -2)
    row.held:SetPoint("RIGHT", row, "RIGHT", -96, 0)
    row.held:SetWordWrap(false)
    row.progress = Kit.Text(row, 13, C.goldText)
    row.progress:SetPoint("RIGHT", row, "RIGHT", -36, 0)
    row.progress:SetJustifyH("RIGHT")
    row.craft = Kit.Button(row, L["CRAFT_BTN"], 50, function()
        if row.order and row.suggest then CF.Crafts:Apply(row.order) end
    end, "CourierForeverOrderRow" .. i .. "Craft")
    row.craft:SetHeight(20)
    row.craft:SetPoint("RIGHT", -86, 0)
    row.craft:Hide()
    row.craft:HookScript("OnEnter", function(self)
        local s = row.suggest
        if not s then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["CRAFT_BTN"])
        GameTooltip:AddLine(string.format(s.self and L["CRAFT_TIP"] or L["CRAFT_TIP_ALT"], s.crafter, s.prof or "?",
            s.makes, s.order.name, s.crafts, s.short), 1, 1, 1, true)
        for _, r in ipairs(s.reagents) do
            GameTooltip:AddDoubleLine(string.format("%s %d / %d", r.name, math.min(r.have + r.ordered, r.need), r.need),
                r.add > 0 and string.format(L["REAGENTS_TIP_ORDER"], r.add) or L["REAGENTS_TIP_OK"],
                0.9, 0.9, 0.9, 1, 0.82, 0)
        end
        GameTooltip:Show()
    end)
    row.craft:HookScript("OnLeave", function() GameTooltip:Hide() end)
    row.cancel = Kit.Button(row, "", 22, function()
        local x, o = row.rule, row.order
        if x then
            Confirm(string.format(L["CONFIRM_RULE"], x.rule.name or "?", x.rule.qty, x.owner),
                function() CF.Stock:Remove(x.owner, x.itemID) end)
        elseif o then
            local text = string.format(L["CONFIRM_ORDER"], o.requester, o.name or "?", o.filled, o.qty)
            if o.craftBy then text = text .. "\n" .. string.format(L["CONFIRM_ORDER_CRAFT"], o.craftBy) end
            Confirm(text, function() CF.Orders:Cancel(o.id) end)
        end
    end, "CourierForeverOrderRow" .. i .. "Cancel")
    row.cancel:SetHeight(22)
    row.cancel:SetPoint("RIGHT", -8, 0)
    local x = Kit.Text(row.cancel, 13, C.goldText)
    x:SetPoint("CENTER", 0, 1)
    x:SetText("×")
    row.cancel:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(row.cancelTip or L["ORDER_CANCEL_TIP"])
        GameTooltip:AddLine(L["CONFIRM_SHIFT_TIP"], 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    row.cancel:HookScript("OnLeave", function() GameTooltip:Hide() end)
    row:EnableMouse(true)
    row:SetScript("OnEnter", function(self)
        local it = self.order or (self.rule and self.rule.rule)
        if not it then return end
        local id = self.order and self.order.itemID or self.rule.itemID
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if it.link then GameTooltip:SetHyperlink(it.link) else GameTooltip:SetText(it.name or "?") end
        if self.rule then
            GameTooltip:AddLine(string.format(L["STOCK_TIP"], self.rule.owner, it.qty), 1, 0.82, 0, true)
        end
        -- the row's two text lines in full (they're cut to fit the row)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(self.name:GetText() .. "  " .. (self.forText:GetText() or ""), 1, 0.82, 0, true)
        GameTooltip:AddLine(self.held:GetText() or "", 0.8, 0.8, 0.8, true)
        if not CF.db.tooltipCounts then CF.Inventory:AddTooltipLines(GameTooltip, id, true) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    orderRows[i] = row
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

    -- Banner: logo, name, mode line, close. Drag handle away from a mailbox.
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

    -- Tab bar (Bulwark's style): Items | Orders
    local tabBar = CreateFrame("Frame", nil, win)
    tabBar:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, 0)
    tabBar:SetPoint("TOPRIGHT", banner, "BOTTOMRIGHT", 0, 0)
    tabBar:SetHeight(TABS_H)
    Kit.Fill(tabBar, C.panel)
    Kit.FadeLine(tabBar, 0, C.gold)
    Kit.HLine(tabBar, -TABS_H + 1, C.line)
    win.tabItems = Tab(tabBar, "items", L["TAB_ITEMS"], 8)
    win.tabOrders = Tab(tabBar, "orders", L["TAB_ORDERS"], 130)
    win.tabRoutes = Tab(tabBar, "routes", L["TAB_ROUTES"], 252)

    -- Items page
    local items = CreateFrame("Frame", nil, win)
    items:SetAllPoints()
    win.itemsPage = items
    win.search = Kit.EditBox(items, 150, "CourierForeverSearch", L["SEARCH"], true)
    win.search:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -TOP - 12)
    win.search:HookScript("OnTextChanged", function()
        offset = 0
        W:Refresh()
    end)
    function win.search:OnCleared()
        offset = 0
        W:Refresh()
    end
    win.placeButton = Kit.Dropdown(items, 100, PlaceOptions, function() return Where() end, function(key)
        CF.db.place = key
        offset = 0
        W:Refresh()
    end, "CourierForeverPlace", 140)
    win.placeButton:SetPoint("LEFT", win.search, "RIGHT", 8, 0)
    Kit.Tooltip(win.placeButton, L["PLACE_TIP_TITLE"], L["PLACE_TIP"])
    win.catButton = Kit.Dropdown(items, 140, CategoryOptions, function() return CF.db.category or "ALL" end,
        function(key)
            CF.db.category = key
            offset = 0
            W:Refresh()
        end, "CourierForeverCategory")
    win.catButton:SetPoint("TOPRIGHT", win, "TOPRIGHT", -12, -TOP - 11)

    win.all = Kit.Check(items, "CourierForeverSelectAll", function(on)
        for _, g in ipairs(visible) do Select(g, on) end
        W:Refresh()
    end)
    win.all:SetPoint("TOPLEFT", win, "TOPLEFT", 16, -TOP - 44)
    Kit.Tooltip(win.all, L["SELECT_ALL"], L["SELECT_ALL_TIP"])
    win.allLabel = Kit.Text(items, 11, C.muted)
    win.allLabel:SetPoint("LEFT", win.all, "RIGHT", 6, 0)
    win.allLabel:SetText(L["SELECT_ALL"])
    -- Snapshot mode: whose mailbox, in the header row [in-game 2026-12-05: in the banner it collided with the title]
    win.charPick = Kit.Dropdown(items, 196, CharacterOptions, function() return W.viewChar end, function(key)
        W.viewChar = key
        offset = 0
        W:Refresh()
    end, "CourierForeverCharacter", 240)
    win.charPick:SetHeight(22)
    win.charPick:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -TOP - 41)
    win.charPick:Hide()
    win.info = Kit.Text(items, 11, C.muted)
    win.info:SetJustifyH("RIGHT")
    win.info:SetWordWrap(false)
    Kit.HLine(items, LIST_TOP + 2, C.line, 10)

    -- Standing-order strips (live)
    for i = 1, MAX_STRIPS do
        local s = CreateFrame("Frame", "CourierForeverOrderStrip" .. i, items)
        s:SetHeight(STRIP_H - 4)
        s:SetPoint("TOPLEFT", win, "TOPLEFT", 10, LIST_TOP - 2 - (i - 1) * STRIP_H)
        s:SetPoint("RIGHT", win, "RIGHT", -10, 0)
        Kit.Fill(s, C.selected)
        Kit.Border(s, C.goldDim)
        s.text = Kit.Text(s, 11)
        s.text:SetPoint("LEFT", 8, 0)
        s.text:SetPoint("RIGHT", s, "RIGHT", -66, 0)
        s.text:SetWordWrap(false)
        s.fill = Kit.Button(s, L["FILL"], 54, function() if s.req then Fill(s.req) end end,
            "CourierForeverOrderStrip" .. i .. "Fill")
        s.fill:SetHeight(20)
        s.fill:SetPoint("RIGHT", -4, 0)
        Kit.Tooltip(s.fill, L["FILL"], L["FILL_TIP"])
        s:Hide()
        strips[i] = s
    end

    for i = 1, MAX_ROWS do BuildRow(items, i) end
    win.empty = Kit.Text(items, 12, C.muted)
    win.empty:SetPoint("TOP", win, "TOP", 0, LIST_TOP - 24)
    win.empty:SetWidth(WIDTH - 60)
    win.empty:SetJustifyH("CENTER")
    win.scrollBar = Kit.ScrollBar(items, "CourierForeverScrollBar", {
        Total = function() return #visible end,
        Shown = function() return rowsShown end,
        Offset = function() return offset end,
        SetOffset = function(n) SetOffset(n) end,
    })
    items:EnableMouseWheel(true)
    items:SetScript("OnMouseWheel", function(_, delta) SetOffset(offset - delta * 3) end)

    -- Orders page
    local ordersPage = CreateFrame("Frame", nil, win)
    ordersPage:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -TOP)
    ordersPage:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, FOOTER_H)
    win.ordersPage = ordersPage
    for i = 1, ORDER_ROWS do BuildOrderRow(ordersPage, i) end
    win.ordersEmpty = Kit.Text(ordersPage, 12, C.muted)
    win.ordersEmpty:SetPoint("TOP", 0, -30)
    win.ordersEmpty:SetWidth(WIDTH - 60)
    win.ordersEmpty:SetJustifyH("CENTER")
    win.ordersEmpty:SetText(L["ORDERS_EMPTY"])
    ordersPage:EnableMouseWheel(true)
    ordersPage:SetScript("OnMouseWheel", function(_, delta)
        orderOffset = math.max(0, orderOffset - delta)
        UpdateOrders()
    end)
    win.orderScroll = Kit.ScrollBar(ordersPage, "CourierForeverOrderScrollBar", {
        Total = function() return orderTotal end,
        Shown = function() return ORDER_ROWS end,
        Offset = function() return orderOffset end,
        SetOffset = function(n)
            orderOffset = math.max(0, math.floor(n + 0.5))
            UpdateOrders()
        end,
    })
    win.orderScroll:SetPoint("TOPRIGHT", ordersPage, "TOPRIGHT", -7, -10)
    win.orderScroll:SetHeight(ORDER_ROWS * (ORDER_ROW_H + 2) - 2)
    win.orderScroll:Hide()
    ordersPage:Hide()

    -- Routes page (v0.11.0, UI/Routes.lua)
    local routesPage = CreateFrame("Frame", nil, win)
    routesPage:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -TOP)
    routesPage:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, FOOTER_H)
    win.routesPage = routesPage
    CF.RoutesUI:Build(routesPage)
    routesPage:Hide()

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
    win.to = Kit.EditBox(lf, 176, "CourierForeverTo", L["TO_PLACEHOLDER"])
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
    -- Take: the ticked items (and gold) into this character's bags; no recipient needed.
    win.take = Kit.Button(lf, L["TAKE"], 112, function()
        if CF.Dispatcher.job then
            CF.Dispatcher:Stop(L["STOP_USER"])
            return
        end
        local plan = CF.Dispatcher:PlanTake(W.selected, W.takeGold)
        if CF.Dispatcher:StartTake(plan) then
            W.selected = {}
            W.takeGold = false
        end
        W:Refresh()
    end, "CourierForeverTake")
    win.take:SetHeight(24)
    win.take:SetPoint("TOPRIGHT", -12, -12)
    Kit.Tooltip(win.take, L["TAKE"], L["TAKE_TIP"])

    -- Note (snapshot / orders) and the Order button (snapshot)
    win.note = Kit.Text(footer, 12, C.muted)
    win.note:SetPoint("TOPLEFT", 14, -16)
    win.note:SetPoint("RIGHT", footer, "RIGHT", -14, 0)
    win.note:SetJustifyV("TOP")
    win.note:SetSpacing(3)
    win.orderBtn = Kit.Button(footer, L["ORDER_BTN"], 112, function()
        if OwnSnapshot() then
            local parts = {}
            for id, qty in pairs(W.pullSel) do
                local g = src and src.byID[id]
                parts[#parts + 1] = string.format("%s ×%d", g and g.name or ("item " .. id), qty)
            end
            table.sort(parts)
            if CF.Bank:AddPicks(W.pullSel) > 0 then CF:Print(L["PULL_MARKED"], table.concat(parts, ", ")) end
            W.pullSel = {}
            W:Refresh()
            return
        end
        local placed = {}
        local names = {}
        for id, qty in pairs(W.orderSel) do
            local g = src and src.byID[id]
            if g then
                CF.Orders:Add(g, qty)
                placed[id] = qty
                names[id] = g.name
            end
        end
        W.orderSel = {}
        local parts = {}
        for id, n in pairs(placed) do parts[#parts + 1] = string.format("%s ×%d", names[id], n) end
        table.sort(parts)
        if #parts > 0 then CF:Print(L["ORDER_PLACED"], CF.me or "?", table.concat(parts, ", ")) end
        W:SelectTab("orders")
    end, "CourierForeverOrder")
    win.orderBtn:SetHeight(28)
    win.orderBtn:SetPoint("BOTTOMRIGHT", -12, 12)
    win.orderBtn:Hide()
    win.stockBtn = Kit.Button(footer, L["STOCK_BTN"], 112, function()
        local parts = {}
        for id, qty in pairs(W.orderSel) do
            local g = src and src.byID[id]
            if g then
                CF.Stock:Set(g, qty)
                parts[#parts + 1] = string.format("%s %d", g.name, qty)
            end
        end
        W.orderSel = {}
        table.sort(parts)
        if #parts > 0 then CF:Print(L["STOCK_SET"], CF.me or "?", table.concat(parts, ", ")) end
        W:SelectTab("orders")
    end, "CourierForeverStock")
    win.routeSend = Kit.Button(footer, L["ROUTE_SEND"], 112, function()
        if CF.Routes.queue then CF.Routes:Stop() else CF.Routes:SendAll() end
        W:Refresh()
    end, "CourierForeverRouteSend")
    win.routeSend:SetHeight(28)
    win.routeSend:SetPoint("BOTTOMRIGHT", -12, 12)
    win.routeSend:Hide()
    Kit.Tooltip(win.routeSend, L["ROUTE_SEND"], L["ROUTE_SEND_TIP"])
    win.stockBtn:SetHeight(28)
    win.stockBtn:SetPoint("BOTTOMRIGHT", -12, 44)
    win.stockBtn:Hide()
    Kit.Tooltip(win.stockBtn, L["STOCK_BTN"], L["STOCK_BTN_TIP"])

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
    if Live() then
        W.tab = "items"
        if strtrim(win.to:GetText() or "") == "" then
            win.to:SetText(CF.Roster:LastRecipient() or "")
            win.to:UpdatePlaceholder()
        end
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
    CF.Orders:OnChange(function() W:Refresh() end)
    CF.Stock:OnChange(function() W:Refresh() end)
    CF.Routes:OnChange(function() W:Refresh() end)
    CF.Inventory:OnChange(function() W:Refresh() end)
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
