-- v0.8.0: minimum stock (rule from a snapshot view → automatic order that grows / shrinks with the stock, waits for
-- the bank to be seen, mail on its way counts so a filled order isn't placed again), the expiry alert at login, and
-- Order reagents on the profession window (only what's missing; the checklist, remembered ticks, Shift-click).
local H = require("helpers")

local KAELEN, CULTER = "Kaelen Cloudshaper", "Culter Vault"
local DAY = 86400

local function Setup(s, me, opts)
    H.Install(s, opts)
    s.units.player.name, s.units.player.surname = me:match("^(%S+) (%S+)$")
    s.env.CourierForeverDB = opts.db
end

local function Said(w, text)
    for _, line in ipairs(w.output) do
        if tostring(line):find(text, 1, true) then return true end
    end
    return false
end

local function AddBags(w, id, n)
    local bag = w.mailbox.bags[0]
    for slot = 1, bag.size do
        if not bag[slot] then
            bag[slot] = { id = id, count = n }
            break
        end
    end
    w:Fire("BAG_UPDATE_DELAYED")
    w:Advance(3)
end

local function DropBags(w, id, n)
    local bag = w.mailbox.bags[0]
    for slot = bag.size, 1, -1 do
        local st = bag[slot]
        if st and st.id == id and st.count == n then
            bag[slot] = nil
            break
        end
    end
    w:Fire("BAG_UPDATE_DELAYED")
    w:Advance(3)
end

return function(_, t)
    local now = os.time()
    local db = {
        characters = { Realm = { [KAELEN] = { faction = "Alliance" }, [CULTER] = { faction = "Alliance" } } },
        snapshots = { Realm = {
            [CULTER] = { at = now, shown = 1, total = 1, skipped = 0,
                groups = { { id = H.SILK, name = "Silk Cloth", e = { { c = 40, x = now + 20 * DAY } } } } },
            [KAELEN] = { at = now, shown = 1, total = 1, skipped = 0,
                groups = { { id = H.SILK, name = "Silk Cloth", e = { { c = 5, x = now + 2.5 * DAY } } } } },
        } },
    }

    ---------------------------------------------------------------- Kaelen: a rule from Culter's snapshot
    local w = t.fresh(function(s)
        Setup(s, KAELEN, { db = db, bagItems = { { H.SILK, 5 } },
            bank = { [6] = { size = 48, items = { { H.SILK, 10 } } } } })
    end)
    local CF = w.env.CourierForever
    w:Advance(5)
    t.ok(Said(w, "Mail expiring within 3 days"), "expiry alert at login")
    t.ok(Said(w, "Silk Cloth ×5 (2d)"), "names the item and days left")
    w:Slash("/courier")
    CF.Window.viewChar = CULTER
    CF.Window:Refresh()
    H.Row(w, H.SILK).check:Click()
    CF.Window.orderSel[H.SILK] = 40
    CF.Window:Refresh()
    local stockBtn = w.env.CourierForeverStock
    t.ok(stockBtn:IsShown() and stockBtn:IsEnabled(), "Keep in stock button")
    stockBtn:Click()
    w:Advance(1)
    t.eq(CF.Stock:Rules(KAELEN)[H.SILK].qty, 40, "rule: keep 40 on Kaelen")
    t.eq(#CF.Orders:Open(), 0, "bank not seen yet: no order (it may hold plenty)")
    t.eq(CF.Window.tab, "orders", "Orders tab after setting a rule")
    local r1 = w.env.CourierForeverOrderRow1
    t.ok(r1.forText:GetText():find("keep on"), "row 1 is the rule")
    t.ok(r1.held:GetText():find("opens the bank once"), "rule waits for the bank: " .. r1.held:GetText())

    H.OpenBank(w)
    w:Advance(3)
    local o = CF.Orders:Open()[1]
    t.ok(o and o.qty == 20 and o.auto, "bank seen (10) + bags 5 + mail 5 = 20: auto order for 20")
    t.ok(Said(w, "Silk Cloth ×20 (has 20 of 40)"), "chat says what was ordered")
    t.eq(r1.progress:GetText(), "20 / 40", "rule row: stock / minimum")
    t.ok(w.env.CourierForeverOrderRow2.forText:GetText():find("%(stock%)"), "the order is marked (stock)")

    AddBags(w, H.SILK, 10)
    t.eq(CF.Orders:Open()[1].qty, 10, "10 more in the bags: the order shrinks to 10")
    DropBags(w, H.SILK, 10)
    t.eq(CF.Orders:Open()[1].qty, 20, "gone again: back to 20")
    t.ok(CF.Orders:Open()[1].auto, "still auto")
    H.CloseBank(w)

    ---------------------------------------------------------------- Culter fills it
    local saved = w.env.CourierForeverDB
    w = t.fresh(function(s)
        Setup(s, CULTER, { db = saved, mails = { { days = 20, items = { { H.SILK, 20 } } } } })
    end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverOrderStrip1Fill:Click()
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#CF.Orders:Open(), 0, "order filled")
    t.eq(CF.Stock:Transit(KAELEN, H.SILK), 20, "20 on their way to Kaelen")

    ---------------------------------------------------------------- Kaelen again: the mail on its way counts
    saved = w.env.CourierForeverDB
    saved.inventory.Realm[CULTER].bags[H.FADE] = 7
    saved.items[H.FADE] = { n = "Fadeleaf" }
    w = t.fresh(function(s)
        Setup(s, KAELEN, { db = saved, bagItems = { { H.SILK, 5 } }, mails = {
            { days = 2.5, items = { { H.SILK, 5 } } }, { days = 30, items = { { H.SILK, 20 } } } } })
        -- Order reagents: a fake profession window (Bolt of Silk Cloth: 4 silk + 1 fadeleaf for the test)
        local pf = s:CreateFrame("Frame", "ProfessionsFrame")
        pf.CraftingPage = s:CreateFrame("Frame", nil, pf)
        pf.CraftingPage.SchematicForm = s:CreateFrame("Frame", nil, pf.CraftingPage)
        pf.CraftingPage.SchematicForm.GetRecipeInfo = function() return { recipeID = s.recipe or 3839 } end
        pf.CraftingPage.SchematicForm.Init = function() end
        pf.CraftingPage.CreateMultipleInputBox = { GetValue = function() return 0 end } -- 0: no reagents in bags
        s.env.ProfessionsFrame = pf
        s.env.C_TradeSkillUI = { GetRecipeSchematic = function(id)
            if id == 2 then
                return { name = "Fade Potion", reagentSlotSchematics = {
                    { required = true, reagentType = 1, quantityRequired = 2, reagents = { { itemID = H.FADE } } },
                    { required = true, reagentType = 1, quantityRequired = 1, reagents = { { itemID = H.TIN } } },
                } }
            end
            if id ~= 3839 then return nil end
            return { name = "Bolt of Silk Cloth", reagentSlotSchematics = {
                { required = true, reagentType = 1, quantityRequired = 4, reagents = { { itemID = H.SILK } } },
                { required = true, reagentType = 1, quantityRequired = 1, reagents = { { itemID = H.FADE } } },
                { required = false, reagentType = 0, quantityRequired = 1, reagents = { { itemID = H.TIN } } },
            } }
        end }
    end)
    CF = w.env.CourierForever
    w:Advance(5)
    t.ok(Said(w, "is complete"), "Kaelen hears the order is complete")
    t.eq(#CF.Orders:Open(), 0, "no new order: 5 bags + 10 bank + 5 mail + 20 on the way = 40")
    H.OpenMailbox(w)
    w:Advance(3)
    t.eq(CF.Stock:Transit(KAELEN, H.SILK), 0, "mailbox read: on-the-way cleared (the snapshot has it)")
    t.eq(#CF.Orders:Open(), 0, "still no order (mail 25 now)")
    H.CloseMailbox(w)

    -- An order topped up by hand stops being auto, so the rule never shrinks it
    CF.Stock:Rules(KAELEN)[H.SILK].qty = 50
    CF.Stock:Check()
    t.ok(CF.Orders:Open()[1].qty == 10 and CF.Orders:Open()[1].auto, "minimum 50: auto order for 10")
    CF.Orders:Add({ itemID = H.SILK, name = "Silk Cloth" }, 5)
    t.ok(not CF.Orders:Open()[1].auto, "topped up by hand: no longer auto")
    CF.Stock:Rules(KAELEN)[H.SILK].qty = 40
    CF.Stock:Check()
    t.eq(CF.Orders:Open()[1].qty, 15, "minimum back to 40: the hand-made order keeps its 15")

    -- Removing the rule from the Orders tab keeps the order
    w:Slash("/courier")
    CF.Window:SelectTab("orders")
    t.eq(w.env.CourierForeverOrderRow1.progress:GetText(), "40 / 40", "rule row: 40 / 40")
    w.env.CourierForeverOrderRow1Cancel:Click()
    t.eq(#CF.Stock:List(), 1, "× on a rule asks first")
    t.ok(H.AcceptPopup(w):find("Stop keeping Silk Cloth ×40 in stock"), "confirmation names the rule")
    t.eq(#CF.Stock:List(), 0, "rule removed")
    t.eq(#CF.Orders:Open(), 1, "its order stays")

    ---------------------------------------------------------------- Order reagents
    local btn = w.env.CourierForeverReagents
    t.ok(btn ~= nil, "Order reagents button on the profession window")
    local count = w.env.CourierForeverReagentsCount
    t.eq(count:GetText(), "1", "own craft count, 1 by default (Blizzard's box says 0)")
    count:SetText("15")
    local function Orders()
        local by = {}
        for _, x in ipairs(CF.Orders:Open()) do by[x.itemID] = x end
        return by[H.SILK], by[H.FADE], by[H.TIN]
    end
    -- the checklist (v0.12.0)
    local list, go = w.env.CourierForeverReagentsPanel, w.env.CourierForeverReagentsOrder
    t.ok(not list:IsShown(), "checklist closed at first")
    btn:Click()
    local rr1, rr2 = w.env.CourierForeverReagentRow1, w.env.CourierForeverReagentRow2
    t.ok(list:IsShown() and #CF.Orders:Open() == 1, "click opens the checklist, orders nothing yet")
    t.eq(list.head:GetText(), "Bolt of Silk Cloth ×15", "recipe and crafts")
    t.ok(rr1.state:GetText() == "order 5" and rr1.count:GetText() == "55 / 60", "silk: order 5, 55 / 60")
    t.eq(rr1.held:GetText(), "No other character has it", "Culter sent all its silk")
    t.eq(rr2.held:GetText(), CULTER .. " 7", "who holds fadeleaf")
    t.eq(go:GetLabel(), "Order ticked (2)", "both ticked by default")
    local function Crafts(n) -- the client fires OnTextChanged on SetText, the simulator doesn't
        count:SetText(n)
        for _, fn in ipairs(count._hooks.OnTextChanged) do fn(count) end
    end
    Crafts("10")
    t.eq(rr1.state:GetText(), "enough", "10 crafts: 40 silk on hand")
    Crafts("13")
    t.eq(rr1.state:GetText(), "ordered", "13 crafts: 52 silk with the open order")
    t.ok(not rr1.check:IsShown(), "covered reagent: no tick to choose")
    rr1:Click()
    t.ok(not CF.Crafts:Skipped(H.SILK), "clicking a covered row changes nothing")
    Crafts("15")
    rr2.check:Click()
    t.ok(CF.Crafts:Skipped(H.FADE) and rr2.state:GetText() == "not ordered", "fadeleaf unticked")
    t.ok(not rr2.check:GetChecked() and rr1.check:GetChecked(), "ticks follow")
    t.eq(go:GetLabel(), "Order ticked (1)", "one left")
    rr1:Click()
    t.ok(not go:IsEnabled(), "nothing ticked: Order is off")
    rr1:Click()
    t.ok(go:IsEnabled() and rr1.check:GetChecked(), "a click on the row ticks it again")
    -- another recipe: the list follows, fadeleaf stays unticked there
    w.recipe = 2
    w.env.ProfessionsFrame.CraftingPage.SchematicForm:Init()
    t.eq(list.head:GetText(), "Fade Potion ×15", "list follows the selected recipe")
    t.eq(rr1.state:GetText(), "not ordered", "fadeleaf remembered in another recipe")
    t.eq(rr2.state:GetText(), "order 15", "tin ticked")
    w.recipe = nil
    w.env.ProfessionsFrame.CraftingPage.SchematicForm:Init()
    go:Click()
    local silk, fade = Orders()
    t.ok(not list:IsShown(), "ordering closes the list")
    t.ok(silk and silk.qty == 20 and not fade, "only silk ordered (+5)")
    t.ok(Said(w, "Not ordered (unticked): Fadeleaf ×15"), "chat says what to get yourself")
    w.shift = true
    btn:Click()
    t.ok(not list:IsShown() and #CF.Orders:Open() == 1, "Shift-click: no list, unticked stays out")
    t.ok(not Said(w, "You already have (or ordered)"), "fadeleaf is missing: not 'already have'")
    CF.Crafts:SetSkipped(H.FADE, false)
    btn:Click()
    w.shift = false
    silk, fade = Orders()
    -- 15 crafts: silk 60 - have 40 - already ordered 15 = 5 more; fadeleaf 15; the optional tin isn't ordered
    t.ok(silk and silk.qty == 20, "silk: 15 + 5 missing = 20, got " .. tostring(silk and silk.qty))
    t.ok(fade and fade.qty == 15, "fadeleaf: 15")
    t.eq(#CF.Orders:Open(), 2, "optional reagent not ordered")
    t.ok(Said(w, "Reagents for 15× Bolt of Silk Cloth ordered"), "chat confirms")
    btn:Click()
    t.ok(not list:IsShown(), "nothing missing: no list")
    t.ok(Said(w, "You already have (or ordered)"), "second click: nothing more to order")
    t.eq(#CF.Orders:Open(), 2, "no duplicate orders")

    ---------------------------------------------------------------- /courier expiry
    w:Slash("/courier expiry off")
    t.eq(CF.db.expiryAlert, false, "alert off")
    w:Slash("/courier expiry")
    t.ok(Said(w, "Silk Cloth ×5"), "/courier expiry lists it on demand")
    t.eq(#w.violations, 0, "no violations")
end
