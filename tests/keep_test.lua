-- v0.13.0: what goes to the bank is the player's choice: untick an item, hold some back ("keep"), put one item away.
-- Remembered per character; protections (order needs, just taken out, soulbound) stay on top of it.
local H = require("helpers")

local CAELIA = "Caelia Dawnstriker"

local function BankCount(m, id)
    local n = 0
    for slot = 1, m.bags[6].size do
        local st = m.bags[6][slot]
        if st and st.id == id then n = n + st.count end
    end
    return n
end

local function World(t, opts, db)
    return t.fresh(function(s)
        opts.alts, opts.slots = { { CAELIA } }, 16
        H.Install(s, opts)
        for k, v in pairs(db or {}) do s.env.CourierForeverDB[k] = v end
    end)
end

local function Row(w, i) return w.env["CourierForeverBankStoreRow" .. i] end

-- The client fires OnTextChanged(userInput = true) while typing; the simulator doesn't.
local function Type(box, text)
    box:SetText(text)
    for _, fn in ipairs(box._hooks.OnTextChanged) do fn(box, true) end
end

local function Focus(box, on) box:GetScript(on and "OnEditFocusGained" or "OnEditFocusLost")(box) end

return function(_, t)
    local w = World(t, {
        bagItems = { { H.SILK, 20 }, { H.SILK, 15 }, { H.TIN, 12 }, { H.FADE, 8 }, { H.CLAW, 3, true }, { H.BOX, 1 } },
        bank = { [6] = { size = 48, items = { { H.SILK, 5 }, { H.TIN, 2 }, { H.FADE, 1 }, { H.CLAW, 1, true } } } },
    })
    local CF, m, env = w.env.CourierForever, w.mailbox, w.env
    local Bank, panel, putAll = CF.Bank, env.CourierForeverBank, env.CourierForeverBankPutAway

    w:Slash("/courier bank")
    t.contains(w.output, "Open your bank first", "/courier bank away from the bank")
    t.ok(not panel:IsShown(), "and no panel")

    ---------------------------------------------------------------- the rows
    H.OpenBank(w)
    local rows = Bank:StoreRows()
    t.eq(#rows, 3, "fadeleaf, silk, tin (no soulbound claw, no lockbox the bank doesn't hold)")
    t.ok(panel:IsShown(), "panel opens")
    local fade, silk, tin = Row(w, 1), Row(w, 2), Row(w, 3)
    t.eq(fade.name:GetText() .. "/" .. silk.name:GetText() .. "/" .. tin.name:GetText(), "Fadeleaf/Silk Cloth/Tin Ore", "A-Z")
    t.ok(fade.check:GetChecked() and silk.check:GetChecked() and tin.check:GetChecked(), "new items start ticked")
    t.eq(silk.keep:GetText(), "0", "keep 0")
    t.eq(silk.count:GetText(), "×35", "all 35 would go, as before")
    t.eq(next(env.CourierForeverDB.bankKeep.Realm[H.ME]), nil, "nothing saved until you choose")

    ---------------------------------------------------------------- keep 20, untick fadeleaf
    Focus(silk.keep, true)
    Type(silk.keep, "2")
    Type(silk.keep, "20")
    t.eq(silk.count:GetText(), "×15", "35 in bags, keep 20: 15 go")
    t.eq(silk.keep:GetText(), "20", "the box keeps what you type")
    Focus(silk.keep, false)
    t.eq(silk.keep:GetText(), "20", "and shows it afterwards")
    fade.check:Click()
    t.ok(not fade.check:GetChecked() and not fade.put:IsShown() and not fade.keep:IsShown(), "unticked: no Put, no keep")
    t.contains({ fade.have:GetText() }, "8 in bags, all kept", "says it all stays")
    t.eq(#Bank:PutAwayList(), 2, "silk and tin go")

    ---------------------------------------------------------------- Put: only that item
    tin.put:Click()
    t.ok(not silk.put:IsEnabled() and not fade.check:IsEnabled(), "one job at a time")
    silk:Click()
    Type(silk.keep, "7")
    t.eq(select(2, Bank:Choice(H.SILK)), 20, "no changes while it moves")
    w:Advance(10)
    t.eq(BankCount(m, H.TIN), 14, "tin put away")
    t.eq(H.BagCount(m, H.SILK) .. "/" .. H.BagCount(m, H.FADE), "35/8", "nothing else moved")

    ---------------------------------------------------------------- Put away: ticked, above keep
    putAll:Click()
    w:Advance(10)
    t.eq(BankCount(m, H.SILK) .. "/" .. H.BagCount(m, H.SILK), "20/20", "15 silk went, 20 stay")
    t.eq(H.BagCount(m, H.FADE), 8, "fadeleaf stays")
    t.eq(H.BagCount(m, H.CLAW), 3, "soulbound stays")
    t.ok(panel:IsShown() and not putAll:IsEnabled(), "nothing left to put away: button greyed")
    H.CloseBank(w)

    ---------------------------------------------------------------- next visits
    H.OpenBank(w)
    t.ok(not panel:IsShown(), "everything left stays in the bags: no panel")
    w:Slash("/courier bank")
    t.ok(panel:IsShown(), "/courier bank opens it")
    t.eq(Row(w, 1).have:GetText(), "8 in bags, all kept", "with your choices")
    t.eq(Row(w, 2).count:GetText(), "×0", "silk: nothing above 20")
    t.ok(not Row(w, 2).put:IsEnabled(), "so no Put")
    Row(w, 1).check:Click()
    t.eq(Bank:PutAwayList()[1].itemID, H.FADE, "ticked again: offered")
    Row(w, 1).check:Click()
    t.ok(panel:IsShown(), "unticking the last one doesn't close the panel")
    Type(Row(w, 2).keep, "")
    t.eq(Bank:PutAwayList()[1].amount, 20, "emptied keep = 0")
    env.CourierForeverBankClose:Click()
    t.ok(not panel:IsShown(), "X closes it")
    w:Slash("/courier bank")
    t.ok(panel:IsShown(), "and the command brings it back")
    H.CloseBank(w)

    ---------------------------------------------------------------- per character
    local saved = env.CourierForeverDB.bankKeep
    t.ok(saved.Realm[H.ME][H.FADE].off and saved.Realm[H.ME][H.SILK] == nil, "saved; a choice back to normal leaves nothing")
    local w2 = World(t, { bagItems = { { H.FADE, 8 } }, bank = { [6] = { size = 28, items = { { H.FADE, 1 } } } } },
        { bankKeep = { Realm = { [CAELIA] = { [H.FADE] = { off = true } } } } })
    H.OpenBank(w2)
    t.eq(w2.env.CourierForever.Bank:PutAwayList()[1].amount, 8, "Caelia's choice doesn't count for this character")
    Row(w2, 1).check:Click()
    t.ok(#w2.env.CourierForever.Bank:PutAwayList() == 0 and w2.env.CourierForeverBank:IsShown(),
        "unticking the only item leaves the panel open, so you can tick it again")
    Row(w2, 1).check:Click()
    H.CloseBank(w2)
    H.OpenBank(w2)
    Type(Row(w2, 1).keep, "8")
    t.ok(w2.env.CourierForeverBank:IsShown(), "same for keeping all of it")
    local w3 = World(t, { bagItems = { { H.FADE, 8 } }, bank = { [6] = { size = 28, items = { { H.FADE, 1 } } } } },
        { bankKeep = saved })
    H.OpenBank(w3)
    t.eq(#w3.env.CourierForever.Bank:PutAwayList(), 0, "this character's survives a login")
    t.ok(not w3.env.CourierForeverBank:IsShown(), "and there's no panel for it")
    H.CloseBank(w3)
    local w4 = World(t, { bagItems = { { H.BOX, 1 } }, bank = { [6] = { size = 28, items = { { H.FADE, 1 } } } } })
    H.OpenBank(w4)
    w4:Slash("/courier bank")
    t.ok(w4.env.CourierForeverBank:IsShown() and w4.env.CourierForeverBank.empty:IsShown(), "nothing to list: says so")

    ---------------------------------------------------------------- keep comes on top of an order's units and a pull
    local w5 = World(t, { bagItems = { { H.SILK, 20 }, { H.SILK, 20 }, { H.TIN, 5 } },
        bank = { [6] = { size = 28, items = { { H.SILK, 5 }, { H.TIN, 20 } } } } },
        { orders = { Realm = { { id = 1, itemID = H.SILK, name = "Silk Cloth", qty = 10, filled = 0, seen = 0,
            requester = CAELIA, created = os.time(), from = {} } } },
          bankKeep = { Realm = { [H.ME] = { [H.SILK] = { keep = 12 }, [H.TIN] = { keep = 5 } } } },
          pulls = { Realm = { [H.ME] = { [H.TIN] = 6 } } } })
    H.OpenBank(w5)
    local B5 = w5.env.CourierForever.Bank
    t.eq(B5:PutAwayList()[1].amount, 18, "40 silk - 10 for the order - 12 kept")
    B5:StartPull()
    w5:Advance(10)
    t.eq(H.BagCount(w5.mailbox, H.TIN), 11, "6 tin taken out")
    for _, e in ipairs(B5:PutAwayList()) do t.ok(e.itemID ~= H.TIN, "taken-out tin isn't offered back") end
    B5:StartPutAway()
    w5:Advance(10)
    t.eq(H.BagCount(w5.mailbox, H.SILK), 22, "10 for the order + 12 stay")

    ---------------------------------------------------------------- a long list scrolls
    local bags, bank = {}, {}
    for i = 1, 14 do
        local id = 990000 + i
        H.NAMES[id], H.STACK[id] = string.format("Herb %02d", i), 20
        bags[i], bank[i] = { id, i }, { id, 1 }
    end
    local w6 = World(t, { bagItems = bags, bank = { [6] = { size = 48, items = bank } } })
    H.OpenBank(w6)
    local box = w6.env.CourierForeverBankStore
    t.ok(Row(w6, 8):IsShown() and w6.env.CourierForeverBankStoreScrollBar:IsShown(), "8 of 14 rows and a scroll bar")
    local first = Row(w6, 1)
    first.keep.ClearFocus = function(self) if self.focused then Focus(self, false) end end
    Focus(first.keep, true)
    Type(first.keep, "1")
    box:GetScript("OnMouseWheel")(box, -1)
    t.eq(first.name:GetText(), "Herb 02", "scrolled by one")
    t.ok(not first.keep.focused and first.keep:GetText() == "0", "the box you typed in lets go: it shows another item now")
    t.eq(select(2, w6.env.CourierForever.Bank:Choice(990001)), 1, "what you typed stays with its item")
    for _ = 1, 30 do box:GetScript("OnMouseWheel")(box, -1) end
    t.eq(Row(w6, 8).name:GetText(), "Herb 14", "down to the last one, no further")
    for _ = 1, 30 do box:GetScript("OnMouseWheel")(box, 1) end
    t.eq(first.name:GetText(), "Herb 01", "and back up")

    for _, x in ipairs({ w, w2, w3, w4, w5, w6 }) do t.eq(#x.errors + #x.violations, 0, "no errors, no violations") end
end
