-- Inbox grouping, filters, recipients.
local H = require("helpers")

return function(_, t)
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { "Caelia Dawnstriker" }, { "Hordie Orc", "Horde" }, { "Tailor Twin" } },
            mails = {
                { days = 30, items = { { H.SILK, 20 }, { H.TIN, 10 } } },
                { days = 2.4, items = { { H.SILK, 15 } } },
                { days = 20, cod = 500, items = { { H.FADE, 20 } } },   -- COD: never listed
                { days = 20, gm = true, items = { { H.BOX, 1 } } },     -- GM: never listed
                { days = 10, items = { { H.FADE, 5 }, { H.BOX, 1 } } },
            },
        })
    end)
    local CF = w.env.CourierForever
    t.ok(CF.me == H.ME, "full name with surname registered: " .. tostring(CF.me))
    t.ok(not H.Win(w), "no window before the mailbox")

    H.OpenMailbox(w)
    local win = H.Win(w)
    t.ok(win and win:IsShown(), "window opens with the mailbox")

    local silk = CF.Inbox.byID[H.SILK]
    t.eq(silk and silk.count, 35, "silk grouped across mails")
    t.eq(silk.mails, 2, "silk in 2 mails")
    t.eq(silk.stacks, 2, "silk 2 stacks")
    t.ok(silk.minDays < 3, "soonest expiry kept")
    t.eq(silk.category, "CLOTH", "silk is cloth")
    t.eq(CF.Inbox.byID[H.FADE].count, 5, "COD fadeleaf not counted")
    t.eq(CF.Inbox.byID[H.BOX].count, 1, "GM lockbox not counted")
    t.eq(CF.Inbox.skipped, 2, "2 COD/GM mails skipped")
    t.eq(#CF.Inbox.groups, 4, "4 item types")

    local row = H.Row(w, H.SILK)
    t.ok(row and row.days:IsShown(), "expiring silk shows its day count")
    t.ok(not H.Row(w, H.TIN).days:IsShown(), "tin has no expiry warning")

    -- Search
    w.env.CourierForeverSearch:SetText("ore")
    CF.Window:Refresh()
    t.ok(H.Row(w, H.TIN) and not H.Row(w, H.SILK), "search 'ore' shows Tin Ore only")
    local clear = w.env.CourierForeverSearchClear
    t.ok(clear and clear:IsShown(), "× shown while searching")
    clear:Click()
    t.eq(w.env.CourierForeverSearch:GetText(), "", "× empties the search")
    t.ok(H.Row(w, H.SILK) and H.Row(w, H.TIN), "full list back")
    t.ok(not clear:IsShown(), "× hidden when empty")

    -- Category
    w.env.CourierForeverCategory:Click()
    local picker = CF.Kit.GetList()
    t.ok(picker and picker:IsShown(), "category list opens")
    local herbs
    for _, b in ipairs(picker.rows) do
        if b:IsShown() and b.text:GetText() == "Herbs" then herbs = b end
    end
    t.ok(herbs, "Herbs is in the category list")
    herbs:Click()
    t.ok(H.Row(w, H.FADE) and not H.Row(w, H.SILK), "Herbs filter shows Fadeleaf only")
    t.eq(w.env.CourierForeverDB.category, "HERB", "category remembered")
    w.env.CourierForeverDB.category = "ALL"
    CF.Window:Refresh()

    -- Recipients: own characters of the same faction, not this one
    local names = {}
    for _, r in ipairs(CF.Roster:GetRecipients()) do names[#names + 1] = r.name end
    t.eq(table.concat(names, ","), "Caelia Dawnstriker,Tailor Twin", "recipients: same-faction alts, sorted")
    w.env.CourierForeverToPick:Click()
    t.ok(picker:IsShown(), "recipient list opens")
    picker.rows[2]:Click()
    t.eq(w.env.CourierForeverTo:GetText(), "Tailor Twin", "picking a character fills To")

    -- Select all ticks every visible item at full amount
    w.env.CourierForeverSelectAll:Click()
    t.eq(CF.Window.selected[H.SILK], 35, "select all: silk at full amount")
    t.eq(CF.Window.selected[H.BOX], 1, "select all: lockbox")
    w.env.CourierForeverSelectAll:Click()
    t.ok(next(CF.Window.selected) == nil, "untick all")

    -- The All box follows the list [user, 2026-12-17]: All under "Expiring soon", then the category back to All
    local all = w.env.CourierForeverSelectAll
    w.env.CourierForeverDB.category = "EXPIRING"
    CF.Window:Refresh()
    t.ok(H.Row(w, H.SILK) and not H.Row(w, H.TIN), "Expiring soon shows silk only")
    all:Click()
    t.ok(all:GetChecked(), "All ticked: every expiring row is ticked")
    w.env.CourierForeverDB.category = "ALL"
    CF.Window:Refresh()
    t.ok(not all:GetChecked(), "category back to All: the box clears (tin, fadeleaf, lockbox aren't ticked)")
    all:Click()
    t.ok(all:GetChecked() and CF.Window.selected[H.TIN] == 10 and CF.Window.selected[H.SILK] == 35,
        "next click ticks the rest, not unticks")
    H.Row(w, H.TIN).check:Click()
    t.ok(not all:GetChecked(), "unticking one row clears the box")
    H.Row(w, H.TIN).check:Click()
    t.ok(all:GetChecked(), "ticking it again fills the box")
    all:Click()
    t.ok(next(CF.Window.selected) == nil and not all:GetChecked(), "untick all again")

    H.CloseMailbox(w)
    t.ok(not win:IsShown(), "window closes with the mailbox")
    t.eq(#w.violations, 0, "no violations")
end
