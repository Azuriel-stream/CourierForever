local ADDON_NAME, CF = ...

-- v0.8.0 (user design 2026-12-17):
-- * Minimum stock: "keep 40 Silk Cloth on Kaelen". A character's stock = bags + bank + mailbox as last seen, plus
--   what Courier mailed to it since its last mailbox read (in transit). When it falls short, Courier keeps one open
--   standing order (marked auto) at the shortfall: it grows the order, and shrinks or closes it when stock comes back
--   another way. Rules are checked on the owner's login and whenever its bags, bank or mailbox change; never before
--   its bank was seen once (or everything there would be ordered), never while a send/take/bank job runs.
--   CF.db.stock[realm][name][itemID] = { qty, name, icon, link, quality }
--   CF.db.transit[realm][name][itemID] = { n = units, at = time }  (cleared when that character reads its mailbox)
-- * Expiry alert: at login, mail expiring within expiryWarnDays on any character's mailbox snapshot.
local S = CF:RegisterModule("Stock")
local Utils = CF.Utils
local L = CF.L
local DAY = 86400

S.listeners = {}
function S:OnChange(fn) table.insert(self.listeners, fn) end
local function Notify()
    for _, fn in ipairs(S.listeners) do pcall(fn) end
end

local function Realm() return CF.realm or Utils.Realm() end

local function Branch(root, ...)
    local t = root
    for i = 1, select("#", ...) do
        local k = select(i, ...)
        t[k] = t[k] or {}
        t = t[k]
    end
    return t
end

---------------------------------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------------------------------
function S:Rules(name) return Branch(CF.db.stock, Realm(), name) end

-- Every rule on this realm: { { owner =, itemID =, rule = }, ... } by owner, then item name.
function S:List()
    local list = {}
    for owner, rules in pairs(CF.db.stock[Realm()] or {}) do
        for id, r in pairs(rules) do list[#list + 1] = { owner = owner, itemID = id, rule = r } end
    end
    table.sort(list, function(a, b)
        if a.owner ~= b.owner then return a.owner < b.owner end
        return (a.rule.name or "") < (b.rule.name or "")
    end)
    return list
end

-- Keep `qty` of an item (a view group or { itemID, name, icon, link, quality }) on the logged-in character.
function S:Set(g, qty)
    if not (g and g.itemID and qty and qty > 0 and CF.me) then return end
    self:Rules(CF.me)[g.itemID] = { qty = qty, name = g.name, icon = g.icon, link = g.link, quality = g.quality }
    Notify()
    self:CheckSoon(0.1)
end

-- Removing a rule leaves its open order alone (cancel that on the Orders tab).
function S:Remove(owner, itemID)
    local rules = (CF.db.stock[Realm()] or {})[owner]
    if rules then rules[itemID] = nil end
    Notify()
end

---------------------------------------------------------------------------------------------------
-- Stock
---------------------------------------------------------------------------------------------------
function S:Transit(name, itemID)
    local t = ((CF.db.transit[Realm()] or {})[name] or {})[itemID]
    return t and t.n or 0
end

-- Units `name` holds anywhere (bags + bank + mailbox as last seen + mailed to it since), and the places.
function S:Have(name, itemID)
    local h = CF.Inventory:Holdings(itemID)[name]
    local transit = self:Transit(name, itemID)
    local have = (h and (h.mail + h.bags + h.bank) or 0) + transit
    return have, h, transit
end

function S:BankSeen(name)
    local d = CF.Inventory:Data(name)
    return d ~= nil and d.bankAt ~= nil
end

-- The logged-in character's open order for an item (auto or not).
local function MyOrder(itemID)
    for _, o in ipairs(CF.Orders:Open()) do
        if o.itemID == itemID and Utils.SameName(o.requester, CF.me) then return o end
    end
end

local function Busy() return CF.Dispatcher.job ~= nil or (CF.Bank and CF.Bank.job ~= nil) end

function S:Check()
    if not CF.me or not self:BankSeen(CF.me) then return end
    if Busy() then
        self:CheckSoon()
        return
    end
    local placed = {}
    for id, r in pairs(self:Rules(CF.me)) do
        local have = self:Have(CF.me, id)
        if r.craft then have = have + CF.Crafts:Craftable(CF.me, id) end -- reagents ordered instead (v0.9.0)
        local need = math.max(0, r.qty - have)
        local o = MyOrder(id)
        local rem = o and CF.Orders:Remaining(o) or 0
        if need > rem then
            CF.Orders:Add({ itemID = id, name = r.name, icon = r.icon, link = r.link, quality = r.quality },
                need - rem, true)
            placed[#placed + 1] = string.format(L["STOCK_ORDERED_ITEM"], r.name, need - rem, have, r.qty)
        elseif o and o.auto and rem > need then
            CF.Orders:Shrink(o, rem - need)
        end
    end
    table.sort(placed)
    if #placed > 0 then CF:Print(L["STOCK_ORDERED"], CF.me, table.concat(placed, ", ")) end
end

local pending = false
function S:CheckSoon(delay)
    if pending then return end
    pending = true
    C_Timer.After(delay or 2, function()
        pending = false
        S:Check()
    end)
end

-- A Courier mail went out: it counts for the recipient until the recipient reads its mailbox.
local function Sent(to, items)
    local mine = Branch(CF.db.transit, Realm(), to)
    local now = time()
    for id, n in pairs(items) do
        if n > 0 then
            local t = mine[id] or { n = 0 }
            t.n, t.at = t.n + n, now
            mine[id] = t
        end
    end
    Notify()
end

local function InboxRead()
    if not (CF.Inbox.isOpen and CF.Inbox.scanned and CF.me) then return end
    local realm = CF.db.transit[Realm()]
    if realm and realm[CF.me] then
        realm[CF.me] = nil -- the mailbox snapshot holds it now (Snapshot saves first: earlier in the TOC)
        Notify()
    end
    S:CheckSoon()
end

---------------------------------------------------------------------------------------------------
-- Expiry alert
---------------------------------------------------------------------------------------------------
-- Mail expiring within `days` on every character's snapshot, soonest first:
-- { { name =, soonest = seconds, items = { { name =, n =, left = seconds }, ... } }, ... }
function S:Expiring(days)
    local now, list = time(), {}
    for name, s in pairs(CF.db.snapshots[Realm()] or {}) do
        local byItem, items, soonest = {}, {}, nil
        for _, g in ipairs(s.groups or {}) do
            for _, e in ipairs(g.e or {}) do
                local left = (e.x or 0) - now
                if left > 0 and math.floor(left / DAY) <= days then
                    local it = byItem[g.id]
                    if not it then
                        it = { name = g.name or ("item " .. tostring(g.id)), n = 0, left = left }
                        byItem[g.id] = it
                        items[#items + 1] = it
                    end
                    it.n = it.n + (e.c or 0)
                    it.left = math.min(it.left, left)
                    soonest = math.min(soonest or left, left)
                end
            end
        end
        if soonest then
            table.sort(items, function(a, b) return a.left < b.left end)
            list[#list + 1] = { name = name, soonest = soonest, items = items }
        end
    end
    table.sort(list, function(a, b) return a.soonest < b.soonest end)
    return list
end

local function Left(sec)
    local d = math.floor(sec / DAY)
    if d >= 1 then return string.format(L["EXPIRY_DAYS"], d) end
    return string.format(L["EXPIRY_HOURS"], math.max(1, math.floor(sec / 3600)))
end

local MAX_ITEMS = 5
function S:ReportExpiring(quiet)
    local days = CF.db.expiryWarnDays or 3
    local list = self:Expiring(days)
    if #list == 0 then
        if not quiet then CF:Print(L["EXPIRY_NONE"], days) end
        return 0
    end
    CF:Print(L["EXPIRY_HEADER"], days)
    for _, c in ipairs(list) do
        local parts = {}
        for i, it in ipairs(c.items) do
            if i > MAX_ITEMS then
                parts[#parts + 1] = string.format(L["EXPIRY_MORE"], #c.items - MAX_ITEMS)
                break
            end
            parts[#parts + 1] = string.format("%s ×%d (%s)", it.name, it.n, Left(it.left))
        end
        print(string.format("  %s: %s", c.name, table.concat(parts, ", ")))
    end
    return #list
end

---------------------------------------------------------------------------------------------------
function S:OnInitialize()
    CF.Dispatcher:OnMailSent(Sent)
    CF.Inventory:OnChange(function() S:CheckSoon() end)
    CF.Inbox:OnChange(InboxRead)
    CF:AddCommand("expiry", function(rest)
        rest = strtrim(rest or ""):lower()
        if rest == "on" or rest == "off" then
            CF.db.expiryAlert = rest == "on"
            CF:Print(L["EXPIRY_SET"], CF.db.expiryAlert and L["ON"] or L["OFF"])
        else
            S:ReportExpiring()
        end
    end)
    CF:AddCommand("stock", function()
        local list = S:List()
        if #list == 0 then
            CF:Print(L["STOCK_NONE"])
            return
        end
        CF:Print(L["STOCK_HEADER"], #list)
        for _, x in ipairs(list) do
            print(string.format("  %s: %s %d / %d", x.owner, x.rule.name or "?", S:Have(x.owner, x.itemID), x.rule.qty))
        end
    end)
end

function S:OnEnable()
    C_Timer.After(4, function()
        if CF.db.expiryAlert ~= false then S:ReportExpiring(true) end
        S:CheckSoon(0.1)
    end)
end
