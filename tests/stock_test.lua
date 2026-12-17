-- v0.8.0: minimum stock (rule from a snapshot view → automatic order that grows / shrinks with the stock, waits for
-- the bank to be seen, mail on its way counts so a filled order isn't placed again), the expiry alert at login, and
-- Order reagents on the profession window (only what's missing).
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
    w = t.fresh(function(s)
        Setup(s, KAELEN, { db = saved, bagItems = { { H.SILK, 5 } }, mails = {
            { days = 2.5, items = { { H.SILK, 5 } } }, { days = 30, items = { { H.SILK, 20 } } } } })
        -- Order reagents: a fake profession window (Bolt of Silk Cloth: 4 silk + 1 fadeleaf for the test)
        local pf = s:CreateFrame("Frame", "ProfessionsFrame")
        pf.CraftingPage = s:CreateFrame("Frame", nil, pf)
        pf.CraftingPage.SchematicForm = s:CreateFrame("Frame", nil, pf.CraftingPage)
        pf.CraftingPage.SchematicForm.GetRecipeInfo = function() return { recipeID = 3839 } end
        pf.CraftingPage.CreateMultipleInputBox = { GetValue = function() return 0 end } -- 0: no reagents in bags
        s.env.ProfessionsFrame = pf
        s.env.C_TradeSkillUI = { GetRecipeSchematic = function(id)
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
    btn:Click()
    local silk, fade
    for _, x in ipairs(CF.Orders:Open()) do
        if x.itemID == H.SILK then silk = x end
        if x.itemID == H.FADE then fade = x end
    end
    -- 15 crafts: silk 60 - have 40 - already ordered 15 = 5 more; fadeleaf 15; the optional tin isn't ordered
    t.ok(silk and silk.qty == 20, "silk: 15 + 5 missing = 20, got " .. tostring(silk and silk.qty))
    t.ok(fade and fade.qty == 15, "fadeleaf: 15")
    t.eq(#CF.Orders:Open(), 2, "optional reagent not ordered")
    t.ok(Said(w, "Reagents for 15× Bolt of Silk Cloth ordered"), "chat confirms")
    btn:Click()
    t.ok(Said(w, "You already have (or ordered)"), "second click: nothing more to order")
    t.eq(#CF.Orders:Open(), 2, "no duplicate orders")

    ---------------------------------------------------------------- /courier expiry
    w:Slash("/courier expiry off")
    t.eq(CF.db.expiryAlert, false, "alert off")
    w:Slash("/courier expiry")
    t.ok(Said(w, "Silk Cloth ×5"), "/courier expiry lists it on demand")
    t.eq(#w.violations, 0, "no violations")
end
