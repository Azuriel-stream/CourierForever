local ADDON_NAME, CF = ...

-- Bags, bank and gold of every character, as last seen (v0.6.0). Account-wide, per realm:
--   CF.db.inventory[realm][fullName] = { class, faction,
--     bags = { [itemID] = units }, bagsBound = { [itemID] = bound units }, bagsAt,
--     bank = { ... }, bankBound = { ... }, bankAt, money, moneyAt }
--   CF.db.items[itemID] = { n = name, l = link, i = icon, q = quality, c = category }  (names for offline views)
-- Bags: read any time on the logged-in character (login, every bag change, logout).
-- Bank: the game only shows it while the bank is open; away from it every bank bag reports 0 slots
-- [in-game 2026-12-08], so it's saved on every change while open and kept as "seen N ago".
-- Soulbound items count for search and tooltips but are never offered for mail ("sendable" counts).
-- Never saved while leaving the world or at logout: v0.11.0 saved there and every character's bags came out empty and
-- gold 0, each saved at its logout time [in-game 2026-12-18]. A /reload's PLAYER_LOGOUT still reads full bags
-- [in-game 2026-12-18 probe], so the empty read comes from a real logout or from an event fired while leaving: the
-- probe below records which. Bag changes and PLAYER_MONEY keep both current instead.
local Inv = CF:RegisterModule("Inventory")
local Utils = CF.Utils
local L = CF.L

Inv.BAGS = { 0, 1, 2, 3, 4, 5 }  -- backpack, 4 bags, reagent bag (0 slots if none)
local BANK_FIRST, BANK_LAST = 6, 14 -- Enum.BagIndex.CharacterBankTab_1..9 [docs]; 6 = the 48-slot bank [in-game]
Inv.bankOpen = false
Inv.inWorld = false   -- PLAYER_ENTERING_WORLD .. PLAYER_LEAVING_WORLD: bags and gold read true only then
Inv.listeners = {}
Inv.bankListeners = {}  -- fn(open) when the bank opens / closes (Modules/Bank.lua)

local frame
local index, indexAt   -- holdings index, rebuilt when something was saved (or after a minute: mail expiry)

function Inv:OnChange(fn) table.insert(self.listeners, fn) end
function Inv:OnBank(fn) table.insert(self.bankListeners, fn) end

local function CallBank(open)
    for _, fn in ipairs(Inv.bankListeners) do
        local ok, err = pcall(fn, open)
        if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
    end
end

local function Notify()
    index = nil
    for _, fn in ipairs(Inv.listeners) do
        local ok, err = pcall(fn)
        if not ok then CF:Print("|cffFF4444Error:|r %s", tostring(err)) end
    end
end

-- Call after a mailbox snapshot was saved: the holdings index is out of date.
function Inv:Invalidate() index = nil end

local function Realm() return CF.realm or Utils.Realm() end

function Inv:RealmData()
    local realm = Realm()
    CF.db.inventory[realm] = CF.db.inventory[realm] or {}
    return CF.db.inventory[realm]
end

function Inv:Data(name)
    return self:RealmData()[name]
end

local function Mine()
    if not CF.me then return nil end
    local all = Inv:RealmData()
    local d = all[CF.me]
    if not d then
        d = {}
        all[CF.me] = d
    end
    local _, class = UnitClass("player")
    d.class, d.faction = class, UnitFactionGroup("player")
    return d
end

-- Item names: an item whose data the client hasn't loaded yet comes with an empty name ("") and a "[]" link
-- [in-game 2026-12-08: bag rows without names]. Never cache that: try the other sources, else ask the client to load
-- it (GET_ITEM_INFO_RECEIVED) and redraw when it arrives.
local pending = {}  -- [itemID] = true: data requested
local function Valid(n) return type(n) == "string" and n ~= "" end
Inv.ValidName = Valid

local function ClientName(id)
    local n = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if Valid(n) then return n end
    n = C_Item.GetItemInfo and C_Item.GetItemInfo(id)
    if Valid(n) then return n end
    return nil
end

local function RequestName(id)
    if pending[id] then return end
    pending[id] = true
    if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
end

local function Remember(id, info)
    local c = CF.db.items[id]
    if c and Valid(c.n) then return end
    local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(id)
    local link = info.hyperlink
    local name = (Valid(info.itemName) and info.itemName) or (Valid(Utils.LinkName(link)) and Utils.LinkName(link))
        or ClientName(id)
    CF.db.items[id] = {
        n = name, l = Valid(Utils.LinkName(link)) and link or (c and c.l) or nil, i = info.iconFileID,
        q = info.quality, c = CF.Categorize(classID, subClassID),
    }
    if not name then RequestName(id) end
end

-- { [id] = units }, { [id] = bound units }, slots seen
local function Scan(first, last, list)
    local all, bound, slots = {}, {}, 0
    local bags = list or {}
    if not list then for b = first, last do bags[#bags + 1] = b end end
    for _, bag in ipairs(bags) do
        local n = C_Container.GetContainerNumSlots(bag) or 0
        slots = slots + n
        for slot = 1, n do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = info and info.itemID
            if id then
                local c = info.stackCount or 1
                all[id] = (all[id] or 0) + c
                if info.isBound then bound[id] = (bound[id] or 0) + c end
                Remember(id, info)
            end
        end
    end
    return all, bound, slots
end

-- Skipped outside the world and when the bags show no slots (the backpack always has 16: 0 = not readable yet).
function Inv:SaveBags()
    if not self.inWorld then return end
    local all, bound, slots = Scan(nil, nil, self.BAGS)
    if slots == 0 then return end
    local d = Mine()
    if not d then return end
    d.bags, d.bagsBound = all, bound
    d.bagsAt = time()
    Notify()
end

-- Only while the bank is open and shows slots (a closed bank reads as empty: never save that).
function Inv:SaveBank()
    if not self.bankOpen then return end
    if C_Bank and C_Bank.CanViewBank and Enum and Enum.BankType
        and not C_Bank.CanViewBank(Enum.BankType.Character) then return end
    local all, bound, slots = Scan(BANK_FIRST, BANK_LAST)
    if slots == 0 then return end
    local d = Mine()
    if not d then return end
    d.bank, d.bankBound, d.bankAt = all, bound, time()
    Notify()
end

function Inv:SaveMoney()
    if not self.inWorld then return end
    local d = Mine()
    if not d then return end
    d.money, d.moneyAt = GetMoney() or 0, time()
end

---------------------------------------------------------------------------------------------------
-- Live bags (the logged-in character)
---------------------------------------------------------------------------------------------------

-- Units of an item in this character's bags that can go in the mail: not soulbound, not locked.
function Inv:Sendable(itemID)
    local n = 0
    for _, s in ipairs(Utils.BagStacks(itemID)) do
        if not s.bound and not s.locked then n = n + s.count end
    end
    return n
end

-- Name, link, icon, quality, category: the cache, else the client; while the client is still loading the item,
-- "item 1234" (the row is redrawn when the name arrives).
function Inv:ItemInfo(id)
    local c = CF.db.items[id]
    if c and Valid(c.n) then return c end
    local name, link, quality, _, _, _, _, _, _, icon
    if C_Item.GetItemInfo then name, link, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id) end
    if not Valid(name) then name = ClientName(id) end
    local _, _, _, _, icon2, classID, subClassID = C_Item.GetItemInfoInstant(id)
    local info = { n = name, l = (Valid(link) and link) or (c and c.l), i = icon or icon2 or (c and c.i),
                   q = quality or (c and c.q), c = CF.Categorize(classID, subClassID) }
    if name then
        CF.db.items[id] = info
        return info
    end
    RequestName(id)
    info.n = string.format(L["ITEM_LOADING"], id)
    return info
end

function Inv:ItemName(id)
    local g = CF.Inbox.byID[id]
    return (g and g.name) or self:ItemInfo(id).n
end

-- At a mailbox: the inbox groups plus what this character's bags can send, shaped like CF.Inbox.
-- g.count = mail + bags; g.places = { mail =, bags = }; mail fields (entries, urgent, minDays...) as in the inbox.
function Inv:LiveView()
    local inbox = CF.Inbox
    local view = {
        isLive = true, groups = {}, byID = {}, skipped = inbox.skipped, shown = inbox.shown, total = inbox.total,
        urgentItems = inbox.urgentItems,
    }
    for _, ig in ipairs(inbox.groups) do
        local g = {}
        for k, v in pairs(ig) do g[k] = v end
        g.places = { mail = ig.count, bags = 0 }
        view.byID[ig.itemID] = g
        view.groups[#view.groups + 1] = g
    end
    local bagUnits = {}
    for _, bag in ipairs(self.BAGS) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.isBound then
                bagUnits[info.itemID] = (bagUnits[info.itemID] or 0) + (info.stackCount or 1)
                Remember(info.itemID, info)
            end
        end
    end
    for id, n in pairs(bagUnits) do
        local g = view.byID[id]
        if not g then
            local c = self:ItemInfo(id)
            g = { itemID = id, name = c.n, link = c.l, icon = c.i, quality = c.q, category = c.c,
                  count = 0, stacks = 0, mails = 0, urgent = 0, entries = {}, places = { mail = 0, bags = 0 } }
            view.byID[id] = g
            view.groups[#view.groups + 1] = g
        end
        g.places.bags = n
        g.count = g.count + n
    end
    table.sort(view.groups, function(a, b) return a.name < b.name end)
    return view
end

---------------------------------------------------------------------------------------------------
-- Holdings: who holds an item where (mail snapshots + bags + banks), for tooltips and orders.
---------------------------------------------------------------------------------------------------

-- index[id][name] = { mail =, bags =, bank =, bagsFree =, bankFree = } (free = not soulbound)
local function BuildIndex()
    local idx, now = {}, time()
    local function Entry(id, name)
        idx[id] = idx[id] or {}
        local e = idx[id][name]
        if not e then
            e = { mail = 0, bags = 0, bank = 0, bagsFree = 0, bankFree = 0 }
            idx[id][name] = e
        end
        return e
    end
    for name, s in pairs(CF.db.snapshots[Realm()] or {}) do
        for _, sg in ipairs(s.groups or {}) do
            for _, e in ipairs(sg.e or {}) do
                if (e.x or now) >= now then
                    local x = Entry(sg.id, name)
                    x.mail = x.mail + e.c
                end
            end
        end
    end
    for name, d in pairs(Inv:RealmData()) do
        for id, n in pairs(d.bags or {}) do
            local x = Entry(id, name)
            x.bags = n
            x.bagsFree = n - ((d.bagsBound or {})[id] or 0)
        end
        for id, n in pairs(d.bank or {}) do
            local x = Entry(id, name)
            x.bank = n
            x.bankFree = n - ((d.bankBound or {})[id] or 0)
        end
    end
    return idx
end

-- { [name] = { mail, bags, bank, bagsFree, bankFree } } for one item (empty table if nobody has it).
function Inv:Holdings(itemID)
    if not index or (indexAt and time() - indexAt > 60) then
        index, indexAt = BuildIndex(), time()
    end
    return index[itemID] or {}
end

-- "bank 40 · mail 20 · bags 5" (places with units, biggest first is not needed: fixed order reads better)
function Inv:Describe(h)
    local parts = {}
    if h.mail > 0 then parts[#parts + 1] = string.format(L["PLACE_MAIL_N"], h.mail) end
    if h.bags > 0 then parts[#parts + 1] = string.format(L["PLACE_BAGS_N"], h.bags) end
    if h.bank > 0 then parts[#parts + 1] = string.format(L["PLACE_BANK_N"], h.bank) end
    return table.concat(parts, " · ")
end

-- Sorted { { name =, h = }, ... }: most units first.
function Inv:HoldersList(itemID)
    local list = {}
    for name, h in pairs(self:Holdings(itemID)) do
        local total = h.mail + h.bags + h.bank
        if total > 0 then list[#list + 1] = { name = name, h = h, total = total } end
    end
    table.sort(list, function(a, b)
        if a.total ~= b.total then return a.total > b.total end
        return a.name < b.name
    end)
    return list
end

local function ClassColored(name)
    local d = Inv:Data(name)
    local chars = CF.db.characters[Realm()] or {}
    local class = (d and d.class) or (chars[name] and chars[name].class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c and type(c.colorStr) == "string" then return "|c" .. c.colorStr .. name .. "|r" end
    return name
end
Inv.ClassColored = ClassColored

---------------------------------------------------------------------------------------------------
-- Item tooltips: how many each character holds, and where (/courier tooltip on|off)
---------------------------------------------------------------------------------------------------
local TIP_MAX = 8

-- force: add them even with tooltip counts off (Courier's own order rows).
function Inv:AddTooltipLines(tooltip, itemID, force)
    if (not CF.db.tooltipCounts and not force) or type(itemID) ~= "number" then return end
    local list = self:HoldersList(itemID)
    if #list == 0 then return end
    tooltip:AddLine(" ")
    local total = 0
    for i, x in ipairs(list) do
        total = total + x.total
        if i <= TIP_MAX then
            tooltip:AddDoubleLine(ClassColored(x.name), self:Describe(x.h), 1, 1, 1, 1, 0.82, 0.38)
        end
    end
    if #list > TIP_MAX then
        tooltip:AddLine(string.format(L["TIP_MORE_CHARS"], #list - TIP_MAX), 0.6, 0.6, 0.6)
    end
    if #list > 1 then
        tooltip:AddDoubleLine(L["TIP_TOTAL"], string.format(L["ROW_COUNT"], total), 0.78, 0.63, 0.4, 1, 0.82, 0.38)
    end
end

local function OnTooltipItem(tooltip, data)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    local id = data and data.id
    if issecretvalue and issecretvalue(id) then return end -- never compare a secret
    if type(id) ~= "number" then return end
    local ok, err = pcall(Inv.AddTooltipLines, Inv, tooltip, id)
    if not ok and CF.db.debugTooltip then CF:Print("tooltip: %s", tostring(err)) end
end
Inv.OnTooltipItem = OnTooltipItem -- tests

---------------------------------------------------------------------------------------------------
-- Gold per character
---------------------------------------------------------------------------------------------------

-- Sorted { { name =, money =, at = }, ... } and the total, this realm.
function Inv:GoldList()
    local list, total = {}, 0
    for name, d in pairs(self:RealmData()) do
        if d.money then
            list[#list + 1] = { name = name, money = d.money, at = d.moneyAt }
            total = total + d.money
        end
    end
    table.sort(list, function(a, b) return a.money > b.money end)
    return list, total
end

---------------------------------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------------------------------
local BANKER = { [8] = true, [67] = true } -- Enum.PlayerInteractionType Banker, CharacterBanker [docs]

local function BankOpened()
    local was = Inv.bankOpen -- BANKFRAME_OPENED and the interaction manager both report it
    Inv.bankOpen = true
    Inv:SaveBank()
    C_Timer.After(0.5, function() Inv:SaveBank() end) -- contents may arrive a moment after the frame
    if not was then CallBank(true) end
end

local function BankClosed()
    if not Inv.bankOpen then return end
    Inv:SaveBank() -- skipped if the client already dropped the contents
    Inv.bankOpen = false
    CallBank(false)
end

local redraw = false
local function NameArrived(id)
    if not pending[id] then return end
    pending[id] = nil
    local name = ClientName(id)
    if not name then return end
    local c = CF.db.items[id] or {}
    c.n = name
    if not Valid(Utils.LinkName(c.l)) then
        local _, link
        if C_Item.GetItemInfo then _, link = C_Item.GetItemInfo(id) end
        c.l = Valid(link) and link or nil
    end
    CF.db.items[id] = c
    if not redraw then -- names come in bursts: one redraw
        redraw = true
        C_Timer.After(0.2, function()
            redraw = false
            Notify()
        end)
    end
end

-- Probe (retire once it has shown the cause): every bag / gold read from PLAYER_LEAVING_WORLD to PLAYER_LOGOUT,
-- in CF.db.logoutProbe = { who =, { ev =, t =, slots =, kinds =, money = }, ... } (the last 12).
local function Probe(event)
    if event == "PLAYER_LEAVING_WORLD" then CF.db.logoutProbe = { who = CF.me } end
    local list = CF.db.logoutProbe
    if type(list) ~= "table" or #list >= 12 then return end
    local all, _, slots = Scan(nil, nil, Inv.BAGS)
    local kinds = 0
    for _ in pairs(all) do kinds = kinds + 1 end
    list[#list + 1] = { ev = event, t = GetTime and GetTime(), slots = slots, kinds = kinds, money = GetMoney and GetMoney() }
end

local function OnEvent(_, event, arg1)
    if not Inv.inWorld and (event == "BAG_UPDATE_DELAYED" or event == "PLAYER_MONEY" or event == "PLAYER_LOGOUT") then
        Probe(event)
    end
    if event == "GET_ITEM_INFO_RECEIVED" then
        NameArrived(arg1)
    elseif event == "BAG_UPDATE_DELAYED" then
        Inv:SaveBags()
        if Inv.bankOpen then Inv:SaveBank() end
    elseif event == "PLAYERBANKSLOTS_CHANGED" then
        Inv:SaveBank()
    elseif event == "BANKFRAME_OPENED" then
        BankOpened()
    elseif event == "BANKFRAME_CLOSED" then
        BankClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        if BANKER[arg1] then BankOpened() end
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if BANKER[arg1] then BankClosed() end
    elseif event == "PLAYER_MONEY" then
        Inv:SaveMoney()
    elseif event == "PLAYER_ENTERING_WORLD" then
        Inv.inWorld = true
        Inv:SaveBags()
        Inv:SaveMoney()
    elseif event == "PLAYER_LEAVING_WORLD" then
        Inv.inWorld = false
        Probe(event)
    end
end

function Inv:OnInitialize()
    -- v0.6.0 test build cached empty names ("") for items the client hadn't loaded: drop those entries.
    for id, c in pairs(CF.db.items) do
        if type(c) ~= "table" or not Valid(c.n) then CF.db.items[id] = nil end
    end
    CF:AddCommand("tooltip", function(rest)
        rest = strtrim(rest or ""):lower()
        if rest == "on" then
            CF.db.tooltipCounts = true
        elseif rest == "off" then
            CF.db.tooltipCounts = false
        else
            CF.db.tooltipCounts = not CF.db.tooltipCounts
        end
        CF:Print(L["TOOLTIP_SET"], CF.db.tooltipCounts and L["ON"] or L["OFF"])
    end)
    CF:AddCommand("gold", function()
        local list, total = Inv:GoldList()
        if #list == 0 then
            CF:Print(L["GOLD_NONE"])
            return
        end
        CF:Print(L["GOLD_HEADER"], #list)
        for _, x in ipairs(list) do
            print(string.format("  %s: %s", ClassColored(x.name), Utils.Money(x.money)))
        end
        print(string.format("  %s: %s", L["TIP_TOTAL"], Utils.Money(total)))
    end)
end

function Inv:OnEnable()
    frame = frame or CreateFrame("Frame", "CF_InventoryFrame")
    for _, e in ipairs({ "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
                         "PLAYER_MONEY", "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "PLAYER_LOGOUT" }) do
        frame:RegisterEvent(e)
    end
    pcall(frame.RegisterEvent, frame, "PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
    pcall(frame.RegisterEvent, frame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    frame:SetScript("OnEvent", OnEvent)
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnTooltipItem)
    end
    self.inWorld = true -- enabled in the world (login or /reload); PLAYER_ENTERING_WORLD follows and saves again
    self:SaveBags()
    self:SaveMoney()
end
