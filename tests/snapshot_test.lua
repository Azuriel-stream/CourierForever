-- Mailbox snapshots: saved at the mailbox, browsable anywhere, days counting down, other characters, minimap.
local H = require("helpers")

return function(_, t)
    local T0 = 1800000000
    local now = T0
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { "Caelia Dawnstriker" } },
            mails = {
                { days = 30, items = { { H.SILK, 20 } } },
                { days = 2.5, items = { { H.SILK, 15 } } },
                { days = 1.2, items = { { H.BOX, 1 } } },
            },
        })
        s.env.time = function() return now end
    end)
    local CF = w.env.CourierForever
    local db = w.env.CourierForeverDB

    H.OpenMailbox(w)
    local snap = db.snapshots.Realm[H.ME]
    t.ok(snap and #snap.groups == 2, "snapshot saved at the mailbox (2 item types)")
    t.eq(snap.at, T0, "snapshot time")
    H.CloseMailbox(w)
    local win = H.Win(w)
    t.ok(not win:IsShown(), "closed with the mailbox")

    -- Away from the mailbox: /courier shows the snapshot, read-only
    w:Slash("/courier")
    t.ok(win:IsShown(), "/courier opens the snapshot away from a mailbox")
    t.ok(win.subtitle:GetText():find("just now"), "says how old it is: " .. tostring(win.subtitle:GetText()))
    local silk = H.Row(w, H.SILK)
    t.eq(silk and silk.group.count, 35, "silk ×35 in the snapshot")
    t.ok(not silk.check:IsShown(), "no checkboxes in a snapshot")
    t.ok(not win.liveFooter:IsShown() and win.note:IsShown(), "send footer replaced by a note")
    t.ok(win.charPick:IsShown() and not win.all:IsShown(), "character picker in the header row, no All box")
    t.eq(win.charPick.label:GetText(), H.ME, "picker shows just the name")
    local _, parent = win.charPick:GetPoint()
    t.ok(parent ~= win.banner, "picker isn't in the banner")
    t.ok(win.note:GetText():find("Open a mailbox"), "note says how to act on it")
    silk:Click()
    t.ok(next(CF.Window.selected) == nil, "clicking a row doesn't select in a snapshot")
    t.ok(H.Row(w, H.BOX).group.urgent == 1, "lockbox expiring in 1 day is flagged")

    -- Two days later: the lockbox mail expired (gone), silk's 2.5-day mail now has half a day left
    now = T0 + 2 * 86400
    CF.Window:Refresh()
    t.ok(not H.Row(w, H.BOX), "expired mail dropped from the snapshot")
    t.eq(H.Row(w, H.SILK).group.urgent, 15, "silk still expiring (15)")
    t.ok(win.subtitle:GetText():find("2 days ago"), "age moves on")

    -- Another character's snapshot
    db.snapshots.Realm["Caelia Dawnstriker"] = {
        at = T0, shown = 1, total = 1, skipped = 0, class = "MAGE",
        groups = { { id = H.TIN, name = "Tin Ore", e = { { c = 7, x = T0 + 20 * 86400, s = "Alt", j = "ore" } } } },
    }
    w.env.CourierForeverCharacter:Click()
    local list = CF.Kit.GetList()
    t.ok(list:IsShown(), "character list opens")
    local caelia
    for _, r in ipairs(list.rows) do
        if r:IsShown() and r.option and r.option.key == "Caelia Dawnstriker" then caelia = r end
    end
    t.ok(caelia, "Caelia is in the list")
    caelia:Click()
    t.ok(H.Row(w, H.TIN) and not H.Row(w, H.SILK), "shows Caelia's mailbox")
    t.ok(win.note:GetText():find("Caelia Dawnstriker"), "note names her")

    -- Back at a mailbox: the open window turns live and docks
    H.OpenMailbox(w)
    t.ok(win:IsShown() and H.Row(w, H.SILK) and H.Row(w, H.SILK).check:IsShown(), "live again at the mailbox")
    t.ok(win.liveFooter:IsShown(), "send footer back")
    local _, rel = win:GetPoint()
    t.ok(rel == w.env.MailFrame, "docked")
    H.CloseMailbox(w)

    -- Minimap button opens it too
    local mm = w.env.CourierForever_MinimapButton
    t.ok(mm ~= nil, "minimap button")
    mm:Click()
    t.ok(win:IsShown(), "minimap click opens the snapshot")
    mm:Click()
    t.ok(not win:IsShown(), "and closes it")
    w:Slash("/courier minimap off")
    t.ok(not mm:IsShown() and db.minimap.hide, "/courier minimap off hides it")
    t.eq(#w.violations, 0, "no violations")
end
