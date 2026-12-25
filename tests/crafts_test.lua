-- v0.9.0 crafting chains: recipes saved from the profession window (learned item recipes only, not a linked one),
-- an order nobody can fill whose requester can craft it gets a Craft suggestion (shortfall, yield rounding, who
-- holds the reagents), applying it orders the reagents for the requester and lowers the order; a stock rule then
-- counts what can be crafted from incoming reagents instead of ordering the item again.
local H = require("helpers")

local CAELIA, CULTER, KAELEN, ZAN = "Caelia Dawnstriker", "Culter Vault", "Kaelen Cloudshaper", "Zan Flameblood"
local ORE, BAR, COPPER, BRONZE = 2771, 3576, 2840, 2841 -- Tin Ore, Tin Bar, Copper Bar, Bronze Bar
local LEATHER, SCRAPS = 2318, 2934 -- Light Leather, Ruined Leather Scraps
-- v0.10.0: saved recipes of two alts (Kaelen also smelts tin: the requester still comes first)
local LW = { [LEATHER] = { id = 2881, n = "Light Leather", y = 1, g = { [SCRAPS] = 3 } } }
local function AltCrafts()
    return { Realm = {
        [KAELEN] = { [165] = { name = "Leatherworking", r = { [LEATHER] = LW[LEATHER] } },
                     [186] = { name = "Mining", r = { [BAR] = { id = 3304, n = "Smelt Tin", y = 1, g = { [ORE] = 1 } } } } },
        [ZAN] = { [165] = { name = "Leatherworking", r = { [LEATHER] = LW[LEATHER] } } },
    } }
end

local function Said(w, text)
    local n = 0
    for _, line in ipairs(w.output) do
        if tostring(line):find(text, 1, true) then n = n + 1 end
    end
    return n
end

local function FakeProfessions(s, state)
    local recipes = {
        [101] = { info = { recipeID = 101, name = "Smelt Tin", learned = true },
                  s = { outputItemID = BAR, quantityMin = 1, reagentSlotSchematics = {
                      { required = true, quantityRequired = 1, reagents = { { itemID = ORE } } } } } },
        [102] = { info = { recipeID = 102, name = "Smelt Bronze", learned = true },
                  s = { outputItemID = BRONZE, quantityMin = 2, reagentSlotSchematics = {
                      { required = true, quantityRequired = 1, reagents = { { itemID = COPPER } } },
                      { required = true, quantityRequired = 1, reagents = { { itemID = BAR } } } } } },
        [103] = { info = { recipeID = 103, name = "Smelt Gold", learned = false },
                  s = { outputItemID = 3577, quantityMin = 1, reagentSlotSchematics = {
                      { required = true, quantityRequired = 1, reagents = { { itemID = 776 } } } } } },
        [104] = { info = { recipeID = 104, name = "Enchant Something", learned = true },
                  s = { quantityMin = 1, reagentSlotSchematics = {} } }, -- no item made
    }
    s.env.C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        IsTradeSkillLinked = function() return state.linked end,
        GetBaseProfessionInfo = function() return { professionID = 186, professionName = "Mining" } end,
        GetAllRecipeIDs = function() return { 101, 102, 103, 104 } end,
        GetRecipeInfo = function(id) return recipes[id] and recipes[id].info end,
        GetRecipeSchematic = function(id) return recipes[id] and recipes[id].s end,
    }
end

return function(_, t)
    for id, n in pairs({ [BAR] = "Tin Bar", [COPPER] = "Copper Bar", [BRONZE] = "Bronze Bar", [LEATHER] = "Light Leather",
                         [SCRAPS] = "Ruined Leather Scraps" }) do
        H.NAMES[id], H.STACK[id], H.CLASS[id] = n, 100, { 7, 7 }
    end
    local now = os.time()
    local state = { linked = false }
    local db = {
        characters = { Realm = { [CAELIA] = { faction = "Alliance" }, [CULTER] = { faction = "Alliance" },
                                 [KAELEN] = { faction = "Alliance" }, [ZAN] = { faction = "Alliance" } } },
        crafts = AltCrafts(),
        snapshots = { Realm = { [CULTER] = { at = now, shown = 1, total = 1, skipped = 0,
            groups = { { id = ORE, name = "Tin Ore", e = { { c = 40, x = now + 20 * 86400 } } } } } } },
        items = { [ORE] = { n = "Tin Ore" }, [BAR] = { n = "Tin Bar" }, [COPPER] = { n = "Copper Bar" },
                  [BRONZE] = { n = "Bronze Bar" }, [LEATHER] = { n = "Light Leather" },
                  [SCRAPS] = { n = "Ruined Leather Scraps" } },
        inventory = { Realm = {
            [CULTER] = { bags = { [BAR] = 4, [SCRAPS] = 200 }, bagsAt = now },
            [KAELEN] = { bags = { [SCRAPS] = 90 }, bagsAt = now },
            [ZAN] = { bags = { [SCRAPS] = 9 }, bagsAt = now },
            [CAELIA] = { bags = {}, bagsAt = now, bank = {}, bankAt = now },
        } },
    }
    local w = t.fresh(function(s)
        H.Install(s, {})
        s.units.player.name, s.units.player.surname = "Caelia", "Dawnstriker"
        s.env.CourierForeverDB = db
        FakeProfessions(s, state)
    end)
    local CF = w.env.CourierForever

    ---------------------------------------------------------------- recipes saved
    state.linked = true
    w:Fire("TRADE_SKILL_LIST_UPDATE")
    w:Advance(2)
    t.eq(Said(w, "Recipes saved"), 0, "someone else's linked profession isn't saved")
    state.linked = false
    w:Fire("TRADE_SKILL_LIST_UPDATE")
    w:Advance(2)
    t.eq(Said(w, "Recipes saved for crafting suggestions: Mining, 2 item recipes"), 1, "learned item recipes saved")
    w:Fire("TRADE_SKILL_LIST_UPDATE")
    w:Advance(2)
    t.eq(Said(w, "Recipes saved"), 1, "unchanged: said once")
    t.ok(CF.Crafts:Recipe(CAELIA, BAR) ~= nil, "Caelia can smelt Tin Bar")
    t.ok(CF.Crafts:Recipe(CAELIA, 3577) == nil, "not a recipe she hasn't learned")

    ---------------------------------------------------------------- suggestion and Craft
    local bars = CF.Orders:Add({ itemID = BAR, name = "Tin Bar" }, 24)
    local sg = CF.Crafts:Suggest(bars)
    t.ok(sg ~= nil, "nobody can send enough bars: suggestion")
    t.eq(sg.short, 20, "short: 24 ordered - 4 Culter can send")
    t.eq(sg.reagents[1].need, 20, "Tin Ore ×20")
    t.eq(sg.reagents[1].holders, CULTER .. " 40", "who holds the ore")
    w:Slash("/courier")
    CF.Window:SelectTab("orders")
    local row = w.env.CourierForeverOrderRow1
    t.ok(w.env.CourierForeverOrderRow1Craft:IsShown(), "Craft button on the order")
    t.ok(row.held:GetText():find("Tin Ore ×20 %(Culter Vault 40%)"), "hint: " .. row.held:GetText())
    w.env.CourierForeverOrderRow1Craft:Click()
    local open = CF.Orders:Open()
    local ore, bar
    for _, o in ipairs(open) do
        if o.itemID == ORE then ore = o end
        if o.itemID == BAR then bar = o end
    end
    t.ok(ore and ore.qty == 20 and ore.requester == CAELIA and ore.makes == BAR, "Tin Ore ×20 ordered for Caelia")
    t.ok(bar and bar.qty == 4, "bar order lowered to the 4 Culter can send")
    t.ok(CF.Crafts:Suggest(bar) == nil, "no suggestion left on it")
    t.eq(Said(w, "Tin Bar: 20 to be crafted by " .. CAELIA), 1, "chat says so")
    local oreRow
    for i = 1, 9 do
        local r = w.env["CourierForeverOrderRow" .. i]
        if r.order and r.order.itemID == ORE then oreRow = r end
    end
    t.ok(oreRow and oreRow.forText:GetText():find("to make Tin Bar"), "ore order says what it's for")

    ---------------------------------------------------------------- yield rounding, no suggestion cases
    local bronze = CF.Orders:Add({ itemID = BRONZE, name = "Bronze Bar" }, 5)
    sg = CF.Crafts:Suggest(bronze)
    t.ok(sg and sg.crafts == 3 and sg.makes == 6, "2 per craft: 5 → 3 crafts")
    local need = {}
    for _, r in ipairs(sg.reagents) do need[r.itemID] = r end
    t.eq(need[COPPER].add, 3, "copper 3")
    t.eq(need[BAR].need, 3, "tin bar 3 needed")
    t.eq(need[BAR].add, 0, "tin bars: already ordered (4 open)")
    -- v0.12.0: an unticked reagent isn't ordered by Craft either, and chat names it
    CF.Crafts:SetSkipped(COPPER, true)
    CF.Crafts:Apply(bronze)
    local copper
    for _, o in ipairs(CF.Orders:Open()) do if o.itemID == COPPER then copper = o end end
    t.ok(copper == nil, "copper unticked: not ordered")
    t.eq(Said(w, "Reagents ordered: none."), 1, "chat: none ordered, not 'already held'")
    t.eq(Said(w, "Not ordered (unticked): Copper Bar ×3"), 1, "chat names the unticked reagent")
    t.eq(CF.Crafts:Craftable(CAELIA, BRONZE), 8, "a stock rule counts from the 4 tin bars, not the missing copper")
    CF.Crafts:SetSkipped(BAR, true)
    t.eq(CF.Crafts:Craftable(CAELIA, BRONZE), 0, "everything unticked: only what's really there")
    CF.Crafts:SetSkipped(COPPER, false)
    CF.Crafts:SetSkipped(BAR, false)
    CF.Orders:Cancel(bronze.id)
    CF.Orders:Cancel(bar.id)
    local few = CF.Orders:Add({ itemID = BAR, name = "Tin Bar" }, 3)
    t.ok(CF.Crafts:Suggest(few) == nil, "Culter can send 3: no suggestion")
    CF.Orders:Cancel(few.id)
    local theirs = CF.Orders:Add({ itemID = COPPER, name = "Copper Bar" }, 20, false, KAELEN)
    t.ok(CF.Crafts:Suggest(theirs) == nil, "nobody can make Copper Bar: no suggestion")
    CF.Orders:Cancel(theirs.id)
    CF.Orders:Cancel(ore.id)

    ---------------------------------------------------------------- minimum stock + Craft
    CF.Stock:Set({ itemID = BAR, name = "Tin Bar" }, 20)
    w:Advance(1)
    bar = CF.Orders:Open()[1]
    t.ok(bar and bar.auto and bar.qty == 20, "keep 20 bars: auto order 20")
    CF.Crafts:Apply(bar)
    t.ok(CF.Stock:Rules(CAELIA)[BAR].craft, "the rule now counts crafts")
    t.eq(bar.qty, 4, "auto order lowered to 4")
    CF.Stock:Check()
    t.eq(bar.qty, 4, "rule doesn't grow it back: 16 bars can be smelted from the ore ordered")

    ---------------------------------------------------------------- v0.10.0: an alt crafts
    CF.Orders:Cancel(bar.id)
    CF.Stock:Remove(CAELIA, BAR)
    for _, o in ipairs(CF.Orders:All()) do CF.Orders:Cancel(o.id) end
    local lea = CF.Orders:Add({ itemID = LEATHER, name = "Light Leather" }, 100)
    local s2 = CF.Crafts:Suggest(lea)
    t.ok(s2 and s2.crafter == KAELEN and not s2.self, "Caelia can't, Kaelen (scraps for 30) beats Zan (3)")
    t.eq(s2.reagents[1].need, 300, "scraps 300")
    t.eq(s2.reagents[1].add, 210, "minus Kaelen's 90")
    t.eq(s2.reagents[1].holders, CULTER .. " 200, " .. ZAN .. " 9", "who else holds scraps")
    CF.Window:Refresh()
    row = w.env.CourierForeverOrderRow1
    t.ok(row.held:GetText():find(KAELEN .. " can make them"), "hint names Kaelen: " .. row.held:GetText())
    w.env.CourierForeverOrderRow1Craft:Click()
    local scraps
    for _, o in ipairs(CF.Orders:Open()) do if o.itemID == SCRAPS then scraps = o end end
    t.ok(scraps and scraps.requester == KAELEN and scraps.qty == 210 and scraps.makesFor == CAELIA,
        "scraps ×210 ordered for Kaelen, to make leather for Caelia")
    t.ok(lea.qty == 100 and not lea.done and lea.craftBy == KAELEN, "the leather order stays open, Kaelen crafts")
    t.ok(CF.Crafts:Suggest(lea) == nil, "no second suggestion")
    t.eq(Said(w, "Light Leather: 100 for " .. CAELIA .. " to be crafted by " .. KAELEN), 1, "chat says so")
    CF.Window:Refresh()
    local leaRow, scrapRow
    for i = 1, 9 do
        local r = w.env["CourierForeverOrderRow" .. i]
        if r.order and r.order.itemID == LEATHER then leaRow = r end
        if r.order and r.order.itemID == SCRAPS then scrapRow = r end
    end
    t.ok(leaRow.held:GetText():find(KAELEN .. " crafts them %(100 left%)"), "status: " .. leaRow.held:GetText())
    t.ok(not w.env[leaRow:GetName() .. "Craft"]:IsShown(), "no Craft button any more")
    t.ok(scrapRow.forText:GetText():find("to make Light Leather for " .. CAELIA), "scraps row: " .. scrapRow.forText:GetText())
    t.eq(#w.violations, 0, "no violations")

    ---------------------------------------------------------------- Kaelen's login: the reminder
    local saved = w.env.CourierForeverDB
    w = t.fresh(function(s)
        H.Install(s, { bagItems = { { SCRAPS, 90 } } })
        s.units.player.name, s.units.player.surname = "Kaelen", "Cloudshaper"
        s.env.CourierForeverDB = saved
    end)
    w:Advance(6)
    t.eq(Said(w, "Craft Light Leather ×100 for " .. CAELIA .. ": reagents on hand for 30"), 1, "reminder at login")
    -- the crafter's own Orders tab says what to do (Craft is only for placing the reagent orders)
    w:Slash("/courier")
    w.env.CourierForever.Window:SelectTab("orders")
    local mine
    for i = 1, 9 do
        local r = w.env["CourierForeverOrderRow" .. i]
        if r.order and r.order.itemID == LEATHER then mine = r end
    end
    t.ok(mine and mine.held:GetText():find("You craft these %(100 left; reagents on hand for 30%)"),
        "Kaelen's view: " .. tostring(mine and mine.held:GetText()))
    local sr
    for i = 1, 9 do
        local r = w.env["CourierForeverOrderRow" .. i]
        if r.order and r.order.itemID == SCRAPS then sr = r end
    end
    t.eq(sr.icon:GetTexture(), 1000 + SCRAPS, "reagent order has an icon (the name cache had none)")
    t.eq(#w.violations, 0, "no violations (Kaelen)")
end
