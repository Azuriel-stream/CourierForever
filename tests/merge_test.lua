-- v0.6.0 send engine: partial stacks merged before attaching, bags first (expiring mail before them),
-- soulbound stacks never sent, bag-only items, Take tidies up, place filter.
local H = require("helpers")

local CAELIA = "Caelia Dawnstriker"

local function Send(w, to)
    w.env.CourierForeverTo:SetText(to)
    w.env.CourierForever.Window:Refresh()
    w.env.CourierForeverSend:Click()
    w:Advance(30)
end

return function(_, t)
    ---------------------------------------------------------------- the user's example: 12/17/16/9 of a 20-stack item
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            mails = {
                { items = { { H.SILK, 12 } } }, { items = { { H.SILK, 17 } } },
                { items = { { H.SILK, 16 } } }, { items = { { H.SILK, 9 } } },
            },
        })
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    H.Row(w, H.SILK).check:Click()
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    t.eq(CF.Window.plan.attach, 3, "plan: 54 silk = 3 attachments")
    t.eq(CF.Window.plan.postage, 90, "plan: postage for 3")
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#m.sent, 1, "one mail")
    t.eq(m.sent[1].items[H.SILK], 54, "all 54 silk sent")
    t.eq(m.sent[1].stacks, 3, "3 attachments, not 4: stacks merged first")
    t.ok(#m.moves >= 1, "merge moves made: " .. #m.moves)
    t.eq(H.BagCount(m, H.SILK), 0, "nothing left in the bags")
    local merged = false
    for _, line in ipairs(w.env.CourierForeverDB.lastTrace) do
        if line:find("merge Silk Cloth") then merged = true end
    end
    t.ok(merged, "the trace shows the merges")

    ---------------------------------------------------------------- bags first; expiring mail before the bags
    w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            bagItems = { { H.SILK, 20 } },
            mails = {
                { days = 30, items = { { H.SILK, 20 } } },
                { days = 2, items = { { H.SILK, 5 } } },
            },
        })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    local row = H.Row(w, H.SILK)
    t.eq(row.group.count, 45, "live row: mail 25 + bags 20")
    t.ok(row.where:GetText():find("mail") and row.where:GetText():find("bags"), "row says where: "
        .. tostring(row.where:GetText()))
    row.check:Click()
    CF.Window.selected[H.SILK] = 20
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    local plan = CF.Window.plan
    t.eq(plan.fromMail[H.SILK], 5, "plan: the 5 expiring in the mail first")
    t.eq(plan.fromBags[H.SILK], 15, "plan: then 15 from the bags")
    t.ok(H.Win(w).summary:GetText():find("15 come from your bags"), "summary says so: "
        .. H.Win(w).summary:GetText())
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(#m.sent, 1, "one mail")
    t.eq(m.sent[1].items[H.SILK], 20, "20 silk sent")
    t.eq(#m.takes, 1, "only the expiring stack was taken")
    t.eq(H.InboxCount(m, H.SILK), 20, "the 30-day stack stays in the mailbox")
    t.eq(H.BagCount(m, H.SILK), 5, "5 of the bag stack stay")

    ---------------------------------------------------------------- soulbound stacks are never sent
    w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            bagItems = { { H.SILK, 10, true } },
            mails = { { items = { { H.SILK, 5 } } }, { items = { { H.SILK, 5 } } } },
        })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    t.eq(H.Row(w, H.SILK).group.count, 10, "bound bag stack not counted as sendable")
    H.Row(w, H.SILK).check:Click()
    Send(w, CAELIA)
    t.eq(m.sent[1] and m.sent[1].items[H.SILK], 10, "10 sent from the mail")
    t.eq(H.BagCount(m, H.SILK), 10, "the bound 10 stay")
    local bound = false
    for slot = 1, m.bags[0].size do
        local st = m.bags[0][slot]
        if st and st.id == H.SILK and st.bound and st.count == 10 then bound = true end
    end
    t.ok(bound, "it's the bound stack that stayed, untouched")

    ---------------------------------------------------------------- an item only in the bags
    w = t.fresh(function(s)
        H.Install(s, { alts = { { CAELIA } }, bagItems = { { H.TIN, 15 } }, mails = { { items = { { H.SILK, 5 } } } } })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    row = H.Row(w, H.TIN)
    t.ok(row and row.where:GetText() == "bags", "bag-only item listed at the mailbox")
    -- Place filter: Mailbox hides it, Bags shows only it
    w.env.CourierForeverDB.place = "mail"
    CF.Window:Refresh()
    t.ok(not H.Row(w, H.TIN) and H.Row(w, H.SILK), "Mailbox filter: only mail items")
    w.env.CourierForeverDB.place = "bags"
    CF.Window:Refresh()
    t.ok(H.Row(w, H.TIN) and not H.Row(w, H.SILK), "Bags filter: only bag items")
    w.env.CourierForeverDB.place = "bank"
    CF.Window:Refresh()
    t.ok(H.Row(w, H.TIN) and H.Row(w, H.SILK), "no bank at a mailbox: bank filter falls back to everything")
    w.env.CourierForeverDB.place = "ALL"
    CF.Window:Refresh()
    H.Row(w, H.TIN).check:Click()
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    t.eq(CF.Window.plan.needSlots, 0, "sending from the bags needs no free slot")
    t.eq(CF.Window.takePlan.count, 0, "Take ignores what's already in the bags")
    Send(w, CAELIA)
    t.eq(#m.takes, 0, "nothing taken from the mail")
    t.eq(m.sent[1] and m.sent[1].items[H.TIN], 15, "15 tin sent from the bags")

    ---------------------------------------------------------------- part of a bag stack (user: 1 of 7, all 7 went)
    -- The client attaches the whole stack a split came from: Courier splits into a free slot first.
    w = t.fresh(function(s)
        H.Install(s, { alts = { { CAELIA } }, bagItems = { { H.TIN, 7 } }, slots = 4 })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    H.Row(w, H.TIN).check:Click()
    CF.Window.selected[H.TIN] = 1
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    t.eq(CF.Window.plan.needSlots, 1, "plan: one free slot to split into")
    w.env.CourierForeverSend:Click()
    w:Advance(30)
    t.eq(m.sent[1] and m.sent[1].items[H.TIN], 1, "exactly 1 sent")
    t.eq(H.BagCount(m, H.TIN), 6, "6 stay in the bags")
    local split = false
    for _, line in ipairs(w.env.CourierForeverDB.lastTrace) do
        if line:find("split Tin Ore x1") then split = true end
    end
    t.ok(split, "the trace shows the split into a free slot")

    -- No free slot to split into: Send is refused up front
    w = t.fresh(function(s)
        H.Install(s, { alts = { { CAELIA } }, bagItems = { { H.TIN, 7 } }, slots = 1 })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    H.Row(w, H.TIN).check:Click()
    CF.Window.selected[H.TIN] = 1
    w.env.CourierForeverTo:SetText(CAELIA)
    CF.Window:Refresh()
    t.ok(not w.env.CourierForeverSend:IsEnabled(), "Send off: no slot to split into")
    t.ok(H.Win(w).summary:GetText():find("free slot"), "summary says why: " .. H.Win(w).summary:GetText())
    CF.Window.selected[H.TIN] = 7
    CF.Window:Refresh()
    t.ok(w.env.CourierForeverSend:IsEnabled(), "the whole stack needs no free slot")

    ---------------------------------------------------------------- Take merges what it took
    w = t.fresh(function(s)
        H.Install(s, { mails = { { items = { { H.SILK, 12 } } }, { items = { { H.SILK, 17 } } } } })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    H.Row(w, H.SILK).check:Click()
    w.env.CourierForeverTake:Click()
    w:Advance(20)
    t.ok(CF.Dispatcher.job == nil, "take finished")
    t.eq(H.BagCount(m, H.SILK), 29, "29 taken")
    local st = H.Stacks(m, H.SILK)
    t.ok(#st == 2 and st[1] == 9 and st[2] == 20, "merged into 20 + 9: " .. table.concat(st, ","))

    ---------------------------------------------------------------- a merge that doesn't take: carry on unmerged
    w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            mails = { { items = { { H.SILK, 12 } } }, { items = { { H.SILK, 17 } } }, { items = { { H.SILK, 9 } } } },
        })
    end)
    CF, m = w.env.CourierForever, w.mailbox
    local pick = w.env.C_Container.PickupContainerItem
    w.env.C_Container.PickupContainerItem = function(b, slot) -- the client ignores drops onto a stack
        if w.env.CursorHasItem() then return end
        return pick(b, slot)
    end
    H.OpenMailbox(w)
    H.Row(w, H.SILK).check:Click()
    Send(w, CAELIA)
    t.eq(m.sent[1] and m.sent[1].items[H.SILK], 38, "all 38 sent anyway")
    t.eq(m.sent[1] and m.sent[1].stacks, 3, "unmerged: 3 attachments")
    local gaveUp = false
    for _, line in ipairs(w.env.CourierForeverDB.lastTrace) do
        if line:find("merging stopped") then gaveUp = true end
    end
    t.ok(gaveUp, "the trace says merging stopped for it")
    t.ok(not w.env.CursorHasItem(), "nothing left on the cursor")
    t.eq(#w.violations, 0, "no violations")
end
