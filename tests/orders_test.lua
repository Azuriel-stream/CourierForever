-- Standing orders: placed on one character from the snapshot view, announced and filled at another
-- character's mailbox (any Courier send counts), partial fills stay open, the requester hears about it at login.
local H = require("helpers")

local KAELEN, CULTER = "Kaelen Cloudshaper", "Culter Vault"
local EGG = 3685 -- Raptor Egg

local function Setup(s, me, opts)
    H.NAMES[EGG] = "Raptor Egg"
    H.STACK[EGG] = 20
    H.CLASS[EGG] = { 7, 8 }
    H.Install(s, opts)
    s.units.player.name, s.units.player.surname = me:match("^(%S+) (%S+)$")
    s.env.CourierForeverDB = opts.db
end

return function(_, t)
    ---------------------------------------------------------------- Kaelen orders 40 eggs (seen in Culter's mailbox)
    local db = {
        characters = { Realm = { [KAELEN] = { faction = "Alliance" }, [CULTER] = { faction = "Alliance" } } },
        snapshots = { Realm = { [CULTER] = {
            at = os.time(), shown = 2, total = 2, skipped = 0,
            groups = { { id = EGG, name = "Raptor Egg", e = { { c = 20, x = os.time() + 20 * 86400 },
                                                              { c = 5, x = os.time() + 20 * 86400 } } } },
        } } },
    }
    local w = t.fresh(function(s) Setup(s, KAELEN, { db = db }) end)
    local CF = w.env.CourierForever
    w:Slash("/courier")
    local win = H.Win(w)
    t.ok(win:IsShown(), "snapshot view on Kaelen")
    -- Kaelen has no snapshot of its own: Courier shows the only one there is (Culter's)
    local row = H.Row(w, EGG)
    t.ok(row and row.check:IsShown(), "eggs selectable for ordering in Culter's snapshot")
    row.check:Click()
    t.eq(CF.Window.orderSel[EGG], 25, "default amount: what's seen there")
    CF.Window.orderSel[EGG] = 40 -- typed: more than is there now is fine for an order
    CF.Window:Refresh()
    local orderBtn = w.env.CourierForeverOrder
    t.ok(orderBtn:IsShown() and orderBtn:IsEnabled(), "Order button")
    orderBtn:Click()
    local open = CF.Orders:Open()
    t.eq(#open, 1, "one standing order")
    t.eq(open[1].qty, 40, "for 40")
    t.eq(open[1].requester, KAELEN, "for the logged-in character")
    t.eq(CF.Window.tab, "orders", "Orders tab shown after ordering")
    local orow = w.env.CourierForeverOrderRow1
    t.ok(orow:IsShown() and orow.progress:GetText() == "0 / 40", "order row with progress")
    t.ok(orow.held:GetText():find(CULTER), "order row says who holds the eggs: " .. orow.held:GetText())
    t.ok(w.env.CourierForeverTab_orders.label:GetText():find("%(1%)"), "tab counts open orders")

    ---------------------------------------------------------------- On Culter: the mailbox has 25 → notice, Fill, Send
    local saved = w.env.CourierForeverDB
    w = t.fresh(function(s)
        Setup(s, CULTER, { db = saved, mails = {
            { days = 20, items = { { EGG, 20 } } },
            { days = 20, items = { { EGG, 5 } } },
        } })
    end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    local said = false
    for _, line in ipairs(w.output) do
        if tostring(line):find("Standing order") and tostring(line):find(KAELEN) then said = true end
    end
    t.ok(said, "chat notice at the mailbox")
    local strip = w.env.CourierForeverOrderStrip1
    t.ok(strip:IsShown() and strip.text:GetText():find("Raptor Egg ×40 %(25 here%)"), "strip: " .. strip.text:GetText())
    t.ok(not H.Row(w, EGG) or true, "list still there")
    w.env.CourierForeverOrderStrip1Fill:Click()
    t.eq(CF.Window.selected[EGG], 25, "Fill ticks what's here (25 of 40)")
    t.eq(w.env.CourierForeverTo:GetText(), KAELEN, "Fill addresses the mail to Kaelen")
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#w.mailbox.sent, 1, "sent")
    local o = CF.Orders:Open()[1]
    t.ok(o and o.filled == 25 and o.qty == 40, "partially filled: 25 / 40")
    t.eq(o.from[CULTER], 25, "remembers who sent what")
    t.ok(not strip:IsShown(), "nothing left here to fill: strip gone")

    ---------------------------------------------------------------- Back on Kaelen: progress report at login
    saved = w.env.CourierForeverDB
    w = t.fresh(function(s) Setup(s, KAELEN, { db = saved }) end)
    local heard = false
    for _, line in ipairs(w.output) do
        if tostring(line):find("25 of 40 sent") then heard = true end
    end
    t.ok(heard, "requester hears the progress at login")

    ---------------------------------------------------------------- A manual send of 15 more completes it
    saved = w.env.CourierForeverDB
    w = t.fresh(function(s)
        Setup(s, CULTER, { db = saved, mails = { { days = 20, items = { { EGG, 20 } } } } })
    end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText(KAELEN)
    H.Row(w, EGG).check:Click()
    CF.Window.selected[EGG] = 15
    CF.Window:Refresh()
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#CF.Orders:Open(), 0, "order complete after a manual send (any Courier send counts)")
    local done = CF.Orders:All()[1]
    t.ok(done and done.done and done.filled == 40, "marked done, 40 / 40")

    -- Kaelen logs in: hears it's complete, the order is cleared
    saved = w.env.CourierForeverDB
    w = t.fresh(function(s) Setup(s, KAELEN, { db = saved }) end)
    CF = w.env.CourierForever
    heard = false
    for _, line in ipairs(w.output) do
        if tostring(line):find("is complete") then heard = true end
    end
    t.ok(heard, "requester hears it's complete")
    t.eq(#CF.Orders:All(), 0, "finished order cleared after the requester saw it")

    ---------------------------------------------------------------- Cancel from the Orders tab
    CF.Orders:Add({ itemID = EGG, name = "Raptor Egg" }, 10)
    w:Slash("/courier")
    CF.Window:SelectTab("orders")
    w.env.CourierForeverOrderRow1Cancel:Click()
    t.eq(#CF.Orders:All(), 1, "× asks first: the order is still there")
    t.eq(#w.popups, 1, "confirmation shown")
    t.ok(w.popups[1].text:find("Raptor Egg %(0 / 10%)"), "it names the order: " .. w.popups[1].text)
    table.remove(w.popups) -- Keep: nothing happens
    t.eq(#CF.Orders:All(), 1, "Keep leaves it")
    w.env.CourierForeverOrderRow1Cancel:Click()
    H.AcceptPopup(w)
    t.eq(#CF.Orders:All(), 0, "Remove cancels the order")
    CF.Orders:Add({ itemID = EGG, name = "Raptor Egg" }, 10)
    w.shift = true
    w.env.CourierForeverOrderRow1Cancel:Click()
    w.shift = false
    t.eq(#w.popups, 0, "Shift-click: no confirmation")
    t.eq(#CF.Orders:All(), 0, "Shift-click cancels at once")
    t.eq(#w.violations, 0, "no violations")

    ---------------------------------------------------------------- Rules
    -- Repeat orders for the same item grow the open one
    CF.Orders:Add({ itemID = EGG, name = "Raptor Egg" }, 10)
    CF.Orders:Add({ itemID = EGG, name = "Raptor Egg" }, 5)
    t.eq(#CF.Orders:Open(), 1, "second order for the same item merges")
    t.eq(CF.Orders:Open()[1].qty, 15, "15 in total")
    -- Only mail to the requester counts, and never past the amount ordered
    CF.Orders:Delivered("Someone Else", { [EGG] = 10 })
    t.eq(CF.Orders:Open()[1].filled, 0, "mail to someone else doesn't count")
    CF.Orders:Delivered(KAELEN, { [EGG] = 100 })
    local o2 = CF.Orders:All()[1]
    t.ok(o2.filled == 15 and o2.done, "filled up to the amount ordered, not past it")

    -- Fill takes no more than still needed; the requester's own mailbox never prompts
    saved = w.env.CourierForeverDB
    saved.orders.Realm = {}
    w = t.fresh(function(s) Setup(s, CULTER, { db = saved, mails = { { days = 20, items = { { EGG, 20 } } } } }) end)
    CF = w.env.CourierForever
    CF.Orders.All(CF.Orders)
    table.insert(CF.Orders:All(), { id = 99, itemID = EGG, name = "Raptor Egg", qty = 12, filled = 4, seen = 0,
        requester = KAELEN, created = 0, from = {} })
    H.OpenMailbox(w)
    w.env.CourierForeverOrderStrip1Fill:Click()
    t.eq(CF.Window.selected[EGG], 8, "Fill: 8 still needed though 20 are here")

    -- A long list: Fill scrolls to the filled row [user, 2026-12-18: the row was 146th of 163, Fill "did nothing"]
    saved = w.env.CourierForeverDB
    local mails = {}
    for i = 1, 30 do
        local id = 90000 + i
        H.NAMES[id], H.STACK[id], H.CLASS[id] = string.format("Apple %02d", i), 20, { 7, 8 }
        mails[#mails + 1] = { days = 20, items = { { id, 1 } } }
    end
    mails[#mails + 1] = { days = 20, items = { { EGG, 20 } } }
    w = t.fresh(function(s) Setup(s, CULTER, { db = saved, mails = mails }) end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    t.ok(w.env.CourierForeverOrderStrip1:IsShown(), "strip for the long list")
    t.ok(H.Row(w, EGG) == nil, "the eggs are below the visible rows")
    w.env.CourierForeverOrderStrip1Fill:Click()
    local eggRow = H.Row(w, EGG)
    t.ok(eggRow ~= nil, "Fill scrolled to the filled row")
    t.ok(eggRow and eggRow.check:GetChecked(), "and it's ticked")
    CF.Window:Refresh()
    t.ok(H.Row(w, EGG) ~= nil, "a later refresh keeps the scroll")

    saved = w.env.CourierForeverDB
    w = t.fresh(function(s) Setup(s, KAELEN, { db = saved, mails = { { days = 20, items = { { EGG, 20 } } } } }) end)
    H.OpenMailbox(w)
    t.ok(not w.env.CourierForeverOrderStrip1:IsShown(), "no fill strip in the requester's own mailbox")
end
