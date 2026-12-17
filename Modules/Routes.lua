local ADDON_NAME, CF = ...

-- v0.11.0 routing rules (user idea 2026-12-05, built 2026-12-17; decisions: item + category rules, an item rule beats
-- its category; items without a rule are routed by saved recipes (exactly one character uses the item as a reagent),
-- several candidates → you pick, saved as an item rule; mailbox only; preview, then Send all).
-- Per realm: CF.db.routes[realm] = { items = { [itemID] = name or KEEP }, cats = { [categoryKey] = name or KEEP } }
-- Preview, per mailbox item: your own Keep in stock amount stays back, then other characters' open orders (oldest
-- first), then the rule / recipe target gets the rest. Send all sends recipient by recipient (one send job each,
-- mailbox only) and stops when a job is stopped.
local R = CF:RegisterModule("Routes")
local Utils = CF.Utils
local L = CF.L

R.KEEP = "_KEEP"     -- "keep here": never routed
R.off = {}           -- [line key] = true: unticked in the preview (this mailbox visit)
R.queue = nil        -- Send all in progress: { list = { { to, wanted } }, i, sent = { names } }
R.listeners = {}

function R:OnChange(fn) table.insert(self.listeners, fn) end
local function Notify()
    for _, fn in ipairs(R.listeners) do pcall(fn) end
end

local function Realm() return CF.realm or Utils.Realm() end

function R:Rules()
    local realm = Realm()
    local r = CF.db.routes[realm] or {}
    r.items, r.cats = r.items or {}, r.cats or {}
    CF.db.routes[realm] = r
    return r
end

function R:SetItem(itemID, name)
    self:Rules().items[itemID] = name
    Notify()
end

function R:SetCat(key, name)
    self:Rules().cats[key] = name
    Notify()
end

function R:RemoveItem(itemID)
    self:Rules().items[itemID] = nil
    Notify()
end

function R:RemoveCat(key)
    self:Rules().cats[key] = nil
    Notify()
end

-- Rule target for an item: name (or KEEP), "item" / "cat"; nil if no rule.
function R:Target(itemID, category)
    local rules = self:Rules()
    if rules.items[itemID] then return rules.items[itemID], "item" end
    if category and rules.cats[category] then return rules.cats[category], "cat" end
end

local function Line(g, n, to, why)
    return { key = g.itemID .. ":" .. why .. ":" .. tostring(to), itemID = g.itemID, name = g.name, icon = g.icon,
             quality = g.quality, link = g.link, category = g.category, n = n, to = to, why = why }
end

-- Lines that can go out: a target that isn't you or "keep here".
local SENDABLE = { order = true, item = true, cat = true, recipes = true }

-- The preview at an open mailbox (empty elsewhere): { line, ... }, sendable lines first, else inbox order; line = { key, itemID, name, icon,
-- quality, n, to, why = keep / order / item / cat / recipes / choose / keeprule / none, candidates, send, on }.
function R:Preview()
    if not (CF.Inbox.isOpen and CF.me) then return {} end
    local lines = {}
    for _, g in ipairs(CF.Inbox.groups) do
        local avail = g.count or 0
        -- your own minimum stock stays here
        local rule = CF.Stock:Rules(CF.me)[g.itemID]
        if rule and avail > 0 then
            local elsewhere = math.max(0, CF.Stock:Have(CF.me, g.itemID) - avail)
            local keep = math.min(avail, math.max(0, rule.qty - elsewhere))
            if keep > 0 then
                lines[#lines + 1] = Line(g, keep, CF.me, "keep")
                avail = avail - keep
            end
        end
        -- other characters' open orders, oldest first
        for _, o in ipairs(CF.Orders:Open()) do
            if avail <= 0 then break end
            if o.itemID == g.itemID and not Utils.SameName(o.requester, CF.me) then
                local n = math.min(CF.Orders:Remaining(o), avail)
                if n > 0 then
                    lines[#lines + 1] = Line(g, n, o.requester, "order")
                    avail = avail - n
                end
            end
        end
        if avail > 0 then
            local to, why = self:Target(g.itemID, g.category)
            if to == R.KEEP or (to and Utils.SameName(to, CF.me)) then
                lines[#lines + 1] = Line(g, avail, nil, "keeprule")
            elseif to then
                lines[#lines + 1] = Line(g, avail, to, why)
            else
                local users = CF.Crafts:Users(g.itemID)
                if #users == 1 then
                    lines[#lines + 1] = Line(g, avail, users[1], "recipes")
                elseif #users > 1 then
                    local l = Line(g, avail, nil, "choose")
                    l.candidates = users
                    lines[#lines + 1] = l
                else
                    lines[#lines + 1] = Line(g, avail, nil, "none")
                end
            end
        end
    end
    for i, l in ipairs(lines) do
        l.send = SENDABLE[l.why] or false
        l.on = l.send and not R.off[l.key]
        l.order = i
    end
    -- what Send all can send comes first (user, 2026-12-17: a full mailbox of "no rule" lines hid them), then the
    -- rest; inbox order within each part. Unticking doesn't move a line.
    table.sort(lines, function(a, b)
        if a.send ~= b.send then return a.send end
        return a.order < b.order
    end)
    return lines
end

-- { { to =, wanted = { [itemID] = units }, units = }, ... } by name, from the ticked lines.
function R:Batches(lines)
    local byTo, list = {}, {}
    for _, l in ipairs(lines or self:Preview()) do
        if l.on then
            local b = byTo[l.to]
            if not b then
                b = { to = l.to, wanted = {}, units = 0, items = 0 }
                byTo[l.to] = b
                list[#list + 1] = b
            end
            if not b.wanted[l.itemID] then b.items = b.items + 1 end
            b.wanted[l.itemID] = (b.wanted[l.itemID] or 0) + l.n
            b.units = b.units + l.n
        end
    end
    table.sort(list, function(a, b) return a.to < b.to end)
    return list
end

-- What Send all would do: recipients, units, mails, postage, and the first problem (bags, gold, ...).
function R:Summary(lines)
    local s = { recipients = 0, units = 0, mails = 0, postage = 0 }
    for _, b in ipairs(self:Batches(lines)) do
        local plan = CF.Dispatcher:Plan(b.to, b.wanted, { mailOnly = true })
        s.recipients = s.recipients + 1
        s.units = s.units + plan.units
        s.mails = s.mails + (plan.mails or 0)
        s.postage = s.postage + (plan.postage or 0)
        if plan.problem and not s.problem and not CF.Dispatcher.job then s.problem = plan.problem end
    end
    if s.postage > (GetMoney() or 0) and not s.problem then
        s.problem = string.format(L["ERR_GOLD"], Utils.Money(s.postage))
    end
    return s
end

function R:Toggle(key, on)
    R.off[key] = not on or nil
    Notify()
end

---------------------------------------------------------------------------------------------------
-- Send all
---------------------------------------------------------------------------------------------------
local function Next()
    local q = R.queue
    if not q then return end
    q.i = q.i + 1
    local b = q.list[q.i]
    if not b then
        R.queue = nil
        CF:Print(L["ROUTE_DONE"], #q.sent, table.concat(q.sent, ", "))
        Notify()
        return
    end
    local plan = CF.Dispatcher:Plan(b.to, b.wanted, { mailOnly = true })
    if plan.problem == L["ERR_NOTHING"] then return Next() end -- already gone (taken by hand?)
    if plan.problem or not CF.Dispatcher:Start(plan) then
        R.queue = nil
        CF:Print(L["ROUTE_STOPPED"], b.to, plan.problem or "?")
        Notify()
        return
    end
    q.running = b.to
    Notify()
end

function R:SendAll()
    if self.queue or CF.Dispatcher.job or not CF.Inbox.isOpen then return false end
    local list = self:Batches()
    if #list == 0 then return false end
    self.queue = { list = list, i = 0, sent = {} }
    Next()
    return true
end

function R:Stop()
    if not self.queue then return end
    self.queue.stopping = true
    if CF.Dispatcher.job then CF.Dispatcher:Stop(L["STOP_USER"]) else self.queue = nil end
    Notify()
end

-- A send job ended: go on with the next recipient (a moment later: the inbox re-reads), or stop.
local function JobChanged()
    local q = R.queue
    if not q or not q.running or CF.Dispatcher.job then return end
    local who = q.running
    q.running = nil
    if CF.Dispatcher.lastOutcome ~= "done" or q.stopping then
        R.queue = nil
        CF:Print(L["ROUTE_HALTED"], #q.sent)
        Notify()
        return
    end
    q.sent[#q.sent + 1] = who
    C_Timer.After(0.6, Next)
end

function R:OnInitialize()
    CF.Dispatcher:OnChange(JobChanged)
    CF.Inbox:OnChange(Notify)
    CF.Inbox:OnClosed(function()
        R.off = {}
        if R.queue then R.queue = nil end
    end)
    CF.Orders:OnChange(Notify)
end
