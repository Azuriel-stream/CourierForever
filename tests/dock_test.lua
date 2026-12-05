-- Docking next to an opened mail, and the Courier button on Blizzard's mail frame.
local H = require("helpers")

return function(_, t)
    local w = t.fresh(function(s) H.Install(s, { mails = { { items = { { H.SILK, 20 } } } } }) end)
    local db = w.env.CourierForeverDB
    H.OpenMailbox(w)
    local win = H.Win(w)
    local _, rel = win:GetPoint()
    t.ok(rel == w.env.MailFrame, "docked to the mail frame")

    w.env.OpenMailFrame:Show()
    _, rel = win:GetPoint()
    t.ok(rel == w.env.OpenMailFrame, "moves beside an opened mail")
    w.env.OpenMailFrame:Hide()
    _, rel = win:GetPoint()
    t.ok(rel == w.env.MailFrame, "back beside the mail frame when the mail closes")

    -- The Courier button: hides, remembers, brings it back
    local toggle = w.env.CourierForeverToggle
    t.ok(toggle ~= nil, "Courier button on the mail frame")
    toggle:Click()
    t.ok(not win:IsShown(), "button hides the window")
    t.eq(db.autoOpen, false, "remembered: closed")
    H.CloseMailbox(w)
    H.OpenMailbox(w)
    t.ok(not win:IsShown(), "stays closed at the next mailbox")
    toggle:Click()
    t.ok(win:IsShown(), "button shows it again")
    t.eq(db.autoOpen, true, "remembered: open")
    H.CloseMailbox(w)
    t.eq(db.autoOpen, true, "closing the mailbox doesn't change the choice")
    H.OpenMailbox(w)
    t.ok(win:IsShown(), "opens with the next mailbox")

    w:Slash("/courier")
    t.ok(not win:IsShown(), "/courier toggles too")
    t.eq(db.autoOpen, false, "/courier remembered")
    t.eq(#w.violations, 0, "no violations")
end
