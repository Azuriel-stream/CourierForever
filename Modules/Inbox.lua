local ADDON_NAME, CF = ...

-- Forever: GetInboxItemLink exists and works [in-game 2026-12-05] but no Blizzard Forever code calls it, so the
-- generated globals list doesn't know it.
-- luacheck: globals GetInboxItemLink

-- Reads the inbox (without opening mail: [in-game 2026-12-05]) into one group per item type.
-- COD and GM mail are never listed (Blizzard's Open All skips them too; taking from COD mail would pay it).
local Inbox = CF:RegisterModule("Inbox")
local Utils = CF.Utils

Inbox.groups = {}   -- sorted by name: { itemID, name, link, icon, quality, category, count, stacks, mails, minDays,
                    --   urgent (units expiring soon), entries = { { mail, att, count, days, sender, subject } } }
Inbox.byID = {}
Inbox.skipped = 0   -- COD/GM mails with items
Inbox.urgentItems = 0
Inbox.money, Inbox.moneyMails = 0, 0  -- gold Courier may take (not COD/GM mail), in how many mails
Inbox.shown, Inbox.total = 0, 0
Inbox.isOpen = false
Inbox.listeners = {}
Inbox.closeListeners = {}

local frame
local scanPending = false
local hooked = false

local function Call(list)
    for _, fn in ipairs(list) do
        local ok, err = pcall(fn)
        if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
    end
end

local function Notify() Call(Inbox.listeners) end

function Inbox:OnChange(fn)
    table.insert(self.listeners, fn)
end

-- The mailbox closed (any of the ways the client tells us).
function Inbox:OnClosed(fn)
    table.insert(self.closeListeners, fn)
end

-- Expiring soon: the day count the mail shows (floor) is within the warning window (default 3 days).
function Inbox:IsUrgent(days)
    return days ~= nil and math.floor(days) <= (CF.db.expiryWarnDays or 3)
end

function Inbox:Scan()
    local groups, byID, skipped, urgentItems = {}, {}, 0, 0
    local money, moneyMails = 0, 0
    local maxAttach = Utils.Const(ATTACHMENTS_MAX_RECEIVE, 16)
    local shown, total = GetInboxNumItems()
    for i = 1, shown or 0 do
        local _, _, sender, subject, gold, cod, daysLeft, itemCount, _, _, _, _, isGM = GetInboxHeaderInfo(i)
        -- Gold attached to a mail (auction sales...). COD and GM mail stay manual, as in Blizzard's Open All.
        if type(gold) == "number" and gold > 0 and not ((cod and cod > 0) or isGM) then
            money, moneyMails = money + gold, moneyMails + 1
        end
        if itemCount and itemCount > 0 then
            if (cod and cod > 0) or isGM then
                skipped = skipped + 1
            else
                local urgent = self:IsUrgent(daysLeft)
                for j = 1, maxAttach do
                    local name, itemID, icon, count, quality, _, isCurrency = GetInboxItem(i, j)
                    if itemID and not isCurrency and count and count > 0 then
                        local g = byID[itemID]
                        if not g then
                            local link = GetInboxItemLink(i, j)
                            local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
                            g = {
                                itemID = itemID, name = name or Utils.LinkName(link) or ("item " .. itemID),
                                link = link, icon = icon, quality = quality,
                                category = CF.Categorize(classID, subClassID),
                                count = 0, stacks = 0, mails = 0, urgent = 0, entries = {},
                            }
                            byID[itemID] = g
                            groups[#groups + 1] = g
                        end
                        g.count = g.count + count
                        g.stacks = g.stacks + 1
                        if g.lastMail ~= i then
                            g.mails = g.mails + 1
                            g.lastMail = i
                        end
                        if daysLeft and (not g.minDays or daysLeft < g.minDays) then g.minDays = daysLeft end
                        if urgent then
                            if g.urgent == 0 then urgentItems = urgentItems + 1 end
                            g.urgent = g.urgent + count
                        end
                        g.entries[#g.entries + 1] = {
                            mail = i, att = j, count = count, days = daysLeft or 99,
                            sender = sender, subject = subject,
                        }
                    end
                end
            end
        end
    end
    table.sort(groups, function(a, b) return a.name < b.name end)
    self.groups, self.byID, self.skipped, self.urgentItems = groups, byID, skipped, urgentItems
    self.money, self.moneyMails = money, moneyMails
    self.shown, self.total = shown or 0, total or shown or 0
    self.scanned = true
end

-- The first mail (as the inbox is now) with gold Courier may take: not COD, not from a GM.
function Inbox:FirstMoneyMail()
    for i = 1, GetInboxNumItems() or 0 do
        local _, _, _, _, gold, cod, _, _, _, _, _, _, isGM = GetInboxHeaderInfo(i)
        if type(gold) == "number" and gold > 0 and not ((cod and cod > 0) or isGM) then return i end
    end
    return nil
end

-- MAIL_INBOX_UPDATE comes in bursts: rescan once, shortly after.
function Inbox:ScanSoon()
    if scanPending then return end
    scanPending = true
    C_Timer.After(0.1, function()
        scanPending = false
        if Inbox.isOpen then
            Inbox:Scan()
            Notify()
        end
    end)
end

-- An item's stacks as they are now (mail numbers shift when an emptied mail disappears).
function Inbox:FreshEntries(itemID)
    self:Scan()
    local g = self.byID[itemID]
    return g and g.entries or {}
end

-- Mail beyond what the server sent (it sends a limited number; more arrive with CheckInbox, which the server
-- allows about once a minute). Returns seconds until the next fetch, 0 = now; nil = everything is loaded.
function Inbox:MoreMailIn()
    if self.total <= self.shown then return nil end
    local can, wait = C_Mail.CanCheckInbox()
    if can then return 0 end
    return type(wait) == "number" and math.max(0, math.ceil(wait)) or nil
end

-- Called every second while Courier's window is open: fetch the rest of the mail as soon as allowed.
function Inbox:FetchMoreIfAllowed()
    if not self.isOpen or self.fetching or self:MoreMailIn() ~= 0 then return end
    self.fetching = true
    CheckInbox()
end

local function Closed()
    if not Inbox.isOpen then return end
    Inbox.isOpen = false
    Inbox.fetching = false
    Inbox.scanned = false
    Inbox.groups, Inbox.byID, Inbox.skipped, Inbox.urgentItems = {}, {}, 0, 0
    Inbox.money, Inbox.moneyMails = 0, 0
    Call(Inbox.closeListeners)
    Notify()
end

local function OnEvent(_, event, ...)
    if event == "MAIL_SHOW" then
        Inbox.isOpen = true
        -- Forever opens/closes the mailbox through the player-interaction manager; hook the frame too so the
        -- close is never missed [in-game 2026-12-05: Courier's window stayed open after closing the mailbox].
        if not hooked and MailFrame and MailFrame.HookScript then
            hooked = true
            MailFrame:HookScript("OnHide", Closed)
        end
        Inbox:Scan()
        Notify()
    elseif event == "MAIL_INBOX_UPDATE" then
        Inbox.fetching = false
        Inbox:ScanSoon()
    elseif event == "MAIL_CLOSED" then
        Closed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local kind = ...
        local mailKind = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo
        if kind ~= nil and kind == mailKind then Closed() end
    end
end

function Inbox:OnEnable()
    frame = frame or CreateFrame("Frame", "CF_InboxFrame")
    frame:RegisterEvent("MAIL_SHOW")
    frame:RegisterEvent("MAIL_INBOX_UPDATE")
    frame:RegisterEvent("MAIL_CLOSED")
    pcall(frame.RegisterEvent, frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    frame:SetScript("OnEvent", OnEvent)
end
