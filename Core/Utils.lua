local ADDON_NAME, CF = ...

local Utils = {}
CF.Utils = Utils

-- Forever: characters can have a surname; mail needs "First Surname" [in-game 2026-12-05].
-- UnitName returns (first, surname) on Forever (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua).
local function Separator()
    local c = Constants and Constants.CharacterNameSeparatorConsts
    local sep = c and c.CHARACTERNAME_SURNAME_SEPARATOR
    return type(sep) == "string" and sep or " "
end

-- A Blizzard number constant, or the fallback (Blizzard_MailFrame defines the mail ones).
function Utils.Const(value, fallback)
    return type(value) == "number" and value or fallback
end

function Utils.FullName(first, surname)
    if first and first ~= "" and surname and surname ~= "" then
        return first .. Separator() .. surname
    end
    return first
end

function Utils.PlayerFullName()
    local first, surname
    if UnitNameUnmodified then first, surname = UnitNameUnmodified("player") end
    if not first then first, surname = UnitName("player") end
    return Utils.FullName(first, surname)
end

function Utils.Realm()
    return (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName()) or "?"
end

-- Same name? Case-insensitive, extra spaces ignored.
function Utils.SameName(a, b)
    if not a or not b then return false end
    local function norm(s) return strtrim(s):gsub("%s+", " "):lower() end
    return norm(a) == norm(b)
end

function Utils.Money(copper)
    copper = copper or 0
    local s = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString and C_CurrencyInfo.GetCoinTextureString(copper)
    if type(s) == "string" then return s end
    s = GetMoneyString and GetMoneyString(copper)
    if type(s) == "string" then return s end
    return string.format("%dg %ds %dc", math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

-- Backpack + 4 bags. Profession bags (family ~= 0) don't count: they only take their own kind of item.
local BAGS = { 0, 1, 2, 3, 4 }
-- Where taken items can land: also the reagent bag slot (Enum.BagIndex.ReagentBag = 5 [docs]; 0 slots if none).
local ALL_BAGS = { 0, 1, 2, 3, 4, 5 }

function Utils.FreeBagSlots()
    local free = 0
    for _, bag in ipairs(BAGS) do
        local n, family = C_Container.GetContainerNumFreeSlots(bag)
        if n and (family == nil or family == 0) then free = free + n end
    end
    return free
end

-- Free slots an item could be taken into: general bags plus profession bags of its kind (herb bag for herbs...).
-- Item family and bag family are bit fields [docs: C_Item.GetItemFamily, C_Container.GetContainerNumFreeSlots].
function Utils.RoomFor(itemID)
    local fam = C_Item.GetItemFamily and C_Item.GetItemFamily(itemID)
    if type(fam) ~= "number" then fam = 0 end
    local free = 0
    for _, bag in ipairs(BAGS) do
        local n, family = C_Container.GetContainerNumFreeSlots(bag)
        if type(family) ~= "number" then family = 0 end
        if n and (family == 0 or bit.band(fam, family) ~= 0) then free = free + n end
    end
    return free
end

-- An empty bag slot an item can go into: general bags first, then a profession bag of its kind. bag, slot or nil.
function Utils.FreeSlotFor(itemID)
    local fam = C_Item.GetItemFamily and C_Item.GetItemFamily(itemID)
    if type(fam) ~= "number" then fam = 0 end
    for pass = 1, 2 do
        for _, bag in ipairs(BAGS) do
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

-- Stacks of an item in the bags: { { bag =, slot =, count =, locked =, bound = }, ... }
function Utils.BagStacks(itemID)
    local list = {}
    for _, bag in ipairs(ALL_BAGS) do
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

-- Everything in the bags: { [itemID] = count }
function Utils.BagMap()
    local map = {}
    for _, bag in ipairs(ALL_BAGS) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID then map[info.itemID] = (map[info.itemID] or 0) + (info.stackCount or 1) end
        end
    end
    return map
end

function Utils.BagCount(itemID)
    local n = 0
    for _, s in ipairs(Utils.BagStacks(itemID)) do n = n + s.count end
    return n
end

function Utils.MaxStack(itemID)
    local n = C_Item.GetItemMaxStackSizeByID(itemID)
    if type(n) ~= "number" or n < 1 then return 1 end
    return n
end

function Utils.QualityColor(quality)
    local c = ITEM_QUALITY_COLORS and quality and ITEM_QUALITY_COLORS[quality]
    if c and c.r then return c.r, c.g, c.b end
    return 1, 1, 1
end

-- Name from an item link: |cff...|Hitem:...|h[Name]|h|r
function Utils.LinkName(link)
    return type(link) == "string" and link:match("%[(.-)%]") or nil
end
