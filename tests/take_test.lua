-- Take: ticked items (and mail gold) into this character's bags, no recipient, against the fake mailbox.
local H = require("helpers")

local function Tick(row)
    row.check:Click()
end

return function(_, t)
    ---------------------------------------------------------------- items, no recipient, closest whole stacks
    local w = t.fresh(function(s)
        H.Install(s, {
            mails = {
                { days = 30, items = { { H.SILK, 20 }, { H.TIN, 20 } } },
                { days = 5, items = { { H.SILK, 20 } } },
                { days = 12, items = { { H.SILK, 20 }, { H.TIN, 7 } } },
            },
        })
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    local win = H.Win(w)
    local take, send = w.env.CourierForeverTake, w.env.CourierForeverSend
    w.env.CourierForeverTo:SetText("")
    CF.Window:Refresh()

    t.ok(not take:IsEnabled(), "Take disabled with nothing ticked")
    Tick(H.Row(w, H.SILK))
    CF.Window.selected[H.SILK] = 30          -- 30 of 60, stacks of 20: two whole stacks
    CF.Window:Refresh()
    t.ok(take:IsEnabled(), "Take enabled without a recipient")
    t.ok(not send:IsEnabled(), "Send still needs a recipient")
    local plan = CF.Window.takePlan
    t.eq(plan.stacks, 2, "take plan: 2 stacks")
    t.eq(plan.extra, 10, "take plan: 10 more than asked")
    local text = win.summary:GetText()
    t.ok(text:find("Take 1 item") and text:find("10 more than asked"), "summary explains the extra: " .. text)
    t.ok(text:find("Pick or type a recipient"), "summary says Send needs a recipient")

    take:Click()
    t.ok(CF.Dispatcher.job ~= nil and CF.Dispatcher.job.kind == "take", "take job started")
    t.ok(not w.env.SendMailFrame:IsShown(), "stays on the inbox page")
    t.eq(take:GetLabel(), "Stop", "Take turns into Stop")
    t.ok(not send:IsEnabled(), "Send waits while taking")
    w:Advance(15)
    t.ok(CF.Dispatcher.job == nil, "take job finished")
    t.eq(H.BagCount(m, H.SILK), 40, "two silk stacks in the bags")
    t.eq(H.InboxCount(m, H.SILK), 20, "one silk stack left in the mail")
    t.eq(m.takes[1].mail, 2, "the stack expiring soonest first")
    t.eq(#m.sent, 0, "nothing mailed")
    t.ok(CF.Dispatcher.lastResult:find("Taken:") and CF.Dispatcher.lastResult:find("Silk Cloth ×40")
        and CF.Dispatcher.lastResult:find("Silk Cloth ×10 more"), "result: " .. tostring(CF.Dispatcher.lastResult))
    t.ok(next(CF.Window.selected) == nil, "selection cleared")

    ---------------------------------------------------------------- more than one mail's worth: no 12-stack rounds
    local mails = {}
    for i = 1, 15 do mails[i] = { days = 30 - i, items = { { H.BOX, 1 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails, slots = 16 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    Tick(H.Row(w, H.BOX))
    w.env.CourierForeverTake:Click()
    w:Advance(60)
    t.eq(H.BagCount(m, H.BOX), 15, "all 15 lockboxes taken in one go")
    t.eq(#m.mails, 0, "mailbox emptied")
    t.eq(#m.takes, 15, "one take per stack")

    ---------------------------------------------------------------- gold: own row, COD/GM excluded, mail deleted
    w = t.fresh(function(s)
        H.Install(s, {
            alts = { { "Caelia Dawnstriker" } },
            mails = {
                { money = 12345 },                                     -- auction sale: gold only
                { money = 500, items = { { H.SILK, 20 } } },
                { gm = true, money = 999 },
                { cod = 100, items = { { H.TIN, 5 } } },
            },
        })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    win = H.Win(w)
    local goldRow = H.Row(w, "gold")
    t.ok(goldRow ~= nil, "Gold row listed")
    t.eq(CF.Inbox.money, 12845, "gold counted without GM mail")
    t.eq(CF.Inbox.moneyMails, 2, "in 2 mails")
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(goldRow)
    t.ok(CF.Window.takeGold, "gold ticked")
    t.ok(not w.env.CourierForeverSend:IsEnabled(), "Send doesn't move gold")
    t.ok(w.env.CourierForeverTake:IsEnabled(), "Take enabled for gold alone")
    t.ok(win.summary:GetText():find("Gold:"), "summary shows the gold: " .. win.summary:GetText())
    local before = m.money
    w.env.CourierForeverTake:Click()
    w:Advance(20)
    t.ok(CF.Dispatcher.job == nil, "gold take finished")
    t.eq(m.money - before, 12845, "gold taken")
    t.eq(#m.moneyTakes, 2, "one take per mail with gold")
    t.eq(H.BagCount(m, H.SILK), 0, "items not ticked stay in the mail")
    t.eq(#m.mails, 3, "the gold-only mail was deleted, the others stay")
    t.eq(m.mails[2].money, 999, "GM mail gold untouched")
    t.ok(H.Row(w, "gold") == nil, "Gold row gone")
    t.ok(CF.Dispatcher.lastResult:find("Taken:"), "result: " .. tostring(CF.Dispatcher.lastResult))

    ---------------------------------------------------------------- All: gold + items in one Take
    w = t.fresh(function(s)
        H.Install(s, { mails = {
            { money = 300, items = { { H.SILK, 20 } } },
            { items = { { H.TIN, 20 } } },
            { money = 200 },
        } })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    before = m.money
    w.env.CourierForeverSelectAll:Click()
    t.ok(CF.Window.takeGold, "All ticks the Gold row too")
    w.env.CourierForeverTake:Click()
    w:Advance(30)
    t.eq(m.money - before, 500, "all gold taken")
    t.eq(H.BagCount(m, H.SILK) + H.BagCount(m, H.TIN), 40, "all items taken")
    t.eq(#m.mails, 0, "mailbox emptied")
    local wasted = 0
    for _, k in ipairs(m.takes) do if not k.id then wasted = wasted + 1 end end
    t.eq(wasted, 0, "no take aimed at a stale mail number")

    ---------------------------------------------------------------- bags fill up: stop with what was taken
    mails = {}
    for i = 1, 3 do mails[i] = { items = { { H.SILK, 20 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails, slots = 2 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    Tick(H.Row(w, H.SILK))
    t.ok(H.Win(w).summary:GetText():find("Only 2 free bag slot"), "warns about bag space")
    t.ok(w.env.CourierForeverTake:IsEnabled(), "bag space is a warning, not a blocker")
    w.env.CourierForeverTake:Click()
    w:Advance(30)
    t.ok(CF.Dispatcher.job == nil, "stopped")
    t.ok(CF.Dispatcher.lastResult:find("bags are full") and CF.Dispatcher.lastResult:find("Silk Cloth ×40"),
        "says the bags are full and what it took: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.takes, 2, "no take without room")

    ---------------------------------------------------------------- Stop
    mails = {}
    for i = 1, 4 do mails[i] = { items = { { H.SILK, 20 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    m.attach[1] = { st = { id = H.TIN, count = 5 }, count = 5 }  -- the player's own half-packed mail
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverTake:Click()
    w:Advance(1.5)
    w.env.CourierForeverTake:Click()
    t.ok(CF.Dispatcher.job == nil, "Stop ends the take")
    t.ok(CF.Dispatcher.lastResult:find("pressed Stop") and CF.Dispatcher.lastResult:find("Taken so far"),
        "stop result: " .. tostring(CF.Dispatcher.lastResult))
    t.ok(m.attach[1] ~= nil, "a take's Stop leaves the player's own attachments alone")
    t.eq(#w.violations, 0, "no violations")
end
