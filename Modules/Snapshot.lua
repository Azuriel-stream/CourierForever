local ADDON_NAME, CF = ...

-- Mailbox snapshots: what each character's mailbox held the last time it was read, so Courier can show it anywhere
-- (any character, away from a mailbox). Saved after every inbox read while a mailbox is open; account-wide.
-- Expiry is stored as a point in time, so the day counts keep going down while you're away.
--   CF.db.snapshots[realm][fullName] = { at, shown, total, skipped, class, groups = {
--     { id, name, link, icon, quality, cat, e = { { c = count, x = expiresAt, s = sender, j = subject }, ... } } } }
local Snap = CF:RegisterModule("Snapshot")
local DAY = 86400

function Snap:Save()
    local inbox = CF.Inbox
    if not inbox.isOpen or not CF.me then return end
    local now = time()
    local groups = {}
    for _, g in ipairs(inbox.groups) do
        local entries = {}
        for i, e in ipairs(g.entries) do
            entries[i] = { c = e.count, x = now + math.floor((e.days or 0) * DAY), s = e.sender, j = e.subject }
        end
        groups[#groups + 1] = {
            id = g.itemID, name = g.name, link = g.link, icon = g.icon, quality = g.quality, cat = g.category,
            e = entries,
        }
    end
    local realm = CF.realm or CF.Utils.Realm()
    CF.db.snapshots[realm] = CF.db.snapshots[realm] or {}
    local _, class = UnitClass("player")
    CF.db.snapshots[realm][CF.me] = {
        at = now, shown = inbox.shown, total = inbox.total, skipped = inbox.skipped, class = class, groups = groups,
    }
end

-- Characters with a snapshot on this realm, newest first: { { name =, at =, class =, items = }, ... }
function Snap:List()
    local list = {}
    for name, s in pairs(CF.db.snapshots[CF.realm or CF.Utils.Realm()] or {}) do
        list[#list + 1] = { name = name, at = s.at, class = s.class, items = #(s.groups or {}) }
    end
    table.sort(list, function(a, b) return (a.at or 0) > (b.at or 0) end)
    return list
end

Snap.ALL = "*ALL" -- View key: every character's snapshot combined

-- Adds one character's snapshot to a view (groups merged by item; g.owners[name] = units that character holds).
local function AddToView(view, name, s, now)
    view.skipped = view.skipped + (s.skipped or 0)
    view.shown = view.shown + (s.shown or 0)
    view.total = view.total + (s.total or 0)
    if not view.at or (s.at or 0) < view.at then view.at = s.at end -- the oldest snapshot in the view
    for _, sg in ipairs(s.groups or {}) do
        local g = view.byID[sg.id]
        if not g then
            g = {
                itemID = sg.id, name = sg.name, link = sg.link, icon = sg.icon, quality = sg.quality,
                category = sg.cat, count = 0, stacks = 0, mails = 0, urgent = 0, entries = {}, owners = {},
            }
        end
        local seen = {}
        for _, e in ipairs(sg.e or {}) do
            local days = ((e.x or now) - now) / DAY
            if days >= 0 then
                g.count = g.count + e.c
                g.stacks = g.stacks + 1
                g.owners[name] = (g.owners[name] or 0) + e.c
                local mailKey = tostring(e.s) .. "|" .. tostring(e.j) .. "|" .. tostring(e.x)
                if not seen[mailKey] then
                    seen[mailKey] = true
                    g.mails = g.mails + 1
                end
                if not g.minDays or days < g.minDays then g.minDays = days end
                if CF.Inbox:IsUrgent(days) then g.urgent = g.urgent + e.c end
                g.entries[#g.entries + 1] = { count = e.c, days = days, sender = e.s, subject = e.j, owner = name }
            end
        end
        if g.count > 0 and not view.byID[sg.id] then
            view.byID[sg.id] = g
            view.groups[#view.groups + 1] = g
        end
    end
end

-- A read-only view shaped like CF.Inbox (groups, byID, skipped, shown, total, urgentItems), days counted from now.
-- name = a character, or Snap.ALL for every character on this realm combined.
-- Mail whose expiry has passed is gone from the real mailbox (returned or deleted), so it's dropped here too.
function Snap:View(name)
    local realm = CF.db.snapshots[CF.realm or CF.Utils.Realm()] or {}
    local now = time()
    local view = {
        owner = name, isAll = name == Snap.ALL, isOpen = false, isSnapshot = true,
        groups = {}, byID = {}, skipped = 0, shown = 0, total = 0, urgentItems = 0, mailboxes = 0,
    }
    if view.isAll then
        for owner, s in pairs(realm) do
            AddToView(view, owner, s, now)
            view.mailboxes = view.mailboxes + 1
        end
        if view.mailboxes == 0 then return nil end
    else
        local s = realm[name]
        if not s then return nil end
        AddToView(view, name, s, now)
        view.mailboxes = 1
    end
    table.sort(view.groups, function(a, b) return a.name < b.name end)
    for _, g in ipairs(view.groups) do
        if g.urgent > 0 then view.urgentItems = view.urgentItems + 1 end
    end
    return view
end

function Snap:Forget(name)
    local realm = CF.db.snapshots[CF.realm or CF.Utils.Realm()]
    if realm then realm[name] = nil end
end

function Snap:OnInitialize()
    CF.Inbox:OnChange(function() Snap:Save() end)
end
