local ADDON_NAME, CF = ...

-- The send engine: inbox → bags → attachments → SendMail, in rounds of up to 12 stacks per mail.
-- Forever: an addon may call SendMail from its own code, even from a timer [in-game 2026-12-05,
-- kb/api-migration.md#mail], so one Send click works through the whole order.
-- Take jobs (kind "take") run only the first phase: gold first, then the picked stacks into this character's bags.
local D = CF:RegisterModule("Dispatcher")
local Utils = CF.Utils
local L = CF.L

local TICK = 0.15          -- Blizzard's Open All waits 0.15 s between mail commands (OPEN_ALL_MAIL_MIN_DELAY)
local POSTAGE = 30         -- copper per attached stack (estimate; [in-game] 1 item = 30). Real price checked per mail
local TAKE_TIMEOUT = 8     -- seconds for a taken stack to show up in the bags
local TAKE_RETRIES = 2     -- fresh read + take again when nothing arrived
local SETTLE_MIN = 0.3     -- after a take, wait at least this long...
local SETTLE_MAX = 2.5     -- ...and at most this long for the inbox to catch up (see SettleTake)
local SEND_TIMEOUT = 20    -- seconds for MAIL_SEND_SUCCESS / MAIL_FAILED (no limit while Blizzard's popup is up)
local SUBJECT_MAX = 64     -- the subject box takes 64 letters
local TRACE_MAX = 200      -- lines kept for /courier log

D.job = nil
D.lastResult = nil
D.listeners = {}
D.sentListeners = {}   -- fn(recipient, { [itemID] = units }) after each mail that went out (standing orders)

function D:OnMailSent(fn)
    table.insert(self.sentListeners, fn)
end

local ticker, frame

local function MaxAttach() return Utils.Const(ATTACHMENTS_MAX_SEND, 12) end

-- Step-by-step record of the last send (/courier log), kept in the SavedVariables for bug reports.
local function Trace(fmt, ...)
    local job = D.job
    local ok, line = pcall(string.format, "%5.1f  " .. fmt, GetTime() - (job and job.startedAt or GetTime()), ...)
    local t = CF.db.lastTrace
    t[#t + 1] = ok and line or fmt
    while #t > TRACE_MAX do table.remove(t, 1) end
end

local function ItemName(id)
    local n = C_Item.GetItemNameByID(id)
    return type(n) == "string" and n or ("item " .. tostring(id))
end

local function Notify()
    for _, fn in ipairs(D.listeners) do
        local ok, err = pcall(fn)
        if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
    end
end

function D:OnChange(fn)
    table.insert(self.listeners, fn)
end

local function AttachedCount()
    local n = 0
    for i = 1, MaxAttach() do
        if HasSendMailItem(i) then n = n + 1 end
    end
    return n
end

local function FreeAttachSlot()
    for i = 1, MaxAttach() do
        if not HasSendMailItem(i) then return i end
    end
    return nil
end

local function BySoonest(a, b)
    if a.days ~= b.days then return a.days < b.days end
    return a.count > b.count
end

local DP_LIMIT = 400000 -- stacks × sums; above that, soonest-first (still right, maybe more left over)

-- The stacks (from `stacks`, sorted soonest first) that reach `need` with the least left over, then the fewest
-- stacks, then the soonest expiry. 0/1 knapsack over unit counts. Returns list, total.
local function BestCombination(stacks, need)
    if need <= 0 then return {}, 0 end
    local total, maxCount = 0, 0
    for _, e in ipairs(stacks) do
        total = total + e.count
        if e.count > maxCount then maxCount = e.count end
    end
    if total <= need then
        local all = {}
        for i, e in ipairs(stacks) do all[i] = e end
        return all, total
    end
    -- Some answer leaves less than one stack over (add soonest-first until enough), so sums past this can't win.
    local cap = need + maxCount - 1
    if #stacks * cap > DP_LIMIT then
        local list, sum = {}, 0
        for _, e in ipairs(stacks) do
            if sum >= need then break end
            list[#list + 1], sum = e, sum + e.count
        end
        return list, sum
    end
    local best = { [0] = { n = 0, d = 0 } } -- per reachable sum: stacks used, days total, last stack, rest
    for i, e in ipairs(stacks) do
        local c = e.count
        for s = cap, c, -1 do
            local b = best[s - c]
            if b then
                local n, d, cur = b.n + 1, b.d + e.days, best[s]
                if not cur or n < cur.n or (n == cur.n and d < cur.d) then
                    best[s] = { n = n, d = d, i = i, prev = b }
                end
            end
        end
    end
    for s = need, cap do
        if best[s] then
            local list, node = {}, best[s]
            while node and node.i do
                list[#list + 1] = stacks[node.i]
                node = node.prev
            end
            table.sort(list, BySoonest)
            return list, s
        end
    end
    return {}, 0
end

-- Which mail stacks to take for `need` units of one item (in the order to take them, soonest expiry first):
-- 1. stacks in mail expiring soon (CF.Inbox:IsUrgent) first: they'd be lost otherwise;
-- 2. for the rest, the combination of the other stacks that hits the amount most exactly (BestCombination).
-- The leftover of an overshoot is split off at attach time and stays in the bags.
function D.PickStacks(entries, need)
    local urgent, rest, urgentTotal = {}, {}, 0
    for _, e in ipairs(entries) do
        if CF.Inbox:IsUrgent(e.days) then
            urgent[#urgent + 1] = e
            urgentTotal = urgentTotal + e.count
        else
            rest[#rest + 1] = e
        end
    end
    table.sort(urgent, BySoonest)
    table.sort(rest, BySoonest)
    if urgentTotal >= need then return BestCombination(urgent, need) end
    local list, sum = BestCombination(rest, need - urgentTotal)
    for _, e in ipairs(urgent) do list[#list + 1] = e end
    table.sort(list, BySoonest)
    return list, sum + urgentTotal
end

-- "Silk Cloth ×40, Tin Ore ×20" for the given { [itemID] = units }, names from the job or the inbox.
local function ItemList(units, names)
    local ids = {}
    for id, n in pairs(units) do
        if n > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids, function(a, b) return (names[a] or "") < (names[b] or "") end)
    local parts = {}
    for _, id in ipairs(ids) do
        parts[#parts + 1] = string.format("%s ×%d", names[id] or ("item " .. id), units[id])
    end
    return table.concat(parts, ", ")
end

---------------------------------------------------------------------------------------------------
-- Plan: what sending `wanted` ({ [itemID] = units }) to `recipient` takes. Changes nothing.
---------------------------------------------------------------------------------------------------
function D:Plan(recipient, wanted)
    local plan = {
        recipient = strtrim(recipient or ""), items = {}, count = 0, units = 0,
        stacks = 0, attach = 0, leftovers = 0, leftoverUnits = 0, picks = {},
    }
    for itemID, qty in pairs(wanted or {}) do
        local g = CF.Inbox.byID[itemID]
        if g and qty and qty > 0 then
            qty = math.min(qty, g.count)
            local list, sum = D.PickStacks(g.entries, qty)
            plan.picks[itemID] = list
            plan.items[itemID] = qty
            plan.count = plan.count + 1
            plan.units = plan.units + qty
            plan.stacks = plan.stacks + #list
            plan.attach = plan.attach + math.ceil(qty / Utils.MaxStack(itemID))
            if sum > qty then
                plan.leftovers = plan.leftovers + 1
                plan.leftoverUnits = plan.leftoverUnits + (sum - qty)
            end
        end
    end
    plan.mails = math.ceil(plan.attach / MaxAttach())
    plan.postage = plan.attach * POSTAGE
    plan.free = Utils.FreeBagSlots()
    plan.money = GetMoney() or 0
    -- One stack is taken at a time and mailed on, so one free slot is enough; the rest of a stack we only
    -- send part of stays in the bags and keeps its slot.
    plan.needSlots = plan.leftovers + 1

    if self.job then
        plan.problem = L["ERR_BUSY"]
    elseif plan.count == 0 then
        plan.problem = L["ERR_NOTHING"]
    elseif plan.recipient == "" then
        plan.problem = L["ERR_NO_RECIPIENT"]
    elseif Utils.SameName(plan.recipient, CF.me) then
        plan.problem = L["ERR_SELF"]
    elseif AttachedCount() > 0 then
        plan.problem = L["ERR_ATTACHED"]
    elseif plan.free < plan.needSlots then
        plan.problem = string.format(L["ERR_BAGS"], plan.needSlots, plan.free)
    elseif plan.money < plan.postage then
        plan.problem = string.format(L["ERR_GOLD"], Utils.Money(plan.postage))
    end
    return plan
end

---------------------------------------------------------------------------------------------------
-- Take plan: what taking `wanted` ({ [itemID] = units }) and, with `withGold`, the mail gold into this
-- character's bags takes. A mail stack can't be split (TakeInboxItem takes the whole attachment), so PickStacks'
-- closest combination may bring a few more than asked (`extra`). Bag space is only estimated: taken items may
-- top up stacks already in the bags, and profession bags hold their own kind. Taking stops when the bags are full.
---------------------------------------------------------------------------------------------------
function D:PlanTake(wanted, withGold)
    local plan = { kind = "take", items = {}, count = 0, units = 0, gets = 0, stacks = 0, slots = 0, picks = {} }
    for itemID, qty in pairs(wanted or {}) do
        local g = CF.Inbox.byID[itemID]
        if g and qty and qty > 0 then
            qty = math.min(qty, g.count)
            local list, sum = D.PickStacks(g.entries, qty)
            plan.picks[itemID] = list
            plan.items[itemID] = qty
            plan.count = plan.count + 1
            plan.units = plan.units + qty
            plan.gets = plan.gets + sum
            plan.stacks = plan.stacks + #list
            plan.slots = plan.slots + math.min(#list, math.ceil(sum / Utils.MaxStack(itemID)))
        end
    end
    plan.extra = plan.gets - plan.units
    plan.gold = withGold and (CF.Inbox.money or 0) or 0
    plan.goldMails = withGold and (CF.Inbox.moneyMails or 0) or 0
    plan.free = Utils.FreeBagSlots()
    plan.bagsWarn = plan.count > 0 and plan.free < plan.slots
    if self.job then
        plan.problem = L["ERR_BUSY"]
    elseif plan.count == 0 and plan.gold == 0 then
        plan.problem = L["ERR_NOTHING_TAKE"]
    end
    return plan
end

---------------------------------------------------------------------------------------------------
-- Job
---------------------------------------------------------------------------------------------------
local function NewJob(plan, kind)
    local job = {
        kind = kind,
        recipient = plan.recipient,
        order = {}, names = {},
        need = {},       -- [itemID] = units still to take from the mailbox
        owed = {},       -- [itemID] = units in the bags still to attach
        mail = {},       -- [itemID] = units attached to the mail being packed
        sent = {},       -- [itemID] = units mailed
        leftover = {},   -- [itemID] = units that stay in the bags (rest of a stack; take: more than asked)
        got = {},        -- [itemID] = units that arrived in the bags
        gold = 0,        -- copper taken from mail (take jobs)
        mailsSent = 0, postagePaid = 0, attachWaits = 0,
        phase = "take",
    }
    for id, qty in pairs(plan.items) do
        job.order[#job.order + 1] = id
        job.names[id] = CF.Inbox.byID[id].name
        job.need[id], job.owed[id] = qty, 0
    end
    table.sort(job.order, function(a, b) return job.names[a] < job.names[b] end)
    job.startedAt = GetTime()
    job.retries = 0
    D.job = job
    D.lastResult = nil
    CF.db.lastTrace = {}
    return job
end

function D:Start(plan)
    if not plan or plan.problem or self.job or plan.kind == "take" then return false end
    local job = NewJob(plan, "send")
    Trace("start: %s to %s; free slots %d, money %d", ItemList(plan.items, job.names), job.recipient,
        Utils.FreeBagSlots(), GetMoney() or 0)

    -- Attachments go on Blizzard's Send Mail page (shown, so you can watch the mail fill up).
    if SendMailFrame and not SendMailFrame:IsShown() and MailFrameTab2 then MailFrameTab2:Click() end

    ticker = C_Timer.NewTicker(TICK, function() D:Tick() end)
    Notify()
    return true
end

-- Take: gold first (it needs no bag space), then the stacks, into this character's bags. Nothing is mailed.
function D:StartTake(plan)
    if not plan or plan.problem or self.job or plan.kind ~= "take" then return false end
    local job = NewJob(plan, "take")
    job.goldLeft = plan.gold > 0
    Trace("start take: %s%s; free slots %d", ItemList(plan.items, job.names),
        job.goldLeft and string.format(" + gold %d in %d mails", plan.gold, plan.goldMails) or "",
        Utils.FreeBagSlots())
    ticker = C_Timer.NewTicker(TICK, function() D:Tick() end)
    Notify()
    return true
end

-- "Silk Cloth ×44, 12g 30s" for a take job.
local function Taken(job)
    local text = ItemList(job.got, job.names)
    if job.gold > 0 then
        text = (text ~= "" and (text .. ", ") or "") .. Utils.Money(job.gold)
    end
    return text ~= "" and text or L["NOTHING"]
end

local function EndJob(text)
    Trace("end: %s", text)
    if ticker then ticker:Cancel() end
    ticker = nil
    D.job = nil
    D.lastResult = text
    CF:Print(text)
    Notify()
end

function D:Stop(reason)
    local job = self.job
    if not job then return end
    if job.kind == "take" then
        return EndJob(string.format(L["TAKE_STOPPED"], (tostring(reason):gsub("%.$", "")), Taken(job)))
    end
    ClearCursor()
    -- Take the items off the unsent mail again (they go back to unlocked in the bags)
    if MailFrame and MailFrame:IsShown() then
        for i = 1, MaxAttach() do
            if HasSendMailItem(i) then ClickSendMailItemButton(i, true) end
        end
    end
    EndJob(string.format(L["JOB_STOPPED"], reason, job.mailsSent))
end

function D:Finish()
    local job = self.job
    if job.kind == "take" then
        local text = string.format(L["TAKE_DONE"], Taken(job))
        if next(job.leftover) then
            text = text .. " " .. string.format(L["TAKE_EXTRA"], ItemList(job.leftover, job.names))
        end
        return EndJob(text)
    end
    local text = string.format(L["JOB_DONE"], job.mailsSent, job.recipient, ItemList(job.sent, job.names),
        Utils.Money(job.postagePaid))
    if next(job.leftover) then
        text = text .. " " .. string.format(L["LEFTOVER"], ItemList(job.leftover, job.names))
    end
    if InboxFrame and not InboxFrame:IsShown() and MailFrameTab1 and MailFrame and MailFrame:IsShown() then
        MailFrameTab1:Click()
    end
    EndJob(text)
end

-- Units waiting in the bags, counted as stacks (how many attachment slots they'll need at least).
local function CarryStacks(job)
    local n = 0
    for _, id in ipairs(job.order) do
        if job.owed[id] > 0 then n = n + math.ceil(job.owed[id] / Utils.MaxStack(id)) end
    end
    return n
end

-- Start taking the next stack. true = took one (now waiting) or stopped; false = nothing more to take this round.
function D:TakeNext()
    local job = self.job
    local take = job.kind == "take"
    local carry = take and 0 or (CarryStacks(job) + AttachedCount()) -- take jobs don't stop at one mail's worth
    if carry >= MaxAttach() then return false end
    local id
    for _, i in ipairs(job.order) do
        if job.need[i] > 0 then id = i; break end
    end
    if not id then return false end
    if take then
        -- Like Blizzard's Open All: stop when there's no free slot (here: none this item fits in).
        if Utils.RoomFor(id) < 1 then
            self:Stop(L["STOP_BAGS_FULL"])
            return true
        end
    elseif Utils.FreeBagSlots() < 1 then
        if carry > 0 then return false end -- mail what we have; that frees the slots
        self:Stop(L["STOP_BAGS_FULL"])
        return true
    end
    -- Re-picked from the fresh inbox every time: the remaining picks of an exact combination stay exact.
    local e = D.PickStacks(CF.Inbox:FreshEntries(id), job.need[id])[1]
    if not e then
        self:Stop(string.format(L["STOP_NOT_FOUND"], job.names[id]))
        return true
    end
    local _, _, _, _, _, _, _, itemCount = GetInboxHeaderInfo(e.mail)
    local shown = GetInboxNumItems() or 0
    job.wait = {
        kind = "take", itemID = id, count = e.count, mail = e.mail, att = e.att, at = GetTime(),
        before = Utils.BagMap(), shown = shown, lastInMail = (itemCount or 0) <= 1, sawUpdate = false,
    }
    job.status = string.format(L["JOB_TAKING"], job.names[id])
    job.lastError = nil
    Trace("take %s x%d: mail %d/%d slot %d%s", job.names[id], e.count, e.mail, shown, e.att,
        job.wait.lastInMail and " (empties the mail)" or "")
    TakeInboxItem(e.mail, e.att)
    Notify()
    return true
end

-- Take the gold of the first mail that has some. true = took (now waiting); false = no gold left.
function D:TakeMoneyNext()
    local job = self.job
    local i = CF.Inbox:FirstMoneyMail()
    if not i then
        job.goldLeft = false
        return false
    end
    local _, _, _, _, gold, _, _, itemCount = GetInboxHeaderInfo(i)
    local shown = GetInboxNumItems() or 0
    job.wait = {
        kind = "money", mail = i, money = gold, at = GetTime(), before = GetMoney() or 0,
        shown = shown, lastInMail = (itemCount or 0) == 0, sawUpdate = false,
    }
    job.status = L["JOB_TAKING_GOLD"]
    job.lastError = nil
    Trace("take gold %d: mail %d/%d%s", gold or 0, i, shown, job.wait.lastInMail and " (empties the mail)" or "")
    TakeInboxMoney(i)
    Notify()
    return true
end

local function Credit(job, id, n)
    job.got[id] = (job.got[id] or 0) + n
    local use = math.min(n, job.need[id])
    job.need[id] = job.need[id] - use
    job.owed[id] = job.owed[id] + use
    if n > use then job.leftover[id] = (job.leftover[id] or 0) + (n - use) end
end

-- After a take: wait until the inbox has caught up, then credit what actually arrived.
-- Forever: the stack lands in the bags before the inbox data drops it, and an emptied mail is deleted a moment
-- later, renumbering every mail after it. Reading the inbox too early aims the next take at a stack that is
-- already gone (nothing arrives) or at the wrong mail [in-game 2026-12-05: v0.2.0 stopped mid-send].
-- Blizzard's Open All restarts from mail 1 when the mail count changes for the same reason.
-- true = settled, go on; false = still waiting (or the job stopped).
function D:SettleTake(w)
    local job = self.job
    local elapsed = GetTime() - w.at
    if C_Mail.IsCommandPending() or elapsed < SETTLE_MIN then return false end
    local settled = w.sawUpdate
    if settled and w.lastInMail then settled = (GetInboxNumItems() or 0) < w.shown end
    if not settled and elapsed < SETTLE_MAX then return false end

    if w.kind == "money" then
        local gained = (GetMoney() or 0) - w.before
        if gained <= 0 then
            if elapsed < TAKE_TIMEOUT then return false end
            job.retries = job.retries + 1
            Trace("no gold arrived after %.1f s (inbox updated: %s), try %d", elapsed, tostring(w.sawUpdate),
                job.retries)
            if job.retries > TAKE_RETRIES then
                self:Stop(L["STOP_GOLD_TIMEOUT"])
                return false
            end
            job.wait = nil
            return true
        end
        job.gold = job.gold + gained
        Trace("gold +%d after %.1f s (inbox caught up: %s)", gained, elapsed, tostring(settled))
        job.retries = 0
        job.wait = nil
        return true
    end

    local got, wrong = 0, {}
    for itemID, n in pairs(Utils.BagMap()) do
        local d = n - (w.before[itemID] or 0)
        if d > 0 then
            if job.need[itemID] then
                Credit(job, itemID, d)
                got = got + d
            else
                wrong[#wrong + 1] = string.format("%s ×%d", ItemName(itemID), d)
            end
        end
    end
    if #wrong > 0 then
        self:Stop(string.format(L["STOP_WRONG_ITEM"], table.concat(wrong, ", ")))
        return false
    end
    if got == 0 then
        if elapsed < TAKE_TIMEOUT then return false end
        job.retries = job.retries + 1
        Trace("nothing arrived after %.1f s (inbox updated: %s), try %d", elapsed, tostring(w.sawUpdate), job.retries)
        if job.retries > TAKE_RETRIES then
            local name = GetInboxItem(w.mail, w.att)
            self:Stop(string.format(L["STOP_TAKE_TIMEOUT"], job.names[w.itemID], w.mail, w.att,
                type(name) == "string" and name or L["NOTHING"]))
            return false
        end
        job.wait = nil
        return true -- read the inbox again and take again
    end
    Trace("arrived +%d after %.1f s (inbox caught up: %s)", got, elapsed, tostring(settled))
    job.retries = 0
    job.wait = nil
    return true
end

-- Attach one stack. true = attached one (or waiting for a locked stack, or stopped); false = this mail is packed.
function D:AttachNext()
    local job = self.job
    local slot = FreeAttachSlot()
    if not slot then return false end
    for _, id in ipairs(job.order) do
        local owed = job.owed[id]
        if owed > 0 then
            -- Whole stacks first (largest that fits), else split the smallest bigger stack.
            -- Attached stacks stay in the bags, locked, until the mail goes: skip locked ones.
            local whole, split
            for _, s in ipairs(Utils.BagStacks(id)) do
                if not s.locked then
                    if s.count <= owed then
                        if not whole or s.count > whole.count then whole = s end
                    elseif not split or s.count < split.count then
                        split = s
                    end
                end
            end
            local s, amount = whole, whole and whole.count
            if not s and split then s, amount = split, owed end
            if not s then
                job.attachWaits = job.attachWaits + 1 -- a stack still settling into the bags
                if job.attachWaits > 40 then self:Stop(string.format(L["STOP_ATTACH"], job.names[id])) end
                return true
            end
            job.attachWaits = 0
            ClearCursor()
            if amount < s.count then
                C_Container.SplitContainerItem(s.bag, s.slot, amount)
            else
                C_Container.PickupContainerItem(s.bag, s.slot)
            end
            ClickSendMailItemButton(slot)
            if CursorHasItem() then
                ClearCursor()
                self:Stop(string.format(L["STOP_ATTACH"], job.names[id]))
                return true
            end
            job.owed[id] = owed - amount
            job.mail[id] = (job.mail[id] or 0) + amount
            Trace("attach %s x%d (bag %d slot %d%s) to slot %d", job.names[id], amount, s.bag, s.slot,
                amount < s.count and ", split" or "", slot)
            job.status = string.format(L["JOB_ATTACHING"], job.mailsSent + 1)
            Notify()
            return true
        end
    end
    return false
end

function D:SendCurrent()
    local job = self.job
    if not next(job.mail) then
        for _, id in ipairs(job.order) do
            if job.need[id] > 0 or job.owed[id] > 0 then
                return self:Stop(string.format(L["STOP_ATTACH"], job.names[id]))
            end
        end
        return self:Finish()
    end
    local price = GetSendMailPrice() or 0
    if price > (GetMoney() or 0) then
        return self:Stop(string.format(L["STOP_GOLD"], Utils.Money(price)))
    end
    local subject = "Courier: " .. ItemList(job.mail, job.names)
    if #subject > SUBJECT_MAX then subject = subject:sub(1, SUBJECT_MAX - 3) .. "..." end
    job.wait = { kind = "send", at = GetTime(), price = price }
    job.status = string.format(L["JOB_SENDING"], job.mailsSent + 1, job.recipient)
    job.lastError = nil
    Trace("send mail %d: %s, postage %d", job.mailsSent + 1, ItemList(job.mail, job.names), price)
    Notify()
    SendMail(job.recipient, subject, "")
end

function D:Tick()
    local job = self.job
    if not job then return end
    local w = job.wait
    if w then
        if w.kind == "send" then
            if not w.confirm and GetTime() - w.at > SEND_TIMEOUT then self:Stop(L["STOP_SEND_TIMEOUT"]) end
            return -- MAIL_SEND_SUCCESS / MAIL_FAILED continue
        end
        if not self:SettleTake(w) then return end
    end
    if C_Mail.IsCommandPending() then return end

    if job.kind == "take" then
        if job.goldLeft and self:TakeMoneyNext() then return end
        if self:TakeNext() then return end
        if self.job then self:Finish() end
        return
    end
    if job.phase == "take" then
        if self:TakeNext() then return end
        job.phase = "attach"
    end
    if not self.job then return end
    if job.phase == "attach" then
        if self:AttachNext() then return end
        job.phase = "send"
    end
    if not self.job then return end
    if job.phase == "send" and not job.wait then
        self:SendCurrent()
    end
end

local function OnEvent(_, event, ...)
    local job = D.job
    if not job then return end
    local w = job.wait
    if event == "MAIL_SEND_SUCCESS" then
        if not (w and w.kind == "send") then return end
        job.wait = nil
        job.mailsSent = job.mailsSent + 1
        job.postagePaid = job.postagePaid + (w.price or 0)
        local sentNow = {}
        for id, n in pairs(job.mail) do
            job.sent[id] = (job.sent[id] or 0) + n
            sentNow[id] = n
        end
        job.mail = {}
        for _, fn in ipairs(D.sentListeners) do
            local ok, err = pcall(fn, job.recipient, sentNow)
            if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
        end
        job.phase = "take"
        Trace("MAIL_SEND_SUCCESS (mail %d)", job.mailsSent)
        CF.Roster:Remember(job.recipient)
        CF.Roster:SetLastRecipient(job.recipient)
        Notify()
    elseif event == "MAIL_INBOX_UPDATE" then
        if w and (w.kind == "take" or w.kind == "money") and not w.sawUpdate then
            w.sawUpdate = true
            Trace("MAIL_INBOX_UPDATE (%d mails)", GetInboxNumItems() or 0)
        end
    elseif event == "MAIL_FAILED" then
        Trace("MAIL_FAILED %s (%s)", tostring((...)), tostring(job.lastError))
        local why = job.lastError and (": " .. job.lastError) or ""
        if w and w.kind == "send" then
            D:Stop(string.format(L["STOP_SEND_FAILED"], why))
        elseif w and w.kind == "take" then
            D:Stop(string.format(L["STOP_TAKE_FAILED"], job.names[w.itemID], why))
        elseif w and w.kind == "money" then
            D:Stop(string.format(L["STOP_GOLD_FAILED"], why))
        end
    elseif event == "UI_ERROR_MESSAGE" then
        local _, message = ...
        if type(message) == "string" then
            job.lastError = message
            Trace("game error: %s", message)
        end
    elseif event == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then
        if w and w.kind == "send" then
            w.confirm = true
            job.status = string.format(L["JOB_CONFIRM"], job.mailsSent + 1)
            Notify()
        end
    elseif event == "MAIL_CLOSED" then
        D:Stop(L["STOP_CLOSED"])
    end
end

function D:OnEnable()
    frame = frame or CreateFrame("Frame", "CF_DispatcherFrame")
    frame:RegisterEvent("MAIL_SEND_SUCCESS")
    frame:RegisterEvent("MAIL_FAILED")
    frame:RegisterEvent("MAIL_CLOSED")
    frame:RegisterEvent("MAIL_INBOX_UPDATE")
    frame:RegisterEvent("UI_ERROR_MESSAGE")
    pcall(frame.RegisterEvent, frame, "SECURE_TRANSFER_CONFIRM_SEND_MAIL")
    frame:SetScript("OnEvent", OnEvent)
end

function D:OnInitialize()
    CF.Inbox:OnClosed(function()
        if D.job then D:Stop(L["STOP_CLOSED"]) end
    end)
    CF:AddCommand("log", function()
        local t = CF.db.lastTrace or {}
        if #t == 0 then
            CF:Print(L["LOG_EMPTY"])
            return
        end
        CF:Print(L["LOG_HEADER"], #t)
        for i = math.max(1, #t - 59), #t do print(t[i]) end
    end)
end
