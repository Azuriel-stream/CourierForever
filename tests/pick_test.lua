-- Which mail stacks Courier takes (Dispatcher.PickStacks) and the window's expiry/scroll/close behaviour.
local H = require("helpers")

local function E(count, days) return { count = count, days = days } end
local function Sum(list)
    local n = 0
    for _, e in ipairs(list) do n = n + e.count end
    return n
end

return function(_, t)
    local w = t.fresh(function(s) H.Install(s, {}) end)
    local Pick = w.env.CourierForever.Dispatcher.PickStacks

    -- Exact amount from the fewest stacks (fewer attachments = less postage), even if those expire later
    local list, sum = Pick({ E(20, 5), E(20, 6), E(20, 7), E(25, 23), E(35, 24) }, 60)
    t.eq(sum, 60, "exact 60")
    t.eq(#list, 2, "25 + 35: two stacks beat three 20s")

    -- No exact match: least left over
    list, sum = Pick({ E(20, 10), E(20, 11), E(20, 12) }, 30)
    t.eq(sum, 40, "30 of 20-stacks: take 40, 10 stay in the bags")

    -- Equal choices: the sooner-expiring mail
    list = Pick({ E(20, 25), E(20, 9), E(20, 15) }, 20)
    t.eq(list[1].days, 9, "one of three equal stacks: the soonest expiring")

    -- The user's example: 5 recent mails make 60 (25 days), one mail with 3 stacks expiring in 3 days
    list, sum = Pick({ E(12, 25), E(12, 25), E(12, 25), E(12, 25), E(12, 25), E(20, 3), E(20, 3), E(20, 3) }, 60)
    t.eq(sum, 60, "60 exactly")
    local soon = 0
    for _, e in ipairs(list) do if e.days == 3 then soon = soon + 1 end end
    t.eq(soon, 3, "the 3 stacks expiring in 3 days are the ones sent")

    -- Expiring stacks win even when other stacks would need fewer attachments
    list, sum = Pick({ E(15, 2), E(15, 2), E(15, 2), E(15, 2), E(20, 25), E(20, 25), E(20, 25) }, 60)
    t.eq(sum, 60, "60 exactly")
    t.eq(#list, 4, "the four expiring 15s, not three fresh 20s")

    -- Expiring stacks always go first, the rest is matched exactly
    list, sum = Pick({ E(15, 1.5), E(20, 30), E(20, 30), E(25, 30), E(45, 30) }, 60)
    t.eq(sum, 60, "15 expiring + 45")
    t.eq(list[1].days, 1.5, "expiring stack taken first")
    t.eq(#list, 2, "two stacks")

    -- Not enough: everything
    list, sum = Pick({ E(5, 10), E(7, 10) }, 60)
    t.eq(sum, 12, "all there is")
    t.eq(#list, 2, "both stacks")

    -- Big request stays fast and right (soonest-first fallback above the DP limit is still enough)
    local big = {}
    for i = 1, 300 do big[i] = E(20, 30 - i % 7) end
    list, sum = Pick(big, 3000)
    t.ok(sum >= 3000 and Sum(list) == sum, "large request covered")

    ---------------------------------------------------------------- window: expiring items stand out
    w = t.fresh(function(s)
        local mails = {}
        for i = 1, 18 do mails[i] = { days = 20, items = { { 5000 + i, 1 } } } end
        mails[#mails + 1] = { days = 2.6, items = { { H.SILK, 15 } } }
        mails[#mails + 1] = { days = 20, items = { { H.SILK, 20 } } }
        H.NAMES[H.SILK] = "Silk Cloth"
        for i = 1, 18 do H.NAMES[5000 + i] = string.format("Zz Item %02d", i) H.STACK[5000 + i] = 20 end
        H.Install(s, { mails = mails, total = 140 })
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    H.OpenMailbox(w)
    local win = H.Win(w)
    local silk = H.Row(w, H.SILK)
    t.ok(silk.marker:IsShown() and silk.days:IsShown(), "expiring row is marked red")
    t.eq(silk.days:GetText(), "15 in 2d", "row says how many expire and when")
    t.ok(win.info:GetText():find("1 item%(s%) expiring"), "info line counts expiring items: " .. win.info:GetText())
    t.ok(win.info:GetText():find("20 of 140 mails loaded, more in 42s"), "countdown to the next mail fetch")
    w.env.CourierForeverDB.category = "EXPIRING"
    CF.Window:Refresh()
    t.ok(H.Row(w, H.SILK) and not H.Row(w, 5001), "Expiring soon filter")
    w.env.CourierForeverDB.category = "ALL"
    CF.Window:Refresh()

    -- the server allows a fetch: Courier asks for more mail by itself
    m.canCheck = true
    w:Advance(1.1)
    t.eq(m.checks, 1, "fetches more mail when allowed")
    w:Advance(2)
    t.eq(m.checks, 1, "only once until the inbox answers")

    ---------------------------------------------------------------- scroll bar
    local sb = w.env.CourierForeverScrollBar
    t.ok(sb:IsShown(), "scroll bar shown with 19 items")
    local thumb = w.env.CourierForeverScrollThumb
    w.cursor = { 0, 500 }
    thumb:GetScript("OnMouseDown")(thumb, "LeftButton")
    w.cursor = { 0, 300 }                               -- drag down past the end
    thumb:GetScript("OnUpdate")(thumb, 0.1)
    thumb:GetScript("OnMouseUp")(thumb, "LeftButton")
    t.ok(not H.Row(w, H.SILK) and H.Row(w, 5018), "dragging the thumb scrolls to the end")
    t.eq(thumb:GetScript("OnUpdate"), nil, "drag ends on mouse up")

    ---------------------------------------------------------------- closing the mail frame closes Courier
    w.env.MailFrame:Hide()                               -- no MAIL_CLOSED event at all
    t.ok(not win:IsShown(), "window closes when Blizzard's mail frame hides")
    t.ok(not CF.Inbox.isOpen, "inbox marked closed")
    t.eq(#w.violations, 0, "no violations")
end
