local ADDON_NAME, CF = ...

-- v0.9.0 crafting chains (user idea 2026-12-17; decisions: suggested, not automatic; the requester crafts).
-- Each character's learned item recipes are saved when it opens a profession window (as last seen, like the bank):
--   CF.db.crafts[realm][name][professionID] = { name = professionName, at = time,
--     r = { [outputItemID] = { id = recipeID, n = recipe name, y = units per craft (quantityMin), g = { [reagentID] = units } } } }
-- An open order that nobody else can fill (others' mail + unbound bags + unbound bank < remaining) whose requester
-- knows a recipe for the item gets a suggestion: order the reagents for the shortfall instead ("Craft" on the Orders
-- tab). Applying it orders the missing reagents for the requester (o.makes = the item) and lowers the item's order by
-- the shortfall; a minimum stock rule then counts what its owner can craft from held / incoming reagents (rule.craft).
-- One step only (ore → bar, not ore → bar → item).
local Cr = CF:RegisterModule("Crafts")
local Utils = CF.Utils
local L = CF.L

local function Realm() return CF.realm or Utils.Realm() end

---------------------------------------------------------------------------------------------------
-- Recipes
---------------------------------------------------------------------------------------------------
function Cr:Known(name)
    return ((CF.db.crafts[Realm()] or {})[name]) or {}
end

-- name's recipe for an item: rec, professionName (or nil).
function Cr:Recipe(name, itemID)
    for _, p in pairs(self:Known(name)) do
        local rec = p.r and p.r[itemID]
        if rec then return rec, p.name end
    end
end

local function Call(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a = pcall(f, ...)
    if ok then return a end
end

-- Read the open profession window (the logged-in character's own; never a linked, guild or NPC one).
function Cr:Scan()
    local T = C_TradeSkillUI
    if not (CF.me and type(T) == "table") then return end
    if T.IsTradeSkillReady and not Call(T.IsTradeSkillReady) then return end
    if Call(T.IsTradeSkillLinked) or Call(T.IsTradeSkillGuild) or Call(T.IsNPCCrafting) then return end
    local prof = Call(T.GetBaseProfessionInfo)
    if type(prof) ~= "table" or not prof.professionID then return end
    -- in the client, not in the generated docs ("hidden" in the in-game C function dump [in-game])
    local all = Call(T.GetAllRecipeIDs) -- luacheck: ignore 143
    local complete = type(all) == "table" and #all > 0
    local ids = complete and all or Call(T.GetFilteredRecipeIDs) -- filtered: search box may hide some → merge only
    if type(ids) ~= "table" then return end
    local recipes = {}
    for _, id in ipairs(ids) do
        local info = Call(T.GetRecipeInfo, id)
        if type(info) == "table" and info.learned and not info.isRecraft then
            local s = Call(T.GetRecipeSchematic, id, false)
            local out = type(s) == "table" and s.outputItemID
            if out and (s.quantityMin or 0) > 0 and not recipes[out] then
                local g, any = {}, false
                for _, slot in ipairs(s.reagentSlotSchematics or {}) do
                    local r = slot.required and slot.reagents and slot.reagents[1]
                    if r and r.itemID and (slot.quantityRequired or 0) > 0 then
                        g[r.itemID] = (g[r.itemID] or 0) + slot.quantityRequired
                        any = true
                    end
                end
                if any then recipes[out] = { id = id, n = info.name, y = s.quantityMin, g = g } end
            end
        end
    end
    local mine = CF.db.crafts[Realm()] or {}
    CF.db.crafts[Realm()] = mine
    mine[CF.me] = mine[CF.me] or {}
    local p = mine[CF.me][prof.professionID]
    local before = 0
    if p then for _ in pairs(p.r or {}) do before = before + 1 end end
    if not complete and p then
        for out, rec in pairs(p.r or {}) do recipes[out] = recipes[out] or rec end
    end
    local count = 0
    for _ in pairs(recipes) do count = count + 1 end
    mine[CF.me][prof.professionID] = { name = prof.professionName, at = time(), r = recipes }
    if count ~= before then CF:Print(L["CRAFTS_SAVED"], prof.professionName or "?", count) end
end

local pending = false
local function ScanSoon()
    if pending then return end
    pending = true
    C_Timer.After(1, function()
        pending = false
        Cr:Scan()
    end)
end

---------------------------------------------------------------------------------------------------
-- Suggestions
---------------------------------------------------------------------------------------------------
local function OpenRemaining(name, itemID)
    for _, o in ipairs(CF.Orders:Open()) do
        if o.itemID == itemID and Utils.SameName(o.requester, name) then return CF.Orders:Remaining(o) end
    end
    return 0
end
Cr.OpenRemaining = OpenRemaining

-- Units other characters could send to `name` (mail + unbound bags + unbound bank).
local function Others(name, itemID)
    local n = 0
    for who, h in pairs(CF.Inventory:Holdings(itemID)) do
        if not Utils.SameName(who, name) then n = n + h.mail + h.bagsFree + h.bankFree end
    end
    return n
end

-- "Culter Vault 40, Kaelen Cloudshaper 5" (who else holds a reagent)
local function HoldersText(name, itemID)
    local parts = {}
    for _, x in ipairs(CF.Inventory:HoldersList(itemID)) do
        if not Utils.SameName(x.name, name) then parts[#parts + 1] = string.format("%s %d", x.name, x.total) end
    end
    return table.concat(parts, ", ")
end

-- For an open order: { short, crafts, makes, recipe, prof, reagents = { { itemID, name, need, have, ordered, add,
-- holders }, ... } } or nil (someone can send it, or the requester can't make it).
function Cr:Suggest(o)
    if not o or o.done then return nil end
    local rem = CF.Orders:Remaining(o)
    if rem <= 0 then return nil end
    local rec, prof = self:Recipe(o.requester, o.itemID)
    if not rec then return nil end
    local short = rem - Others(o.requester, o.itemID)
    if short <= 0 then return nil end
    local crafts = math.ceil(short / rec.y)
    local s = { order = o, short = short, crafts = crafts, makes = crafts * rec.y, recipe = rec, prof = prof,
                reagents = {} }
    for id, q in pairs(rec.g) do
        local info = CF.Inventory:ItemInfo(id)
        local need = q * crafts
        local have = CF.Stock:Have(o.requester, id)
        local ordered = OpenRemaining(o.requester, id)
        s.reagents[#s.reagents + 1] = {
            itemID = id, name = info.n, icon = info.i, link = info.l, quality = info.q, need = need, have = have,
            ordered = ordered, add = math.max(0, need - have - ordered), holders = HoldersText(o.requester, id),
        }
    end
    table.sort(s.reagents, function(a, b) return a.name < b.name end)
    return s
end

-- "Thorium Ore ×20 (Culter Vault 40)"
function Cr:ReagentsText(s)
    local parts = {}
    for _, r in ipairs(s.reagents) do
        local t = string.format("%s ×%d", r.name, r.need)
        if r.holders ~= "" then t = t .. string.format(" (%s)", r.holders) end
        parts[#parts + 1] = t
    end
    return table.concat(parts, ", ")
end

-- Order the reagents instead: missing reagents ordered for the requester, the item's order lowered by the shortfall.
function Cr:Apply(o)
    local s = self:Suggest(o)
    if not s then return false end
    local placed = {}
    for _, r in ipairs(s.reagents) do
        if r.add > 0 then
            local ro = CF.Orders:Add(r, r.add, false, o.requester)
            if ro then ro.makes = o.itemID end
            placed[#placed + 1] = string.format("%s ×%d", r.name, r.add)
        end
    end
    if o.auto then
        local rule = CF.Stock:Rules(o.requester)[o.itemID]
        if rule then rule.craft = true end
    end
    CF.Orders:Shrink(o, s.short)
    CF:Print(L["CRAFT_APPLIED"], o.name, s.short, o.requester, #placed > 0 and table.concat(placed, ", ")
        or L["CRAFT_APPLIED_HELD"])
    return true
end

-- Units of an item `name` could craft from what it holds, has coming and has ordered (minimum stock, rule.craft).
function Cr:Craftable(name, itemID)
    local rec = self:Recipe(name, itemID)
    if not rec then return 0 end
    local crafts
    for id, q in pairs(rec.g) do
        local n = math.floor((CF.Stock:Have(name, id) + OpenRemaining(name, id)) / q)
        crafts = crafts and math.min(crafts, n) or n
    end
    return (crafts or 0) * rec.y
end

---------------------------------------------------------------------------------------------------
function Cr:OnInitialize()
    CF:AddCommand("crafts", function()
        local any = false
        for name, profs in pairs(CF.db.crafts[Realm()] or {}) do
            for _, p in pairs(profs) do
                local n = 0
                for _ in pairs(p.r or {}) do n = n + 1 end
                print(string.format("  %s: %s, %d item recipes", name, p.name or "?", n))
                any = true
            end
        end
        if not any then CF:Print(L["CRAFTS_NONE"]) end
    end)
end

function Cr:OnEnable()
    local f = CreateFrame("Frame", "CF_CraftsEvents")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }) do
        pcall(f.RegisterEvent, f, e)
    end
    f:SetScript("OnEvent", ScanSoon)
end
