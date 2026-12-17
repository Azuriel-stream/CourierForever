local ADDON_NAME, CF = ...

-- The send engine: inbox → bags → (merge) → attachments → SendMail, in rounds of up to 12 stacks per mail.
-- Each round first decides the mail's contents in whole stacks (PlanRound): an item goes in whole if its stacks fit,
-- else only full stacks go and the rest (with its one partial stack) waits for the next mail. So every item ends up
-- with at most one partial stack in all mails together: postage = the plan's estimate, every mail but the last full
-- [user, 2026-12-17: a two-mail send attached 3 of 4 feathers, a 6 of 67 meat... = 4 extra attachments].
-- Sources per item (v0.6.0, user rule): mail stacks expiring soon first, then what's already in the bags, then the
-- other mail. Before attaching, partial stacks of an item are merged (taken mail stacks only join a stack they fit
-- into whole [in-game: user], so 12/17/16/9 of a 20-stack item would cost 4 attachments instead of 3).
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
local SPLIT_WAIT = 3       -- seconds for a split-off stack to settle in its bag slot
local MERGE_WAIT = 3       -- seconds for a merge move to finish (both stacks unlocked) before giving up on the item
local MERGE_MAX = 60       -- merge moves per job at most (each one leaves one partial stack fewer)
local SENT_WAIT = 5        -- seconds for a sent mail's stacks to leave the bags after MAIL_SEND_SUCCESS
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
    if type(n) == "string" then return n end
    return CF.Inventory:ItemName(id)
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
-- opts.mailOnly: only mail attachments, never the bags (routing rules, v0.11.0).
---------------------------------------------------------------------------------------------------
function D:Plan(recipient, wanted, opts)
    local mailOnly = opts and opts.mailOnly
    local plan = {
        recipient = strtrim(recipient or ""), items = {}, count = 0, units = 0,
        stacks = 0, attach = 0, leftovers = 0, leftoverUnits = 0, picks = {},
        fromMail = {}, fromBags = {}, bagUnits = 0, bagSplits = 0,
    }
    for itemID, qty in pairs(wanted or {}) do
        local g = CF.Inbox.byID[itemID]
        local inMail = g and g.count or 0
        local inBags = mailOnly and 0 or CF.Inventory:Sendable(itemID)
        if qty and qty > 0 and inMail + inBags > 0 then
            qty = math.min(qty, inMail + inBags)
            -- Expiring mail first (it'd be lost), then the bags, then the other mail.
            local urgent = math.min(qty, g and g.urgent or 0)
            local fromBags = math.min(qty - urgent, inBags)
            local fromMail = qty - fromBags
            local list, sum = {}, 0
            if fromMail > 0 then list, sum = D.PickStacks(g.entries, fromMail) end
            plan.picks[itemID] = list
            plan.items[itemID] = qty
            plan.fromMail[itemID], plan.fromBags[itemID] = fromMail, fromBags
            plan.bagUnits = plan.bagUnits + fromBags
            if fromBags > 0 and fromBags < inBags then plan.bagSplits = plan.bagSplits + 1 end
            plan.count = plan.count + 1
            plan.units = plan.units + qty
            plan.stacks = plan.stacks + #list
            plan.attach = plan.attach + math.ceil(qty / Utils.MaxStack(itemID)) -- stacks are merged before attaching
            if sum > fromMail then
                plan.leftovers = plan.leftovers + 1
                plan.leftoverUnits = plan.leftoverUnits + (sum - fromMail)
            end
        end
    end
    plan.mails = math.ceil(plan.attach / MaxAttach())
    plan.postage = plan.attach * POSTAGE
    plan.free = Utils.FreeBagSlots()
    plan.money = GetMoney() or 0
    -- Taking needs a free slot; part of a stack is split off into a free slot of its own before it's attached
    -- (attaching a split off the cursor sends the whole stack [in-game 2026-12-08]), so a partial amount from the
    -- bags needs one too. Sending whole bag stacks needs none.
    plan.needSlots = (plan.stacks > 0 and (plan.leftovers + 1) or 0) + plan.bagSplits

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
    local plan = { kind = "take", items = {}, count = 0, units = 0, gets = 0, stacks = 0, slots = 0, picks = {},
                   fromMail = {} }
    for itemID, qty in pairs(wanted or {}) do
        local g = CF.Inbox.byID[itemID]
        if g and qty and qty > 0 then
            qty = math.min(qty, g.count) -- only what's in the mail: the rest is in the bags already
            local list, sum = D.PickStacks(g.entries, qty)
            plan.picks[itemID] = list
            plan.items[itemID] = qty
            plan.fromMail[itemID] = qty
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
        merges = 0, mergeSkip = {},  -- merge moves done; items whose merging gave up
        attached = {},   -- { bag, slot, id } of the stacks on the mail being packed (they leave the bags once sent)
        quota = nil,     -- [itemID] = units still to attach to the mail being packed (PlanRound); nil = not planned
        phase = "take",
    }
    for id, qty in pairs(plan.items) do
        job.order[#job.order + 1] = id
        job.names[id] = CF.Inventory:ItemName(id)
        -- From the mail: taken into the bags first. From the bags: owed (ready to attach) from the start.
        job.need[id] = plan.fromMail[id] or qty
        job.owed[id] = (plan.fromBags and plan.fromBags[id]) or 0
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
    job.splits = (plan.leftovers or 0) + (plan.bagSplits or 0) > 0 -- part of a stack will be split off
    Trace("start: %s to %s (%d from the bags); free slots %d, money %d", ItemList(plan.items, job.names),
        job.recipient, plan.bagUnits or 0, Utils.FreeBagSlots(), GetMoney() or 0)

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

local function EndJob(text, outcome)
    Trace("end: %s", text)
    D.lastOutcome = outcome or "done" -- "done" / "stopped" (the routing queue goes on only after "done")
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
    ClearCursor() -- a merge move may be on the cursor
    if job.kind == "take" then
        return EndJob(string.format(L["TAKE_STOPPED"], (tostring(reason):gsub("%.$", "")), Taken(job)), "stopped")
    end
    -- Take the items off the unsent mail again (they go back to unlocked in the bags)
    if MailFrame and MailFrame:IsShown() then
        for i = 1, MaxAttach() do
            if HasSendMailItem(i) then ClickSendMailItemButton(i, true) end
        end
    end
    EndJob(string.format(L["JOB_STOPPED"], reason, job.mailsSent), "stopped")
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

-- What the next mail carries, in whole stacks. Items in order: all of an item if its stacks fit in the slots left,
-- else as many FULL stacks as fit (no partial stack: the item's one partial goes in a later mail with its rest).
-- Every slot gets used, so every mail but the last is full and no item gets a second partial stack.
function D:PlanRound()
    local job = self.job
    local quota, left = {}, MaxAttach()
    for _, id in ipairs(job.order) do
        if left <= 0 then break end
        local units = job.need[id] + job.owed[id]
        if units > 0 then
            local max = Utils.MaxStack(id)
            local stacks = math.ceil(units / max)
            if stacks <= left then
                quota[id], left = units, left - stacks
            else
                quota[id], left = left * max, 0
            end
        end
    end
    job.quota = quota
    local parts = {}
    for _, id in ipairs(job.order) do
        if quota[id] then parts[#parts + 1] = string.format("%s x%d", job.names[id], quota[id]) end
    end
    if #parts > 0 then Trace("mail %d gets: %s", job.mailsSent + 1, table.concat(parts, ", ")) end
end

-- Something of this mail's quota is already in the bags (worth mailing if the bags run full).
local function HasCarry(job)
    for id, q in pairs(job.quota or {}) do
        if q > 0 and job.owed[id] > 0 then return true end
    end
    return false
end

-- Start taking the next stack. true = took one (now waiting) or stopped; false = nothing more to take this round.
function D:TakeNext()
    local job = self.job
    local take = job.kind == "take"
    local id
    for _, i in ipairs(job.order) do
        -- Send jobs take only what this mail's quota still lacks; take jobs take everything.
        if job.need[i] > 0 and (take or job.owed[i] < (job.quota[i] or 0)) then id = i; break end
    end
    if not id then return false end
    local carry = not take and HasCarry(job)
    if take then
        -- Like Blizzard's Open All: stop when there's no free slot (here: none this item fits in).
        if Utils.RoomFor(id) < 1 then
            self:Stop(L["STOP_BAGS_FULL"])
            return true
        end
    else
        -- When part of a stack will be split off (into a free slot), keep one slot free once something is waiting.
        local free = Utils.FreeBagSlots()
        if free < 1 or (job.splits and free < 2 and carry) then
            if carry then return false end -- mail what we have; that frees the slots
            self:Stop(L["STOP_BAGS_FULL"])
            return true
        end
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
        local now = Utils.BagMap()[w.itemID] or 0
        Trace("nothing arrived after %.1f s (inbox updated: %s; bags %d -> %d), try %d", elapsed, tostring(w.sawUpdate),
            w.before[w.itemID] or 0, now, job.retries)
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
-- Per item, the quota goes on as full stacks, then the rest as one stack of exactly that size.
-- Forever: a split stack on the cursor attaches the WHOLE stack it came from [in-game 2026-12-08: 1 of 7 asked,
-- 7 sent]. So a partial amount is split off into a free bag slot first; once it has settled there it's a whole
-- stack of the right size and is attached as one.
function D:AttachNext()
    local job = self.job
    local slot = FreeAttachSlot()
    if not slot then return false end
    local w = job.splitWait
    if w then
        local info = C_Container.GetContainerItemInfo(w.bag, w.slot)
        local ready = info and not info.isLocked and info.itemID == w.id and info.stackCount == w.count
        if not ready and GetTime() - w.at < SPLIT_WAIT then return true end
        job.splitWait = nil
        if not ready then
            Trace("split %s x%d didn't settle in bag %d slot %d", job.names[w.id], w.count, w.bag, w.slot)
            self:Stop(string.format(L["STOP_SPLIT"], job.names[w.id]))
            return true
        end
    end
    for _, id in ipairs(job.order) do
        local owed = job.owed[id]
        local q = math.min(job.quota[id] or 0, owed)
        if q > 0 then
            -- A stack of exactly the target size (a full stack, or the rest), else split it off the smallest bigger
            -- stack, else (merging gave up) the biggest smaller one. Attached stacks stay in the bags, locked, until
            -- the mail goes: skip locked ones, and wait for locked ones that aren't attached (still settling).
            local target = math.min(q, Utils.MaxStack(id))
            local exact, bigger, smaller, settling
            for _, s in ipairs(Utils.BagStacks(id)) do
                if s.locked then
                    local onMail = false
                    for _, a in ipairs(job.attached) do
                        if a.bag == s.bag and a.slot == s.slot then onMail = true end
                    end
                    if not onMail then settling = true end
                elseif not s.bound then
                    if s.count == target then
                        exact = exact or s
                    elseif s.count > target then
                        if not bigger or s.count < bigger.count then bigger = s end
                    elseif not smaller or s.count > smaller.count then
                        smaller = s
                    end
                end
            end
            local s, amount
            if exact or bigger then
                s, amount = exact or bigger, target
            elseif smaller and not settling then
                s, amount = smaller, smaller.count
            end
            if not s then
                job.attachWaits = job.attachWaits + 1 -- a stack still settling into the bags
                if job.attachWaits > 40 then self:Stop(string.format(L["STOP_ATTACH"], job.names[id])) end
                return true
            end
            job.attachWaits = 0
            ClearCursor()
            if amount < s.count then
                local bag, free = Utils.FreeSlotFor(id)
                if not bag then
                    if AttachedCount() > 0 then return false end -- send what's packed; that frees slots
                    self:Stop(string.format(L["STOP_SPLIT_ROOM"], job.names[id]))
                    return true
                end
                C_Container.SplitContainerItem(s.bag, s.slot, amount)
                C_Container.PickupContainerItem(bag, free)
                if CursorHasItem() then
                    ClearCursor()
                    self:Stop(string.format(L["STOP_SPLIT"], job.names[id]))
                    return true
                end
                job.splitWait = { id = id, bag = bag, slot = free, count = amount, at = GetTime() }
                job.status = string.format(L["JOB_SPLITTING"], job.names[id])
                Trace("split %s x%d off bag %d slot %d (%d) into bag %d slot %d", job.names[id], amount, s.bag, s.slot,
                    s.count, bag, free)
                Notify()
                return true
            end
            C_Container.PickupContainerItem(s.bag, s.slot)
            ClickSendMailItemButton(slot)
            if CursorHasItem() then
                ClearCursor()
                self:Stop(string.format(L["STOP_ATTACH"], job.names[id]))
                return true
            end
            job.owed[id] = owed - amount
            job.quota[id] = job.quota[id] - amount
            job.mail[id] = (job.mail[id] or 0) + amount
            job.attached[#job.attached + 1] = { bag = s.bag, slot = s.slot, id = id }
            Trace("attach %s x%d (bag %d slot %d) to slot %d", job.names[id], amount, s.bag, s.slot, slot)
            job.status = string.format(L["JOB_ATTACHING"], job.mailsSent + 1)
            Notify()
            return true
        end
    end
    return false
end

-- Merge partial stacks of the job's items: the smallest partial stack onto the fullest one, as much as fits
-- (split off if not all of it fits). One move per tick, then wait until both stacks are unlocked again.
-- Merging only saves attachments and bag slots: when a move doesn't work out, Courier stops merging that item
-- and carries on. true = merging (or waiting); false = nothing (more) to merge.
local function MergeCandidate(job, id)
    if job.mergeSkip[id] then return false end
    if job.kind == "take" then return (job.got[id] or 0) > 0 end
    return job.owed[id] > 0
end

local function SlotLocked(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    return info ~= nil and info.isLocked
end

function D:MergeNext()
    local job = self.job
    local w = job.mergeWait
    if w then
        if SlotLocked(w.from.bag, w.from.slot) or SlotLocked(w.to.bag, w.to.slot) then
            if GetTime() - w.at < MERGE_WAIT then return true end
            job.mergeSkip[w.id] = true
            Trace("merge %s: stacks still locked after %d s, merging stopped for it", job.names[w.id], MERGE_WAIT)
        end
        job.mergeWait = nil
    end
    if job.merges >= MERGE_MAX then return false end
    for _, id in ipairs(job.order) do
        if MergeCandidate(job, id) then
            local max = Utils.MaxStack(id)
            local partial = {}
            for _, st in ipairs(Utils.BagStacks(id)) do
                if not st.locked and not st.bound and st.count < max then partial[#partial + 1] = st end
            end
            if #partial >= 2 then
                table.sort(partial, function(a, b) return a.count < b.count end)
                local from, to = partial[1], partial[#partial]
                local amount = math.min(from.count, max - to.count)
                ClearCursor()
                if amount < from.count then
                    C_Container.SplitContainerItem(from.bag, from.slot, amount)
                else
                    C_Container.PickupContainerItem(from.bag, from.slot)
                end
                C_Container.PickupContainerItem(to.bag, to.slot)
                if CursorHasItem() then
                    ClearCursor()
                    job.mergeSkip[id] = true
                    Trace("merge %s: the move didn't take, merging stopped for it", job.names[id])
                    return true
                end
                job.merges = job.merges + 1
                job.mergeWait = { id = id, from = from, to = to, at = GetTime() }
                job.status = string.format(L["JOB_MERGING"], job.names[id])
                Trace("merge %s x%d: bag %d slot %d (%d) onto bag %d slot %d (%d)", job.names[id], amount,
                    from.bag, from.slot, from.count, to.bag, to.slot, to.count)
                Notify()
                return true
            end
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

-- After MAIL_SEND_SUCCESS: wait until the sent stacks have left the bags. Forever reports the mail as sent while
-- they're still in their slots [in-game 2026-12-17: the next take counted the bags too early, 3 sent feathers
-- still there, then 3 left and 1 arrived = "nothing arrived", and the job stopped]. Every take credits what
-- arrived by comparing bag counts, so it must start from bags that no longer hold the sent mail.
-- true = gone, go on; false = still waiting (or the job stopped).
function D:SettleSent(w)
    for _, a in ipairs(w.stacks) do
        local info = C_Container.GetContainerItemInfo(a.bag, a.slot)
        if info and info.itemID == a.id then
            if GetTime() - w.at < SENT_WAIT then return false end
            Trace("sent %s still in bag %d slot %d after %d s", self.job.names[a.id], a.bag, a.slot, SENT_WAIT)
            self:Stop(string.format(L["STOP_SENT_STUCK"], self.job.names[a.id]))
            return false
        end
    end
    Trace("sent stacks left the bags after %.1f s", GetTime() - w.at)
    self.job.wait = nil
    return true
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
        if w.kind == "sent" then
            if not self:SettleSent(w) then return end
        elseif not self:SettleTake(w) then
            return
        end
    end
    if C_Mail.IsCommandPending() then return end

    if job.kind == "take" then
        if job.phase == "take" then
            if job.goldLeft and self:TakeMoneyNext() then return end
            if self:TakeNext() then return end
            if not self.job then return end
            job.phase = "merge" -- tidy up: merge what was taken
        end
        if self:MergeNext() then return end
        if self.job then self:Finish() end
        return
    end
    if job.phase == "take" then
        if not job.quota then self:PlanRound() end
        if self:TakeNext() then return end
        if not self.job then return end
        job.phase = "merge"
    end
    if job.phase == "merge" then
        if self:MergeNext() then return end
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
        job.mailsSent = job.mailsSent + 1
        job.postagePaid = job.postagePaid + (w.price or 0)
        local sentNow = {}
        for id, n in pairs(job.mail) do
            job.sent[id] = (job.sent[id] or 0) + n
            sentNow[id] = n
        end
        job.mail = {}
        job.wait = { kind = "sent", stacks = job.attached, at = GetTime() }
        job.attached = {}
        job.quota = nil -- the next mail is planned from what's left
        for _, fn in ipairs(D.sentListeners) do
            local ok, err = pcall(fn, job.recipient, CF.CopyTable(sentNow)) -- each its own: Orders uses units up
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
