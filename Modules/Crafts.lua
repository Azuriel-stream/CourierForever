local ADDON_NAME, CF = ...

-- v0.9.0 crafting chains (user idea 2026-12-17; decisions: suggested, not automatic; the requester crafts).
-- v0.10.0: an alt crafts when the requester can't (user: Kaelen can make Light Leather for Caelia): reagents ordered
-- for the alt (o.makes / o.makesFor), the item's order stays open with o.craftBy, the alt is reminded at login.
-- Each character's learned item recipes are saved when it opens a profession window (as last seen, like the bank):
--   CF.db.crafts[realm][name][professionID] = { name = professionName, at = time,
--     r = { [outputItemID] = { id = recipeID, n = recipe name, y = units per craft (quantityMin), g = { [reagentID] = units } } } }
-- An open order that nobody else can fill (others' mail + unbound bags + unbound bank < remaining) whose requester
-- knows a recipe for the item gets a suggestion: order the reagents for the shortfall instead ("Craft" on the Orders
-- tab). Applying it orders the missing reagents for the requester (o.makes = the item) and lowers the item's order by
-- the shortfall; a minimum stock rule then counts what its owner can craft from held / incoming reagents (rule.craft).
-- One step only (ore → bar, not ore → bar → item).
-- v0.12.0: reagents unticked in the Order reagents checklist (vendor items; CF.db.skipReagents, all characters and
-- recipes) are never ordered, here or on the profession window.
local Cr = CF:RegisterModule("Crafts")
local Utils = CF.Utils
local L = CF.L

local function Realm() return CF.realm or Utils.Realm() end

---------------------------------------------------------------------------------------------------
-- Reagents the player doesn't want ordered
---------------------------------------------------------------------------------------------------
function Cr:Skipped(itemID) return CF.db.skipReagents[itemID] == true end

function Cr:SetSkipped(itemID, skip)
    CF.db.skipReagents[itemID] = skip and true or nil
    CF.Orders:Touch() -- redraws the checklist and the Orders tab
end

-- What a reagent entry (need, have, ordered) lacks, and how much of that to order: e.missing, e.skip, e.add.
function Cr:Fill(e)
    e.missing = math.max(0, e.need - e.have - e.ordered)
    e.skip = self:Skipped(e.itemID)
    e.add = e.skip and 0 or e.missing
    return e
end

-- "order 20" / "not ordered" / "ordered" / "enough", and its colour.
function Cr:StateText(e)
    if e.add > 0 then return string.format(L["REAGENTS_TIP_ORDER"], e.add), 1, 0.82, 0 end
    if e.missing > 0 then return L["REAGENTS_TIP_SKIP"], 0.6, 0.6, 0.6 end
    if e.have < e.need then return L["REAGENTS_TIP_ORDERED"], 0.4, 1, 0.4 end
    return L["REAGENTS_TIP_OK"], 0.4, 1, 0.4
end

-- Chat: what's missing but was left out ("Coarse Thread ×15"), so the player knows what to buy.
function Cr:SkippedText(list)
    local parts = {}
    for _, e in ipairs(list) do
        if e.skip and e.missing > 0 then parts[#parts + 1] = string.format("%s ×%d", e.name, e.missing) end
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

---------------------------------------------------------------------------------------------------
-- Recipes
---------------------------------------------------------------------------------------------------
function Cr:Known(name)
    return ((CF.db.crafts[Realm()] or {})[name]) or {}
end

-- Characters (not you) with a saved recipe that uses an item as a reagent, sorted (routing rules, v0.11.0).
function Cr:Users(itemID)
    local list = {}
    for name, profs in pairs(CF.db.crafts[Realm()] or {}) do
        if not Utils.SameName(name, CF.me) then
            local uses = false
            for _, p in pairs(profs) do
                for _, rec in pairs(p.r or {}) do
                    if rec.g and rec.g[itemID] then uses = true break end
                end
                if uses then break end
            end
            if uses then list[#list + 1] = name end
        end
    end
    table.sort(list)
    return list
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
Cr.HoldersText = HoldersText

-- Crafts `name` can make now from the reagents it holds (bags + bank + mailbox + on the way).
local function ReadyCrafts(name, rec)
    local crafts
    for id, q in pairs(rec.g) do
        local n = math.floor(CF.Stock:Have(name, id) / q)
        crafts = crafts and math.min(crafts, n) or n
    end
    return crafts or 0
end

-- Who makes an order's item (v0.10.0): the requester if it knows a recipe (no mail needed for the result), else the
-- character with reagents for the most crafts (then by name). Returns crafter, recipe, professionName.
function Cr:Crafter(o)
    local rec, prof = self:Recipe(o.requester, o.itemID)
    if rec then return o.requester, rec, prof end
    local best
    for name in pairs(CF.db.crafts[Realm()] or {}) do
        if not Utils.SameName(name, o.requester) then
            local r, p = self:Recipe(name, o.itemID)
            if r then
                local ready = ReadyCrafts(name, r)
                if not best or ready > best.ready or (ready == best.ready and name < best.name) then
                    best = { name = name, rec = r, prof = p, ready = ready }
                end
            end
        end
    end
    if best then return best.name, best.rec, best.prof end
end

local function Reagent(crafter, id, need)
    local info = CF.Inventory:ItemInfo(id)
    local icon = info.i or select(5, C_Item.GetItemInfoInstant(id)) -- the name cache may hold no icon
    local have = CF.Stock:Have(crafter, id)
    local ordered = OpenRemaining(crafter, id)
    return Cr:Fill({
        itemID = id, name = info.n, icon = icon, link = info.l, quality = info.q, need = need, have = have,
        ordered = ordered, holders = HoldersText(crafter, id),
    })
end

-- For an open order: { short, crafts, makes, crafter, self (crafter is the requester), recipe, prof,
-- reagents = { { itemID, name, need, have, ordered, missing, skip, add, holders }, ... } } or nil (someone can send it, nobody can
-- make it, or an alt already took it on: see Cr:Status).
function Cr:Suggest(o)
    if not o or o.done or o.craftBy then return nil end
    local rem = CF.Orders:Remaining(o)
    if rem <= 0 then return nil end
    local short = rem - Others(o.requester, o.itemID)
    if short <= 0 then return nil end
    local crafter, rec, prof = self:Crafter(o)
    if not crafter then return nil end
    local crafts = math.ceil(short / rec.y)
    local s = { order = o, short = short, crafts = crafts, makes = crafts * rec.y, recipe = rec, prof = prof,
                crafter = crafter, self = Utils.SameName(crafter, o.requester), reagents = {} }
    for id, q in pairs(rec.g) do s.reagents[#s.reagents + 1] = Reagent(crafter, id, q * crafts) end
    table.sort(s.reagents, function(a, b) return a.name < b.name end)
    return s
end

-- An order an alt took on: { crafter, left = units still to craft, ready = units craftable from its reagents now,
-- reagents = { ... need for what's left ... } } or nil.
function Cr:Status(o)
    if not o or o.done or not o.craftBy then return nil end
    local rec = self:Recipe(o.craftBy, o.itemID)
    if not rec then return nil end
    local h = CF.Inventory:Holdings(o.itemID)[o.craftBy]
    local made = h and (h.mail + h.bagsFree + h.bankFree) or 0
    local left = math.max(0, CF.Orders:Remaining(o) - made)
    local crafts = math.ceil(left / rec.y)
    local st = { order = o, crafter = o.craftBy, left = left, ready = ReadyCrafts(o.craftBy, rec) * rec.y,
                 reagents = {} }
    for id, q in pairs(rec.g) do st.reagents[#st.reagents + 1] = Reagent(o.craftBy, id, q * crafts) end
    table.sort(st.reagents, function(a, b) return a.name < b.name end)
    return st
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

-- "Ruined Leather Scraps 90 / 300" (crafter's reagents against what's left to craft)
function Cr:ProgressText(st)
    local parts = {}
    for _, r in ipairs(st.reagents) do
        parts[#parts + 1] = string.format("%s %d / %d", r.name, math.min(r.have + r.ordered, r.need), r.need)
    end
    return table.concat(parts, ", ")
end

-- Order the reagents instead. The requester crafts: reagents ordered for it, the item's order lowered by the
-- shortfall (a stock rule then counts crafts). An alt crafts: reagents ordered for the alt, the item's order stays
-- open (the alt sends what it made, Fill as usual) and is marked o.craftBy.
function Cr:Apply(o)
    local s = self:Suggest(o)
    if not s then return false end
    local placed = {}
    for _, r in ipairs(s.reagents) do
        if r.add > 0 then
            local ro = CF.Orders:Add(r, r.add, false, s.crafter)
            if ro then
                ro.makes = o.itemID
                if not s.self then ro.makesFor = o.requester end
            end
            placed[#placed + 1] = string.format("%s ×%d", r.name, r.add)
        end
    end
    local skipped = self:SkippedText(s.reagents)
    local what = #placed > 0 and table.concat(placed, ", ")
        or (skipped and L["CRAFT_APPLIED_NONE"] or L["CRAFT_APPLIED_HELD"])
    if s.self then
        if o.auto then
            local rule = CF.Stock:Rules(o.requester)[o.itemID]
            if rule then rule.craft = true end
        end
        CF.Orders:Shrink(o, s.short)
        CF:Print(L["CRAFT_APPLIED"], o.name, s.short, o.requester, what)
    else
        o.craftBy = s.crafter
        CF.Orders:Touch()
        CF:Print(L["CRAFT_APPLIED_ALT"], o.name, s.short, o.requester, s.crafter, s.crafter, what)
    end
    if skipped then CF:Print(L["REAGENTS_SKIPPED"], skipped) end
    return true
end

-- At the crafter's login: what it was asked to craft for others.
function Cr:Remind()
    if not CF.me then return 0 end
    local n = 0
    for _, o in ipairs(CF.Orders:Open()) do
        if o.craftBy and Utils.SameName(o.craftBy, CF.me) then
            local st = self:Status(o)
            if st then
                n = n + 1
                if st.left > 0 then
                    CF:Print(L["CRAFT_REMIND"], o.name, st.left, o.requester, math.min(st.ready, st.left),
                        self:ProgressText(st))
                else
                    CF:Print(L["CRAFT_REMIND_SEND"], o.name, o.requester)
                end
            end
        end
    end
    return n
end

-- Units of an item `name` could craft from what it holds, has coming and has ordered (minimum stock, rule.craft).
-- Unticked reagents don't limit it: the player gets those (else the rule would order the item again right away).
-- A recipe with nothing but unticked reagents counts what's really there.
function Cr:Craftable(name, itemID)
    local rec = self:Recipe(name, itemID)
    if not rec then return 0 end
    local crafts, all
    for id, q in pairs(rec.g) do
        local n = math.floor((CF.Stock:Have(name, id) + OpenRemaining(name, id)) / q)
        all = all and math.min(all, n) or n
        if not self:Skipped(id) then crafts = crafts and math.min(crafts, n) or n end
    end
    return (crafts or all or 0) * rec.y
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
    C_Timer.After(5, function() Cr:Remind() end)
    local f = CreateFrame("Frame", "CF_CraftsEvents")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }) do
        pcall(f.RegisterEvent, f, e)
    end
    f:SetScript("OnEvent", ScanSoon)
end
