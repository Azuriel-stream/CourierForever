local ADDON_NAME, CF = ...

-- Standing orders (user design, session 62): a character orders items it needs (from the snapshot view); when
-- another character opens a mailbox that holds them, Courier says so and offers to fill. Any Courier send of the
-- item to the requester counts (Dispatcher:OnMailSent). Partial fills stay open for the rest. The requester hears
-- about progress / completion at its next login. Account-wide: CF.db.orders[realm] = { order, ... }
--   order = { id, itemID, name, icon, link, quality, qty, filled, seen, requester, created, done, from = { [name] = n },
--             auto = true while only minimum stock (Modules/Stock.lua) asked for it,
--             makes = itemID the requester crafts from it, makesFor = who gets the crafted item (an alt crafts),
--             craftBy = the alt that crafts this order's item (Modules/Crafts.lua) }
local O = CF:RegisterModule("Orders")
local Utils = CF.Utils
local L = CF.L

O.listeners = {}

local function Notify()
    for _, fn in ipairs(O.listeners) do pcall(fn) end
end

function O:OnChange(fn) table.insert(self.listeners, fn) end

function O:All()
    local realm = CF.realm or Utils.Realm()
    CF.db.orders[realm] = CF.db.orders[realm] or {}
    return CF.db.orders[realm]
end

function O:Remaining(o) return math.max(0, o.qty - o.filled) end

-- Open orders (not done), oldest first.
function O:Open()
    local list = {}
    for _, o in ipairs(self:All()) do
        if not o.done then list[#list + 1] = o end
    end
    return list
end

-- Order `qty` of an item for the logged-in character. An open order for the same item grows instead.
-- auto: placed by minimum stock; an order someone placed by hand never becomes auto (and so is never shrunk).
-- requester: another character (crafting suggestions order reagents for the requester of the item); default: you.
function O:Add(g, qty, auto, requester)
    requester = requester or CF.me
    if not (g and qty and qty > 0 and requester) then return end
    for _, o in ipairs(self:All()) do
        if not o.done and o.itemID == g.itemID and Utils.SameName(o.requester, requester) then
            o.qty = o.qty + qty
            if not auto then o.auto = nil end
            Notify()
            return o
        end
    end
    CF.db.nextOrderId = (CF.db.nextOrderId or 0) + 1
    local o = {
        id = CF.db.nextOrderId, itemID = g.itemID, name = g.name, icon = g.icon, link = g.link, quality = g.quality,
        qty = qty, filled = 0, seen = 0, requester = requester, created = time(), from = {}, auto = auto or nil,
    }
    table.insert(self:All(), o)
    Notify()
    return o
end

-- Something on an order changed outside Add / Shrink / Cancel: redraw.
function O:Touch() Notify() end

-- Minimum stock needs less: lower the order by n; nothing left to send closes it (done if part came, else removed).
function O:Shrink(o, n)
    o.qty = math.max(o.filled, o.qty - n)
    if o.qty <= o.filled then
        if o.filled == 0 then
            self:Cancel(o.id)
            return
        end
        o.done = time()
    end
    Notify()
end

function O:Cancel(id)
    local list = self:All()
    for i = #list, 1, -1 do
        if list[i].id == id then table.remove(list, i) end
    end
    Notify()
end

-- What this character could fill an order from: here = mailbox + bags (sendable now), bank = its own bank as last
-- seen (not soulbound; it has to be fetched first).
function O:Sources(itemID)
    local g = CF.Inbox.isOpen and CF.Inbox.byID[itemID]
    local here = (g and g.count or 0) + CF.Inventory:Sendable(itemID)
    local h = CF.me and CF.Inventory:Holdings(itemID)[CF.me]
    return here, h and h.bankFree or 0
end

-- At a mailbox: open orders of other characters that this character can (partly) fill from the mailbox and its
-- bags, or that its bank holds, grouped by requester.
-- { { requester =, items = { { order =, remaining =, here =, bank = }, ... }, here = total here }, ... }
function O:ForHere()
    if not CF.Inbox.isOpen then return {} end
    local byReq, list = {}, {}
    for _, o in ipairs(self:Open()) do
        local here, bank = self:Sources(o.itemID)
        if (here > 0 or bank > 0) and not Utils.SameName(o.requester, CF.me) then
            local r = byReq[o.requester]
            if not r then
                r = { requester = o.requester, items = {} }
                byReq[o.requester] = r
                list[#list + 1] = r
            end
            r.items[#r.items + 1] = { order = o, remaining = self:Remaining(o), here = here, bank = bank }
            r.here = (r.here or 0) + here
        end
    end
    return list
end

-- "Small Egg ×15 (25 here), Raptor Egg ×10 (4 here, 30 in your bank)"
function O:Describe(r)
    local parts = {}
    for _, it in ipairs(r.items) do
        if it.bank > 0 and it.here > 0 then
            parts[#parts + 1] = string.format(L["ORDER_ITEM_HERE_BANK"], it.order.name, it.remaining, it.here, it.bank)
        elseif it.bank > 0 then
            parts[#parts + 1] = string.format(L["ORDER_ITEM_BANK"], it.order.name, it.remaining, it.bank)
        else
            parts[#parts + 1] = string.format(L["ORDER_ITEM_HERE"], it.order.name, it.remaining, it.here)
        end
    end
    return table.concat(parts, ", ")
end

-- "you (bank 20) · Culter Vault (mail 20, bank 40)": who holds an order's item, the requester first.
function O:HeldText(o)
    local mine, others = nil, {}
    for _, x in ipairs(CF.Inventory:HoldersList(o.itemID)) do
        local where = CF.Inventory:Describe(x.h):gsub(" · ", ", ")
        if Utils.SameName(x.name, o.requester) then
            mine = string.format(L["HELD_OWN"], x.name, where)
        else
            others[#others + 1] = string.format("%s (%s)", x.name, where)
        end
    end
    if mine then table.insert(others, 1, mine) end
    return #others > 0 and table.concat(others, " · ") or nil
end

-- A Courier mail went out: count it toward the recipient's open orders.
function O:Delivered(recipient, items)
    local changed = false
    for _, o in ipairs(self:Open()) do
        local n = items[o.itemID]
        if n and n > 0 and Utils.SameName(o.requester, recipient) then
            local use = math.min(n, self:Remaining(o))
            if use > 0 then
                items[o.itemID] = n - use
                o.filled = o.filled + use
                o.from[CF.me or "?"] = (o.from[CF.me or "?"] or 0) + use
                changed = true
                if o.filled >= o.qty then
                    o.done = time()
                    CF:Print(L["ORDER_DONE_SENDER"], o.requester, o.name, o.qty)
                else
                    CF:Print(L["ORDER_PROGRESS_SENDER"], o.requester, o.name, o.filled, o.qty, self:Remaining(o))
                end
            end
        end
    end
    if changed then Notify() end
end

-- At login: the requester hears what happened to its orders; finished ones are then cleared.
function O:ReportToRequester()
    local list = self:All()
    for i = #list, 1, -1 do
        local o = list[i]
        if Utils.SameName(o.requester, CF.me) then
            local who = {}
            for name, n in pairs(o.from or {}) do who[#who + 1] = string.format("%s ×%d", name, n) end
            table.sort(who)
            if o.done then
                CF:Print(L["ORDER_DONE_REQUESTER"], o.name, o.qty, table.concat(who, ", "))
                table.remove(list, i)
            elseif o.filled > (o.seen or 0) then
                CF:Print(L["ORDER_PROGRESS_REQUESTER"], o.name, o.filled, o.qty, table.concat(who, ", "))
                o.seen = o.filled
            end
        end
    end
end

-- Once per mailbox visit: tell the player which orders this mailbox can fill.
local announced = false
local function Announce()
    if announced or not CF.Inbox.isOpen or not CF.Inbox.scanned then return end
    local here = O:ForHere()
    if #here == 0 then return end
    announced = true
    for _, r in ipairs(here) do
        CF:Print(L["ORDER_NOTICE"], r.requester, O:Describe(r))
    end
end

function O:OnInitialize()
    CF.Dispatcher:OnMailSent(function(to, items) O:Delivered(to, items) end)
    CF.Inbox:OnChange(Announce)
    CF.Inbox:OnClosed(function() announced = false end)
    CF:AddCommand("orders", function()
        local open = O:Open()
        if #open == 0 then
            CF:Print(L["ORDERS_NONE"])
            return
        end
        CF:Print(L["ORDERS_HEADER"], #open)
        for _, o in ipairs(open) do
            print(string.format("  %s: %s %d / %d", o.requester, o.name, o.filled, o.qty))
        end
    end)
end

function O:OnEnable()
    self:ReportToRequester()
end
