-- v0.6.0 inventory: bags saved at login and on change, bank only while open (a closed bank never wipes it), offline
-- views with places, the place filter, item tooltip counts, gold per character, orders mentioning the bank.
local H = require("helpers")

local CAELIA, KAELEN = "Caelia Dawnstriker", "Kaelen Cloudshaper"

local function Lines(lines)
    local out = {}
    for _, l in ipairs(lines or {}) do
        for _, v in pairs(l) do if type(v) == "string" then out[#out + 1] = v end end
    end
    return table.concat(out, " | ")
end

return function(_, t)
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            money = 123456,
            bagItems = { { H.SILK, 20 }, { H.FADE, 3, true } },
            bank = { [6] = { size = 48, items = { { H.TIN, 40 }, { H.SILK, 5, true } } },
                     [7] = { size = 6, items = { { H.FADE, 7 } } } },
        })
        s.env.RAID_CLASS_COLORS = {}
        -- Caelia's bags and bank, seen earlier
        s.env.CourierForeverDB.inventory = { Realm = { [CAELIA] = {
            class = "MAGE", bags = { [H.TIN] = 4 }, bagsAt = os.time() - 3600,
            bank = { [H.SILK] = 30 }, bankAt = os.time() - 86400 * 2, money = 5000,
        } } }
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    local db = w.env.CourierForeverDB
    local me = db.inventory.Realm[H.ME]

    t.ok(me and me.bags[H.SILK] == 20 and me.bags[H.FADE] == 3, "bags saved at login")
    t.eq(me.bagsBound[H.FADE], 3, "soulbound units recorded")
    t.eq(me.money, 123456, "gold saved at login")
    t.ok(me.bank == nil, "no bank before it was opened")
    t.ok(db.items[H.SILK] and db.items[H.SILK].n == "Silk Cloth", "item names cached for offline views")

    ---------------------------------------------------------------- bank
    H.OpenBank(w)
    t.eq(me.bank and me.bank[H.TIN], 40, "bank saved while open (bag 6)")
    t.eq(me.bank[H.FADE], 7, "bank bag 7 too")
    t.eq(me.bankBound[H.SILK], 5, "bound bank units recorded")
    local bankAt = me.bankAt
    H.CloseBank(w)
    w:Fire("BAG_UPDATE_DELAYED")
    w:Fire("PLAYERBANKSLOTS_CHANGED", 1)
    t.eq(me.bank[H.TIN], 40, "closed bank (0 slots) doesn't wipe the snapshot")
    t.eq(me.bankAt, bankAt, "and keeps its time")
    -- The client may drop the contents before the close event arrives (the bank still "viewable"): never save that
    local canView = w.env.C_Bank.CanViewBank
    w.env.C_Bank.CanViewBank = function() return true end
    H.OpenBank(w)
    m.bankOpen = false
    w:Fire("BANKFRAME_CLOSED")
    t.eq(me.bank[H.TIN], 40, "contents gone before the close event: snapshot kept")
    w.env.C_Bank.CanViewBank = canView

    -- Bags change: saved again
    H.Place(H.TIN, 6)
    w:Fire("BAG_UPDATE_DELAYED")
    t.eq(me.bags[H.TIN], 6, "bag change saved")

    ---------------------------------------------------------------- logout reads empty bags and 0 gold
    -- [in-game 2026-12-18] every character's saved bags were empty and gold 0, saved at logout: never save then.
    do
        local slotsFn, itemFn, moneyFn = w.env.C_Container.GetContainerNumSlots,
            w.env.C_Container.GetContainerItemInfo, w.env.GetMoney
        local bagsAt, money = me.bagsAt, me.money
        w:Fire("PLAYER_LEAVING_WORLD")
        w.env.C_Container.GetContainerItemInfo = function() return nil end -- slots still there, items gone
        w.env.GetMoney = function() return 0 end
        w:Fire("BAG_UPDATE_DELAYED")
        w:Fire("PLAYER_MONEY")
        w:Fire("PLAYER_LOGOUT")
        t.eq(me.bags[H.SILK], 20, "logout: bags kept")
        t.eq(me.bagsAt, bagsAt, "logout: bag time kept")
        t.eq(me.money, money, "logout: gold kept")
        local probe = db.logoutProbe
        t.ok(probe and probe.who == H.ME and #probe == 4, "probe: leaving + 3 reads after it")
        t.ok(probe[1].ev == "PLAYER_LEAVING_WORLD" and probe[1].kinds > 0, "probe: bags still full when leaving")
        t.ok(probe[4].ev == "PLAYER_LOGOUT" and probe[4].kinds == 0 and probe[4].money == 0, "probe: the logout read")
        -- back in the world (a loading screen ends), but the bags show no slots yet: still nothing saved
        w.env.GetMoney = moneyFn
        w.env.C_Container.GetContainerNumSlots = function() return 0 end
        w:Fire("PLAYER_ENTERING_WORLD")
        t.eq(me.bags[H.SILK], 20, "bags with 0 slots: not saved")
        w.env.C_Container.GetContainerNumSlots, w.env.C_Container.GetContainerItemInfo = slotsFn, itemFn
        w:Fire("BAG_UPDATE_DELAYED")
        t.eq(me.bags[H.SILK], 20, "readable again: saved")
        t.ok(me.bagsAt >= bagsAt, "with a new time")
    end

    ---------------------------------------------------------------- offline view of this character
    w:Slash("/courier")
    local win = H.Win(w)
    t.ok(win:IsShown(), "offline view opens")
    -- no mailbox ever seen here, two characters known → All characters
    t.eq(CF.Window.viewChar, CF.Snapshot.ALL, "default: All characters (own mailbox never seen)")
    local tin = H.Row(w, H.TIN)
    t.eq(tin and tin.group.count, 50, "tin: own bags 6 + own bank 40 + Caelia's bags 4")
    t.ok(tin.where:GetText():find("bags") and tin.where:GetText():find("bank"), "row says where")
    local silk = H.Row(w, H.SILK).group
    t.eq(silk.places.bank, 35, "silk in banks: own 5 (bound) + Caelia's 30")
    t.eq(silk.held[CAELIA].bank, 30, "held: Caelia's bank")

    db.place = "bank"
    CF.Window:Refresh()
    t.eq(H.Row(w, H.TIN).group.shown, 40, "Bank filter: tin in banks only")
    t.eq(H.Row(w, H.TIN).count:GetText(), "×40", "row count follows the filter")
    db.place = "mail"
    CF.Window:Refresh()
    t.ok(not H.Row(w, H.TIN), "Mailbox filter: nothing (no mail seen)")
    db.place = "ALL"
    CF.Window:Refresh()

    -- Own character view
    CF.Window.viewChar = H.ME
    CF.Window:Refresh()
    t.eq(H.Row(w, H.TIN).group.count, 46, "own view: bags 6 + bank 40")
    t.ok(win.subtitle:GetText():find("bank seen just now"), "subtitle has the bank age: " .. win.subtitle:GetText())
    t.ok(win.subtitle:GetText():find("Mailbox not seen yet"), "mailbox never seen")
    CF.Window.viewChar = CAELIA
    CF.Window:Refresh()
    t.ok(win.subtitle:GetText():find("bank seen 2 days ago"), "Caelia's bank age")
    t.ok(H.Row(w, H.SILK).check:IsShown(), "Caelia's items can be ordered")
    w:Slash("/courier")

    ---------------------------------------------------------------- item tooltips
    local link = "|cffffffff|Hitem:" .. H.TIN .. "::::::::60:::::|h[Tin Ore]|h|r"
    local text = Lines(w:ShowItemTooltip(link))
    t.ok(text:find(H.ME) and text:find("bags 6 · bank 40"), "tooltip: own bags and bank: " .. text)
    t.ok(text:find(CAELIA) and text:find("bags 4"), "tooltip: Caelia's bags")
    t.ok(text:find("Total") and text:find("×50"), "tooltip: total")
    t.eq(#w:ShowItemTooltip("|cffffffff|Hitem:999::::::::60:::::|h[Nothing]|h|r"), 0, "unknown item: no lines")
    w:Slash("/courier tooltip off")
    t.eq(#w:ShowItemTooltip(link), 0, "tooltip counts off")
    w:Slash("/courier tooltip on")

    ---------------------------------------------------------------- gold
    w:Slash("/courier gold")
    local out = table.concat(w.output, "\n")
    t.ok(out:find("Gold on this realm %(2 characters%)"), "/courier gold lists both")
    local mm = w.env.CourierForever_MinimapButton
    mm.dragging = false -- unset frame fields read as truthy blackholes in wowsim
    mm:GetScript("OnEnter")(mm)
    t.ok(Lines(w.env.GameTooltip._lines):find(CAELIA), "minimap tooltip lists gold per character")

    ---------------------------------------------------------------- orders: bank holdings mentioned at the mailbox
    db.orders = { Realm = { {
        id = 1, itemID = H.TIN, name = "Tin Ore", qty = 30, filled = 0, seen = 0, requester = KAELEN,
        created = os.time(), from = {},
    }, {
        id = 2, itemID = H.FADE, name = "Fadeleaf", qty = 5, filled = 0, seen = 0, requester = KAELEN,
        created = os.time(), from = {},
    } } }
    H.OpenMailbox(w)
    local strip = w.env.CourierForeverOrderStrip1
    t.ok(strip:IsShown(), "strip for Kaelen")
    local st = strip.text:GetText()
    t.ok(st:find("Tin Ore ×30 %(6 here, 40 in your bank%)"), "tin: bags here + bank: " .. st)
    t.ok(st:find("Fadeleaf ×5 %(7 in your bank: fetch it first%)"), "fadeleaf only in the bank (bound bag ones skipped)")
    t.ok(w.env.CourierForeverOrderStrip1Fill:IsEnabled(), "Fill: tin can go now")
    w.env.CourierForeverOrderStrip1Fill:Click()
    t.eq(CF.Window.selected[H.TIN], 6, "Fill ticks what's here (bags)")
    t.ok(CF.Window.selected[H.FADE] == nil, "not the bank-only item")
    H.CloseMailbox(w)

    -- Only the bank holds it: mentioned, but nothing to Fill here
    db.orders.Realm[1].done = os.time()
    H.OpenMailbox(w)
    t.ok(strip:IsShown() and not strip.text:GetText():find("Tin"), "strip: only the bank-held order left")
    t.ok(not w.env.CourierForeverOrderStrip1Fill:IsEnabled(), "Fill off: fetch it from the bank first")
    H.CloseMailbox(w)

    -- Fetched 1 into the bags, back at the mailbox [in-game 2026-12-17: Aquamarine, "1 here, 9 in your bank"]
    H.Place(H.FADE, 1)
    H.OpenMailbox(w)
    t.ok(strip.text:GetText():find("Fadeleaf ×5 %(1 here, 7 in your bank%)"), "strip: 1 here now: "
        .. strip.text:GetText())
    t.ok(w.env.CourierForeverOrderStrip1Fill:IsEnabled(), "Fill on again")
    w.env.CourierForeverOrderStrip1Fill:Click()
    t.eq(CF.Window.selected[H.FADE], 1, "Fill ticks the 1 in the bags")
    t.eq(w.env.CourierForeverTo:GetText(), KAELEN, "Fill addresses the mail")
    t.ok(w.env.CourierForeverSend:IsEnabled(), "Send enabled: " .. tostring(CF.Window.plan and CF.Window.plan.problem))
    H.CloseMailbox(w)
    CF.Window.selected = {}
    db.orders.Realm[1].done = nil

    -- Orders tab: held by, by place
    w:Slash("/courier")
    CF.Window:SelectTab("orders")
    local held = w.env.CourierForeverOrderRow1.held:GetText()
    t.ok(held:find(H.ME) and held:find("bank 40"), "Held by lists the bank: " .. held)
    t.eq(#w.violations, 0, "no violations")
    t.eq(m.money, 123456, "nothing spent")
end
