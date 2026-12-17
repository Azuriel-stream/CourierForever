-- The send engine end to end against the fake mailbox.
local H = require("helpers")

local function Tick(row)
    row.check:Click()
end

return function(_, t)
    ---------------------------------------------------------------- partial amount + two item types
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { "Caelia Dawnstriker" } },
            mails = {
                { days = 30, items = { { H.SILK, 20 }, { H.TIN, 20 } } },
                { days = 5, items = { { H.SILK, 20 } } },
                { days = 12, items = { { H.SILK, 20 }, { H.TIN, 7 } } },
            },
        })
    end)
    local CF = w.env.CourierForever
    local m = w.mailbox
    H.OpenMailbox(w)
    local win = H.Win(w)
    local send = w.env.CourierForeverSend

    t.ok(not send:IsEnabled(), "Send disabled with nothing ticked")
    Tick(H.Row(w, H.SILK))
    Tick(H.Row(w, H.TIN))
    CF.Window.selected[H.SILK] = 30          -- typed amount: 30 of 60
    CF.Window:Refresh()
    t.ok(not send:IsEnabled(), "Send disabled without a recipient")
    t.ok(win.summary:GetText():find("Pick or type a recipient"), "summary says why")

    w.env.CourierForeverTo:SetText("Banky Vault")
    CF.Window:Refresh()
    t.ok(not send:IsEnabled() and win.summary:GetText():find("this character"), "can't mail yourself")

    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    CF.Window:Refresh()
    local plan = CF.Window.plan
    t.eq(plan.stacks, 4, "plan: 2 silk stacks + 2 tin stacks")
    t.eq(plan.attach, 4, "plan: 30 silk = 2 attachments, 27 tin = 2")
    t.eq(plan.mails, 1, "plan: one mail")
    t.eq(plan.postage, 120, "plan: postage 4 x 30")
    t.ok(send:IsEnabled(), "Send enabled")

    send:Click()
    t.ok(CF.Dispatcher.job ~= nil, "job started")
    t.ok(w.env.SendMailFrame:IsShown(), "switched to the Send Mail page")
    t.eq(send:GetLabel(), "Stop", "button turns into Stop")
    w:Advance(15)
    t.ok(CF.Dispatcher.job == nil, "job finished")
    t.eq(#m.sent, 1, "one mail sent")
    local mail = m.sent[1]
    t.eq(mail.to, "Caelia Dawnstriker", "to the full name")
    t.eq(mail.items[H.SILK], 30, "30 silk sent")
    t.eq(mail.items[H.TIN], 27, "all 27 tin sent")
    t.ok(mail.subject:find("^Courier: Silk Cloth ×30, Tin Ore ×27"), "subject lists the items: " .. mail.subject)
    t.eq(m.takes[1].mail, 2, "first take from the mail expiring soonest (5 days)")
    t.eq(H.BagCount(m, H.SILK), 10, "rest of the split stack stays in the bags")
    t.eq(H.InboxCount(m, H.SILK), 20, "one silk stack left in the mailbox")
    t.eq(H.BagCount(m, H.TIN), 0, "no tin left in the bags")
    t.eq(m.money, 100000 - 120, "postage paid")
    t.ok(w.env.InboxFrame:IsShown(), "back on the inbox page")
    t.ok(CF.Dispatcher.lastResult:find("Done") and CF.Dispatcher.lastResult:find("Silk Cloth ×10"),
        "result names the leftover: " .. tostring(CF.Dispatcher.lastResult))
    t.ok(next(CF.Window.selected) == nil, "selection cleared")
    t.eq(CF.Roster:LastRecipient(), "Caelia Dawnstriker", "last recipient remembered")

    ---------------------------------------------------------------- more than 12 stacks → 2 mails
    local mails = {}
    for i = 1, 15 do mails[i] = { days = 30 - i, items = { { H.BOX, 1 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails, slots = 16 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Typed Friend")
    Tick(H.Row(w, H.BOX))
    t.eq(CF.Window.plan.mails, 2, "15 lockboxes plan 2 mails")
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#m.sent, 2, "two mails sent")
    t.eq(m.sent[1].stacks, 12, "first mail full: 12 attachments")
    t.eq(m.sent[2].stacks, 3, "second mail: 3")
    t.eq(#m.mails, 0, "mailbox emptied")
    t.eq(m.maxUsed, 12, "never more than one mail's worth (12 stacks) in the bags at a time")
    t.ok(w.env.CourierForeverDB.recipients.Realm["Typed Friend"], "typed recipient remembered after the send")

    ---------------------------------------------------------------- small bags: rounds limited by free slots
    mails = {}
    for i = 1, 6 do mails[i] = { items = { { H.SILK, 20 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails, slots = 2 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    t.ok(w.env.CourierForeverSend:IsEnabled(), "2 free slots are enough to start")
    w.env.CourierForeverSend:Click()
    w:Advance(60)
    local total = 0
    for _, s in ipairs(m.sent) do total = total + (s.items[H.SILK] or 0) end
    t.eq(total, 120, "all 120 silk mailed through 2 bag slots")
    t.eq(#m.sent, 3, "3 mails of 2 stacks each")

    ---------------------------------------------------------------- guards
    w = t.fresh(function(s)
        H.Install(s, { mails = { { items = { { H.SILK, 20 } } } }, slots = 1, bagItems = { { H.TIN, 5 } }, money = 10 })
    end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    t.ok(H.Win(w).summary:GetText():find("free bag space"), "full bags block Send")
    t.ok(not w.env.CourierForeverSend:IsEnabled(), "Send disabled: bags")
    w.mailbox.bags[0].size = 3
    CF.Window:Refresh()
    t.ok(H.Win(w).summary:GetText():find("gold for postage"), "no gold blocks Send")
    t.ok(not w.env.CourierForeverSend:IsEnabled(), "Send disabled: gold")
    w.mailbox.money = 1000
    w.mailbox.attach[1] = { st = { id = H.TIN, count = 5 }, count = 5 }
    CF.Window:Refresh()
    t.ok(H.Win(w).summary:GetText():find("already has attachments"), "existing attachments block Send")
    w.mailbox.attach = {}
    CF.Window:Refresh()
    t.ok(w.env.CourierForeverSend:IsEnabled(), "Send enabled once fixed")

    ---------------------------------------------------------------- mailbox closed mid-job: stop, clean up
    w.env.CourierForeverSend:Click()
    w:Advance(0.5)
    t.ok(CF.Dispatcher.job ~= nil, "job running")
    H.CloseMailbox(w)
    t.ok(CF.Dispatcher.job == nil, "job stopped when the mailbox closed")
    t.ok(CF.Dispatcher.lastResult:find("mailbox was closed"), "stop reason")

    ---------------------------------------------------------------- server refuses the take
    w = t.fresh(function(s) H.Install(s, { mails = { { items = { { H.SILK, 20 } } } }, takeFails = true }) end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w:Advance(10)
    t.ok(CF.Dispatcher.job == nil, "job stopped after a refused take")
    t.ok(CF.Dispatcher.lastResult:find("Inventory is full"), "the game's message is shown: "
        .. tostring(CF.Dispatcher.lastResult))
    t.eq(#w.mailbox.sent, 0, "nothing sent")

    ---------------------------------------------------------------- many small single-item mails (in-game v0.2.0 stop)
    -- Each take empties its mail; the client deletes it a moment later and renumbers the rest.
    mails = {}
    for i = 1, 14 do mails[#mails + 1] = { days = 20 - i, items = { { H.TIN, 2 + (i % 4) } } } end
    for i = 1, 6 do mails[#mails + 1] = { days = 15 - i, items = { { H.BOX, 1 } } } end
    mails[#mails + 1] = { days = 1, items = { { H.TIN, 5 }, { H.TIN, 5 }, { H.TIN, 5 } } } -- 3 stacks in one mail
    w = t.fresh(function(s) H.Install(s, { mails = mails }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.TIN))
    Tick(H.Row(w, H.BOX))
    local tinTotal = CF.Inbox.byID[H.TIN].count
    w.env.CourierForeverSend:Click()
    w:Advance(120)
    t.ok(CF.Dispatcher.job == nil and CF.Dispatcher.lastResult:find("Done"), "small mails: done: "
        .. tostring(CF.Dispatcher.lastResult))
    local wasted = 0
    for _, k in ipairs(m.takes) do if not k.id then wasted = wasted + 1 end end
    t.eq(wasted, 0, "no take aimed at a stack that was already gone")
    t.eq(#m.takes, 23, "one take per stack")
    local sentTin, sentBox = 0, 0
    for _, s in ipairs(m.sent) do sentTin, sentBox = sentTin + (s.items[H.TIN] or 0), sentBox + (s.items[H.BOX] or 0) end
    t.eq(sentTin, tinTotal, "all tin mailed")
    t.eq(sentBox, 6, "all lockboxes mailed")
    t.eq(#m.mails, 0, "mailbox emptied")
    t.ok(#w.env.CourierForeverDB.lastTrace > 20, "the send is logged step by step")
    w:Slash("/courier log")

    ---------------------------------------------------------------- a take the server drops: read again, take again
    w = t.fresh(function(s) H.Install(s, { mails = { { items = { { H.SILK, 20 } } } }, ignoreTakes = 1 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#m.sent, 1, "sent after one retry")
    t.eq(#m.takes, 2, "took twice (first request dropped)")

    w = t.fresh(function(s) H.Install(s, { mails = { { items = { { H.SILK, 20 } } } }, ignoreTakes = 9 }) end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w:Advance(60)
    t.ok(CF.Dispatcher.lastResult:find("didn't arrive") and CF.Dispatcher.lastResult:find("mail 1, slot 1"),
        "gives up after the retries, naming mail and slot: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.takes, 3, "1 take + 2 retries")

    ---------------------------------------------------------------- the server hands over an item nobody ticked
    w = t.fresh(function(s)
        H.Install(s, { misroute = true, mails = { { items = { { H.SILK, 20 } } }, { items = { { H.FADE, 7 } } } } })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    w.itemNames[H.FADE] = "Fadeleaf"
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w:Advance(20)
    t.ok(CF.Dispatcher.job == nil and CF.Dispatcher.lastResult:find("Fadeleaf ×7 by mistake"),
        "stops and names the wrong item: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.sent, 0, "nothing sent")

    ---------------------------------------------------------------- gold spent after the start: checked per mail
    w = t.fresh(function(s) H.Install(s, { mails = { { items = { { H.SILK, 20 } } } }, money = 100 }) end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w.mailbox.money = 10
    w:Advance(10)
    t.eq(#w.mailbox.sent, 0, "no mail without postage")
    t.ok(CF.Dispatcher.lastResult and CF.Dispatcher.lastResult:find("not enough gold"), "stops: not enough gold")
    t.ok(next(w.mailbox.attach) == nil, "attachments taken off")
    t.eq(H.BagCount(w.mailbox, H.SILK), 20, "the taken silk stays in the bags")

    ---------------------------------------------------------------- Stop button
    mails = {}
    for i = 1, 4 do mails[i] = { items = { { H.SILK, 20 } } } end
    w = t.fresh(function(s) H.Install(s, { mails = mails }) end)
    CF = w.env.CourierForever
    H.OpenMailbox(w)
    w.env.CourierForeverTo:SetText("Caelia Dawnstriker")
    Tick(H.Row(w, H.SILK))
    w.env.CourierForeverSend:Click()
    w:Advance(1.5)
    w.env.CourierForeverSend:Click()
    t.ok(CF.Dispatcher.job == nil, "Stop ends the job")
    t.ok(next(w.mailbox.attach) == nil, "attachments taken off again")
    t.eq(#w.violations, 0, "no violations")

    ---------------------------------------------------------------- an item in both mails [in-game 2026-12-17]
    -- 11 lockboxes + Tin 45 (3 stacks): mail 1 holds the boxes + one full Tin stack, so Tin 25 is taken for mail 2
    -- while mail 1's 20 Tin may still sit in the bags. Counting the bags then read "nothing arrived" (20 → 20) and
    -- the job stopped with "no longer in the mailbox".
    local function TwoMails(extra)
        local list = {}
        for i = 1, 11 do list[i] = { items = { { H.BOX, 1 } } } end
        list[12] = { items = { { H.TIN, 20 } } }
        list[13] = { items = { { H.TIN, 20 } } }
        list[14] = { items = { { H.TIN, 5 } } }
        local opts = { mails = list, slots = 16 }
        for k, v in pairs(extra or {}) do opts[k] = v end
        local ww = t.fresh(function(s) H.Install(s, opts) end)
        H.OpenMailbox(ww)
        ww.env.CourierForeverTo:SetText("Caelia Dawnstriker")
        Tick(H.Row(ww, H.BOX))
        Tick(H.Row(ww, H.TIN))
        ww.env.CourierForeverSend:Click()
        ww:Advance(40)
        return ww, ww.env.CourierForever, ww.mailbox
    end
    w, CF, m = TwoMails()
    t.ok(CF.Dispatcher.job == nil, "two-mail job finished")
    t.ok(CF.Dispatcher.lastResult:find("Done"), "done, not stopped: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.sent, 2, "two mails")
    t.eq(m.sent[1].items[H.TIN], 20, "mail 1: one full Tin stack fills the last slot")
    t.eq(m.sent[2].items[H.TIN], 25, "mail 2: the Tin taken after mail 1 went")
    t.eq(H.InboxCount(m, H.TIN) + H.BagCount(m, H.TIN), 0, "no tin left behind")
    local waited = false
    for _, line in ipairs(CF.db.lastTrace) do
        if line:find("sent stacks left the bags") then waited = true end
    end
    t.ok(waited, "waited for the sent stacks to leave the bags")

    w, CF, m = TwoMails({ sentStuck = true })
    t.ok(CF.Dispatcher.job == nil, "stuck job ended")
    t.ok(CF.Dispatcher.lastResult:find("didn't leave the bags"),
        "stops when the sent stacks never leave: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.sent, 1, "no second mail when the bags can't be trusted")
    t.eq(#w.violations, 0, "no violations")
end
