-- Whole-stack packing across mails [user, 2026-12-17]: a two-mail send attached 3 of 4 Long Tail Feathers, 6 of 67
-- Red Wolf Meat, 2 of 5 Soft Bushy Tail and 2 of 30 Wicked Claw to mail 1 and the rest to mail 2: 4 extra
-- attachments (1s 20c). Each mail is now planned in whole stacks: an item goes in whole if its stacks fit, else only
-- full stacks, so no item gets a partial stack in two mails and postage = the plan's estimate.
local H = require("helpers")

local CAELIA = "Caelia Dawnstriker"

return function(_, t)
    local mails = {}
    for i = 1, 9 do mails[i] = { items = { { H.BOX, 1 } } } end
    mails[10] = { items = { { H.FEATHER, 1 } } }                     -- + 3 in the bags = 4 (1 stack of 10)
    mails[11] = { items = { { H.SILK, 20 } } }                       -- + 6 in the bags = 46 (3 stacks of 20)
    mails[12] = { items = { { H.SILK, 20 } } }
    mails[13] = { items = { { H.CLAW, 5 }, { H.CLAW, 5 }, { H.CLAW, 3 } } } -- + 2 in the bags = 15 (3 stacks of 5)
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } }, mails = mails, slots = 16,
            bagItems = { { H.FEATHER, 3 }, { H.SILK, 6 }, { H.CLAW, 2 } },
        })
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    for _, id in ipairs({ H.BOX, H.FEATHER, H.SILK, H.CLAW }) do H.Row(w, id).check:Click() end
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    local plan = CF.Window.plan
    t.eq(plan.attach, 16, "plan: 9 boxes + 1 feather + 3 silk + 3 claw stacks")
    t.eq(plan.mails, 2, "plan: 2 mails")
    t.ok(plan.problem == nil, "plan has no problem: " .. tostring(plan.problem))
    w.env.CourierForeverSend:Click()
    w:Advance(60)

    t.ok(CF.Dispatcher.job == nil, "job finished")
    t.ok(CF.Dispatcher.lastResult:find("Done"), "done: " .. tostring(CF.Dispatcher.lastResult))
    t.eq(#m.sent, 2, "two mails")
    t.eq(m.sent[1].stacks + m.sent[2].stacks, plan.attach, "attachments sent = the plan's estimate")
    t.eq(m.sent[1].stacks, 12, "mail 1 is full")
    t.eq(m.sent[1].items[H.FEATHER], 4, "all 4 feathers in mail 1 (the 4th taken and merged, not left for mail 2)")
    t.eq(m.sent[2].items[H.FEATHER], nil, "no feather in mail 2")
    t.eq(m.sent[1].items[H.SILK], 40, "mail 1: silk as 2 full stacks only")
    t.eq(m.sent[2].items[H.SILK], 6, "mail 2: the silk's one partial stack")
    t.eq(m.sent[1].items[H.CLAW], nil, "claws didn't fit whole: none in mail 1")
    t.eq(m.sent[2].items[H.CLAW], 15, "mail 2: all 15 claws as 3 full stacks")
    for _, id in ipairs({ H.BOX, H.FEATHER, H.SILK, H.CLAW }) do
        t.eq(H.InboxCount(m, id) + H.BagCount(m, id), 0, H.NAMES[id] .. ": nothing left behind")
    end
    local planned = 0
    for _, line in ipairs(CF.db.lastTrace) do
        if line:find("mail %d gets:") then planned = planned + 1 end
    end
    t.eq(planned, 2, "/courier log shows each mail's plan")
    t.eq(#w.violations, 0, "no violations")
end
