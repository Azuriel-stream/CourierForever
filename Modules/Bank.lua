local ADDON_NAME, CF = ...

-- v0.7.0 bank helper (user decisions 2026-12-17): while the bank is open,
--   * Pull list: what to take out of the bank = open standing orders of other characters that this bank can fill
--     (what this character's bags and mailbox don't already cover) + items the player marked "pull" from their own
--     snapshot (CF.db.pulls[realm][name][itemID] = units).
--   * Put away: top up what the bank already holds: bag stacks of items the bank has go onto its partial stacks, then
--     free bank slots. Never units an open order needs, never what was taken out this visit. Soulbound items only if
--     they stack (user decision 2026-12-27, v0.13.1): food and the like, not a spare copy of worn gear.
--     v0.13.0: per item the player can untick it (stays in the bags) or hold some back ("keep 20"), remembered per
--     character (CF.db.bankKeep[realm][name][itemID] = { off =, keep = }).
-- Moves use the same container calls as the bags (split / pick up + drop), one per tick, waiting until both slots
-- unlock again. Bank bags are 6..14 (Enum.BagIndex.CharacterBankTab_1..9) and readable only while the bank is open.
local B = CF:RegisterModule("Bank")
local Utils = CF.Utils
local L = CF.L

local BANK_FIRST, BANK_LAST = 6, 14
local TICK = 0.15
local MOVE_WAIT = 3     -- seconds for both slots of a move to unlock
local MOVE_MAX = 300    -- moves per job at most
local TRACE_MAX = 100

B.job = nil
B.lastResult = nil
B.pulled = {}           -- [itemID] = units taken out of the bank this visit (put away leaves them alone)
B.listeners = {}

local ticker

function B:OnChange(fn) table.insert(self.listeners, fn) end

local function Notify()
    for _, fn in ipairs(B.listeners) do
        local ok, err = pcall(fn)
        if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
    end
end

local function Trace(fmt, ...)
    local job = B.job
    local ok, line = pcall(string.format, "%5.1f  " .. fmt, GetTime() - (job and job.startedAt or GetTime()), ...)
    local t = CF.db.bankTrace
    t[#t + 1] = ok and line or fmt
    while #t > TRACE_MAX do table.remove(t, 1) end
end

local function Realm() return CF.realm or Utils.Realm() end

function B:IsOpen() return CF.Inventory.bankOpen end

---------------------------------------------------------------------------------------------------
-- Picks: items the player marked to take out of their own bank
---------------------------------------------------------------------------------------------------
function B:Picks(name)
    name = name or CF.me
    local realm = Realm()
    CF.db.pulls[realm] = CF.db.pulls[realm] or {}
    local p = CF.db.pulls[realm]
    if name and not p[name] then p[name] = {} end
    return name and p[name] or {}
end

-- sel = { [itemID] = units }; adds to what's already marked. Returns the number of items marked.
function B:AddPicks(sel)
    local picks, n = self:Picks(), 0
    for id, qty in pairs(sel or {}) do
        if type(qty) == "number" and qty > 0 then
            picks[id] = (picks[id] or 0) + qty
            n = n + 1
        end
    end
    Notify()
    return n
end

function B:DropPick(id)
    self:Picks()[id] = nil
    Notify()
end

---------------------------------------------------------------------------------------------------
-- What stays in the bags: the player's choice per item, for this character
---------------------------------------------------------------------------------------------------
local function Choices()
    local realm = Realm()
    CF.db.bankKeep[realm] = CF.db.bankKeep[realm] or {}
    local r = CF.db.bankKeep[realm]
    if not CF.me then return {} end
    r[CF.me] = r[CF.me] or {}
    return r[CF.me]
end

-- unticked?, units to hold back
function B:Choice(itemID)
    local c = Choices()[itemID]
    return c ~= nil and c.off == true, c and c.keep or 0
end

local function SaveChoice(itemID, off, keep)
    Choices()[itemID] = (off or keep > 0) and { off = off or nil, keep = keep > 0 and keep or nil } or nil
    Notify()
end

function B:SetOff(itemID, off)
    local _, keep = self:Choice(itemID)
    SaveChoice(itemID, off and true or false, keep)
end

function B:SetKeep(itemID, n)
    local off = self:Choice(itemID)
    SaveChoice(itemID, off, math.max(0, math.floor(tonumber(n) or 0)))
end

---------------------------------------------------------------------------------------------------
-- Reading the bank and the bags
---------------------------------------------------------------------------------------------------
local function BankBags()
    local list = {}
    for b = BANK_FIRST, BANK_LAST do
        if (C_Container.GetContainerNumSlots(b) or 0) > 0 then list[#list + 1] = b end
    end
    return list
end

local function Stacks(bags, itemID)
    local list = {}
    for _, bag in ipairs(bags) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID == itemID then
                list[#list + 1] = { bag = bag, slot = slot, count = info.stackCount or 1, locked = info.isLocked,
                                     bound = info.isBound }
            end
        end
    end
    return list
end

function B:BankStacks(itemID) return Stacks(BankBags(), itemID) end

-- { [itemID] = units } of everything in the given bags; unbound only when `free`.
local function Units(bags, free)
    local map = {}
    for _, bag in ipairs(bags) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not (free and info.isBound) then
                map[info.itemID] = (map[info.itemID] or 0) + (info.stackCount or 1)
            end
        end
    end
    return map
end

-- An empty bank slot an item can go into: general bank bags first, then profession bags of its kind.
local function FreeBankSlotFor(itemID)
    local fam = C_Item.GetItemFamily and C_Item.GetItemFamily(itemID)
    if type(fam) ~= "number" then fam = 0 end
    for pass = 1, 2 do
        for _, bag in ipairs(BankBags()) do
            local n, family = C_Container.GetContainerNumFreeSlots(bag)
            if type(family) ~= "number" then family = 0 end
            local ok = (pass == 1 and family == 0) or (pass == 2 and family ~= 0 and bit.band(fam, family) ~= 0)
            if ok and n and n > 0 then
                for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
                    if not C_Container.GetContainerItemInfo(bag, slot) then return bag, slot end
                end
            end
        end
    end
    return nil
end

-- Units of open orders (other characters') for an item, and the orders: { { requester =, n = }, ... }
local function OrderNeed(itemID)
    local total, list = 0, {}
    for _, o in ipairs(CF.Orders:Open()) do
        if o.itemID == itemID and not Utils.SameName(o.requester, CF.me) then
            local r = CF.Orders:Remaining(o)
            if r > 0 then
                total = total + r
                list[#list + 1] = { requester = o.requester, n = r }
            end
        end
    end
    return total, list
end

---------------------------------------------------------------------------------------------------
-- Pull list
---------------------------------------------------------------------------------------------------
-- Sorted by name: { { itemID, name, icon, quality, amount, inBank, forOrders, pick, orders = {...} }, ... }
-- amount = what to take out now (orders first, then the pick), capped by what the bank holds (unbound).
function B:PullList()
    if not self:IsOpen() then return {} end
    local inBank = Units(BankBags(), true)
    local wanted = {}  -- [itemID] = { forOrders =, pick =, orders = }
    for _, o in ipairs(CF.Orders:Open()) do
        local id = o.itemID
        if not wanted[id] and not Utils.SameName(o.requester, CF.me) and (inBank[id] or 0) > 0 then
            local total, list = OrderNeed(id)
            -- What this character can already mail: its bags now, its mailbox as last seen.
            local h = CF.Inventory:Holdings(id)[CF.me]
            local have = CF.Inventory:Sendable(id) + (h and h.mail or 0)
            local short = total - have
            if short > 0 then wanted[id] = { forOrders = short, pick = 0, orders = list } end
        end
    end
    for id, qty in pairs(self:Picks()) do
        if (inBank[id] or 0) > 0 and qty > 0 then
            wanted[id] = wanted[id] or { forOrders = 0, pick = 0, orders = {} }
            wanted[id].pick = qty
        end
    end
    local list = {}
    for id, w in pairs(wanted) do
        local c = CF.Inventory:ItemInfo(id)
        local amount = math.min(w.forOrders + w.pick, inBank[id] or 0)
        if amount > 0 then
            list[#list + 1] = {
                itemID = id, name = c.n, icon = c.i, quality = c.q, link = c.l, amount = amount,
                inBank = inBank[id] or 0, forOrders = math.min(w.forOrders, amount), pick = w.pick,
                orders = w.orders,
            }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Free bag slots the pull list needs beyond what tops up partial bag stacks; and the free slots there are.
function B:SlotsNeeded(list)
    local need = 0
    for _, e in ipairs(list) do
        local max = Utils.MaxStack(e.itemID)
        local room = 0
        for _, s in ipairs(Utils.BagStacks(e.itemID)) do
            if not s.bound and not s.locked and s.count < max then room = room + (max - s.count) end
        end
        local rest = math.max(0, e.amount - room)
        need = need + math.ceil(rest / max)
    end
    return need, Utils.FreeBagSlots()
end

---------------------------------------------------------------------------------------------------
-- Put away: top up what the bank already holds
---------------------------------------------------------------------------------------------------
-- A bag stack that may go to the bank: soulbound only if the item stacks.
local function Storable(s, itemID) return not s.bound or Utils.MaxStack(itemID) > 1 end

-- Every bag item that could go to the bank, sorted by name:
-- { { itemID, name, icon, quality, link, inBags, reserved, off, keep, amount }, ... }
-- reserved = just taken out / still wanted by an order / marked to take out: never offered. An item with nothing beyond
-- that isn't listed. amount = what goes after the player's own choice (0 when unticked or all held back).
function B:StoreRows()
    if not self:IsOpen() then return {} end
    local inBank = Units(BankBags(), false)
    local inBags = Units(CF.Inventory.BAGS, false)
    local list, picks = {}, self:Picks()
    for id in pairs(inBags) do
        if (inBank[id] or 0) > 0 then
            -- locked stacks (on a mail, mid-move) can't be moved: count only unlocked ones
            local free, freeMovable, bound, boundMovable = 0, 0, 0, 0
            for _, s in ipairs(Utils.BagStacks(id)) do
                local movable = s.locked and 0 or s.count
                if not s.bound then
                    free, freeMovable = free + s.count, freeMovable + movable
                elseif Storable(s, id) then
                    bound, boundMovable = bound + s.count, boundMovable + movable
                end
            end
            -- only unbound units can be reserved: bound ones are never mailed or taken out by Courier
            local reserved = math.min(free, (B.pulled[id] or 0) + OrderNeed(id) + (picks[id] or 0))
            local n = free + bound
            local offer = math.min(free - reserved, freeMovable) + boundMovable
            if offer > 0 then
                local off, keep = self:Choice(id)
                local c = CF.Inventory:ItemInfo(id)
                list[#list + 1] = {
                    itemID = id, name = c.n, icon = c.i, quality = c.q, link = c.l, inBags = n,
                    reserved = reserved, off = off, keep = keep,
                    amount = off and 0 or math.max(0, math.min(n - reserved - keep, offer)),
                }
            end
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- The rows something goes to the bank from.
function B:PutAwayList()
    local list = {}
    for _, e in ipairs(self:StoreRows()) do
        if e.amount > 0 then list[#list + 1] = e end
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Bank slots holding the pull list's items (for highlights): { ["bag:slot"] = true }, { [bag] = true }
---------------------------------------------------------------------------------------------------
function B:HighlightSlots()
    local slots, bags = {}, {}
    if not self:IsOpen() or self.job then return slots, bags end
    for _, e in ipairs(self:PullList()) do
        for _, s in ipairs(self:BankStacks(e.itemID)) do
            if not s.bound then
                slots[s.bag .. ":" .. s.slot] = true
                bags[s.bag] = true
            end
        end
    end
    return slots, bags
end

---------------------------------------------------------------------------------------------------
-- Moving: one job at a time; tasks { dir = "pull" | "store", itemID, amount, orderLeft }
---------------------------------------------------------------------------------------------------
local function SlotLocked(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    return info ~= nil and info.isLocked
end

local function EndJob(text)
    Trace("end: %s", text)
    if ticker then ticker:Cancel() end
    ticker = nil
    ClearCursor()
    B.job = nil
    B.lastResult = text
    CF:Print(text)
    Notify()
end

local function Moved(job)
    local parts = {}
    for _, t in ipairs(job.tasks) do
        if t.done > 0 then parts[#parts + 1] = string.format("%s ×%d", t.name, t.done) end
    end
    return #parts > 0 and table.concat(parts, ", ") or L["NOTHING"]
end

function B:Stop(reason)
    local job = self.job
    if not job then return end
    local key = job.kind == "pull" and "BANK_PULL_STOPPED" or "BANK_STORE_STOPPED"
    EndJob(string.format(L[key], (tostring(reason):gsub("%.$", "")), Moved(job)))
end

local function Finish(job)
    local key = job.kind == "pull" and "BANK_PULL_DONE" or "BANK_STORE_DONE"
    local text = string.format(L[key], Moved(job))
    local short = {}
    for _, t in ipairs(job.tasks) do
        if t.amount > 0 then short[#short + 1] = string.format("%s ×%d", t.name, t.amount) end
    end
    if #short > 0 then
        local skey = job.kind == "pull" and "BANK_PULL_SHORT" or "BANK_STORE_SHORT"
        text = text .. " " .. string.format(L[skey], table.concat(short, ", "))
    end
    EndJob(text)
end

-- Source stack for `want` units: one of exactly that size, else split it off the smallest bigger one, else the
-- biggest smaller one (whole).
local function PickSource(stacks, want)
    local exact, bigger, smaller
    for _, s in ipairs(stacks) do
        if not s.locked and not s.bound then
            if s.count == want then
                exact = exact or s
            elseif s.count > want then
                if not bigger or s.count < bigger.count then bigger = s end
            elseif not smaller or s.count > smaller.count then
                smaller = s
            end
        end
    end
    if exact then return exact, want end
    if bigger then return bigger, want end
    if smaller then return smaller, smaller.count end
    return nil
end

-- A stack of the item with room for `n` more (the fullest that fits), unbound and unlocked.
local function TopUpTarget(stacks, itemID, n)
    local max, best = Utils.MaxStack(itemID), nil
    for _, s in ipairs(stacks) do
        if not s.locked and not s.bound and s.count + n <= max and (not best or s.count > best.count) then best = s end
    end
    return best
end

-- One move. true = moved (now waiting) or stopped; false = this task is finished.
local function MoveOne(job, t)
    if t.dir == "pull" then
        local src, n = PickSource(B:BankStacks(t.itemID), t.amount)
        if not src then return false end -- nothing (unbound, unlocked) left in the bank
        local dst = TopUpTarget(Utils.BagStacks(t.itemID), t.itemID, n)
        local bag, slot
        if dst then
            bag, slot = dst.bag, dst.slot
        else
            bag, slot = Utils.FreeSlotFor(t.itemID)
        end
        if not bag then
            B:Stop(L["BANK_BAGS_FULL"])
            return true
        end
        job.move = { src = src, n = n, bag = bag, slot = slot }
    else
        -- Soulbound stacks first (what's reserved is unbound), then the smallest; onto the fullest bank stack it fits (part
        -- of it if only part fits; bound onto bound only), else a free bank slot.
        local list = {}
        for _, s in ipairs(Utils.BagStacks(t.itemID)) do
            if not s.locked and Storable(s, t.itemID) then list[#list + 1] = s end
        end
        if #list == 0 then return false end
        table.sort(list, function(a, b)
            if (not a.bound) ~= (not b.bound) then return a.bound and true or false end
            return a.count < b.count
        end)
        local src = list[1]
        local n = math.min(src.count, t.amount)
        local max = Utils.MaxStack(t.itemID)
        local dst
        for _, s in ipairs(B:BankStacks(t.itemID)) do
            if not s.locked and (not s.bound) == (not src.bound) and s.count < max and (not dst or s.count > dst.count) then
                dst = s
            end
        end
        local bag, slot
        if dst then
            n = math.min(n, max - dst.count)
            bag, slot = dst.bag, dst.slot
        else
            bag, slot = FreeBankSlotFor(t.itemID)
        end
        if not bag then
            B:Stop(L["BANK_FULL"])
            return true
        end
        job.move = { src = src, n = n, bag = bag, slot = slot }
    end
    local m = job.move
    ClearCursor()
    if m.n < m.src.count then
        C_Container.SplitContainerItem(m.src.bag, m.src.slot, m.n)
    else
        C_Container.PickupContainerItem(m.src.bag, m.src.slot)
    end
    C_Container.PickupContainerItem(m.bag, m.slot)
    if CursorHasItem() then
        ClearCursor()
        Trace("%s %s x%d: bag %d slot %d -> bag %d slot %d didn't take", t.dir, t.name, m.n, m.src.bag, m.src.slot,
            m.bag, m.slot)
        B:Stop(string.format(L["BANK_MOVE_FAILED"], t.name))
        return true
    end
    Trace("%s %s x%d: bag %d slot %d (%d) -> bag %d slot %d", t.dir, t.name, m.n, m.src.bag, m.src.slot, m.src.count,
        m.bag, m.slot)
    t.amount, t.done = t.amount - m.n, t.done + m.n
    if t.dir == "pull" then
        B.pulled[t.itemID] = (B.pulled[t.itemID] or 0) + m.n
        local forOrders = math.min(m.n, t.orderLeft)
        t.orderLeft = t.orderLeft - forOrders
        local fromPick = m.n - forOrders
        local picks = B:Picks()
        if fromPick > 0 and picks[t.itemID] then
            picks[t.itemID] = picks[t.itemID] - fromPick
            if picks[t.itemID] <= 0 then picks[t.itemID] = nil end
        end
    end
    job.moves = job.moves + 1
    job.wait = { at = GetTime(), a = m.src, b = { bag = m.bag, slot = m.slot } }
    job.status = string.format(L[t.dir == "pull" and "BANK_PULLING" or "BANK_STORING"], t.name)
    Notify()
    return true
end

function B:Tick()
    local job = self.job
    if not job then return end
    if not self:IsOpen() then return self:Stop(L["BANK_CLOSED"]) end
    local w = job.wait
    if w then
        if SlotLocked(w.a.bag, w.a.slot) or SlotLocked(w.b.bag, w.b.slot) or CursorHasItem() then
            if GetTime() - w.at < MOVE_WAIT then return end
            Trace("move still locked after %d s", MOVE_WAIT)
            return self:Stop(L["BANK_MOVE_STUCK"])
        end
        job.wait = nil
    end
    if job.moves >= MOVE_MAX then return self:Stop(L["BANK_TOO_MANY"]) end
    for _, t in ipairs(job.tasks) do
        if t.amount > 0 and not t.finished then
            if MoveOne(job, t) then return end
            t.finished = true
        end
    end
    Finish(job)
end

local function Start(kind, tasks)
    if B.job or #tasks == 0 or not B:IsOpen() then return false end
    B.job = { kind = kind, tasks = tasks, moves = 0, startedAt = GetTime() }
    B.lastResult = nil
    CF.db.bankTrace = {}
    local parts = {}
    for _, t in ipairs(tasks) do parts[#parts + 1] = string.format("%s x%d", t.name, t.amount) end
    Trace("%s: %s; free bag slots %d", kind, table.concat(parts, ", "), Utils.FreeBagSlots())
    ticker = C_Timer.NewTicker(TICK, function() B:Tick() end)
    Notify()
    return true
end

-- Take items out of the bank: `entries` from PullList (all of them, or one).
function B:StartPull(entries)
    local tasks = {}
    for _, e in ipairs(entries or self:PullList()) do
        tasks[#tasks + 1] = { dir = "pull", itemID = e.itemID, name = e.name, amount = e.amount,
                              orderLeft = e.forOrders or 0, done = 0 }
    end
    return Start("pull", tasks)
end

-- Put items away: `entries` from StoreRows / PutAwayList (one item), or everything on the PutAwayList.
function B:StartPutAway(entries)
    local tasks = {}
    for _, e in ipairs(entries or self:PutAwayList()) do
        if e.amount > 0 then
            tasks[#tasks + 1] = { dir = "store", itemID = e.itemID, name = e.name, amount = e.amount, done = 0 }
        end
    end
    return Start("store", tasks)
end

---------------------------------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------------------------------
function B:OnInitialize()
    CF.db.pulls = CF.db.pulls or {}
    CF.db.bankTrace = CF.db.bankTrace or {}
    CF.Inventory:OnBank(function(open)
        if open then
            B.pulled = {}
            B.lastResult = nil
        elseif B.job then
            B:Stop(L["BANK_CLOSED"])
        end
        Notify()
    end)
    CF.Inventory:OnChange(Notify)
    CF.Orders:OnChange(Notify)
    CF:AddCommand("banklog", function()
        local t = CF.db.bankTrace or {}
        if #t == 0 then
            CF:Print(L["LOG_EMPTY"])
            return
        end
        CF:Print(L["LOG_HEADER"], #t)
        for i = math.max(1, #t - 59), #t do print(t[i]) end
    end)
end
