-- v0.7.0 bank panel: pull list (open orders this bank can fill + your picks), Take all with exact splits, bag-space
-- note, Put away (tops up the bank's stacks; never what was just taken out or what an order needs), marking picks on
-- your own snapshot, a job stops when the bank closes.
local H = require("helpers")

local CAELIA = "Caelia Dawnstriker"

local function BankCount(m, id)
    local n = 0
    for b = 6, 14 do
        local bag = m.bags[b]
        if bag then
            for slot = 1, bag.size do
                local st = bag[slot]
                if st and st.id == id then n = n + st.count end
            end
        end
    end
    return n
end

return function(_, t)
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA } },
            slots = 16,
            bagItems = { { H.TIN, 5 }, { H.FADE, 3 }, { H.BOX, 1 } },
            bank = { [6] = { size = 48, items = {
                { H.SILK, 20 }, { H.SILK, 20 }, { H.SILK, 7 }, { H.TIN, 15 }, { H.FADE, 5 }, { H.CLAW, 4, true },
            } } },
        })
        s.env.CourierForeverDB.orders = { Realm = { {
            id = 1, itemID = H.SILK, name = "Silk Cloth", qty = 30, filled = 0, seen = 0, requester = CAELIA,
            created = os.time(), from = {},
        } } }
    end)
    local CF, m = w.env.CourierForever, w.mailbox
    local panel = w.env.CourierForeverBank

    t.ok(not panel:IsShown(), "no panel away from the bank")
    t.eq(#CF.Bank:PullList(), 0, "no pull list away from the bank")

    ---------------------------------------------------------------- pull list
    CF.Bank:AddPicks({ [H.TIN] = 10 })
    H.OpenBank(w)
    local list = CF.Bank:PullList()
    t.eq(#list, 2, "pull list: silk (order) + tin (pick)")
    t.eq(list[1].itemID, H.SILK, "sorted by name: Silk first")
    t.eq(list[1].amount, 30, "silk: what Caelia's order still needs")
    t.eq(list[1].forOrders, 30, "silk counted for the order")
    t.eq(list[2].amount, 10, "tin: your pick")
    t.ok(panel:IsShown(), "panel opens with the bank (something to fetch)")
    t.ok(w.env.CourierForeverBankRow1.why:GetText():find(CAELIA), "row 1 says who it's for")
    t.ok(w.env.CourierForeverBankRow2.why:GetText():find("your pick"), "row 2: your pick")
    t.ok(w.env.CourierForeverBankRow2Drop:IsShown(), "a pick can be unmarked")
    t.ok(not w.env.CourierForeverBankRow1Drop:IsShown(), "an order can't be unmarked here")
    local need, free = CF.Bank:SlotsNeeded(list)
    t.eq(need, 2, "slots: silk 30 = 2 new stacks, tin tops up the bag stack")
    t.eq(free, 13, "free bag slots")
    local store = CF.Bank:PutAwayList()
    t.eq(#store, 1, "put away before taking: only fadeleaf (tin is still marked to take out)")
    t.eq(store[1].itemID, H.FADE, "fadeleaf: the bank holds some")

    ---------------------------------------------------------------- Take all
    w.env.CourierForeverBankTakeAll:Click()
    t.ok(CF.Bank.job ~= nil, "take job started")
    w:Advance(20)
    t.ok(CF.Bank.job == nil, "take job finished")
    t.ok(CF.Bank.lastResult:find("Taken out") and CF.Bank.lastResult:find("Silk Cloth ×30"),
        "result: " .. tostring(CF.Bank.lastResult))
    t.eq(H.BagCount(m, H.SILK), 30, "30 silk in the bags (exact, split off a stack)")
    t.eq(BankCount(m, H.SILK), 17, "17 silk left in the bank")
    t.eq(table.concat(H.Stacks(m, H.TIN), ","), "15", "tin: 10 taken out joined the 5 in the bags")
    t.eq(BankCount(m, H.TIN), 5, "5 tin left in the bank")
    t.ok(CF.Bank:Picks()[H.TIN] == nil, "the pick is done")
    t.eq(#CF.Bank:PullList(), 0, "nothing left to take out")
    local moved = 0
    for _, line in ipairs(w.env.CourierForeverDB.bankTrace) do
        if line:find("pull ") then moved = moved + 1 end
    end
    t.eq(moved, 3, "3 moves: silk 20 whole, silk 10 split, tin 10 split: " .. moved)

    ---------------------------------------------------------------- Put away
    store = CF.Bank:PutAwayList()
    t.eq(#store, 2, "put away: fadeleaf + the tin you had before (not the 10 just taken out, not the order's silk)")
    t.eq(store[2].itemID, H.TIN, "tin offered")
    t.eq(store[2].amount, 5, "only the 5 you already had")
    w.env.CourierForeverBankPutAway:Click()
    w:Advance(20)
    t.ok(CF.Bank.lastResult:find("Put away"), "result: " .. tostring(CF.Bank.lastResult))
    t.eq(BankCount(m, H.FADE), 8, "fadeleaf topped up the bank stack (5 + 3)")
    t.eq(H.BagCount(m, H.FADE), 0, "no fadeleaf left in the bags")
    t.eq(BankCount(m, H.TIN), 10, "tin: 5 back onto the bank stack")
    t.eq(H.BagCount(m, H.TIN), 10, "the 10 taken out stay in the bags")
    t.eq(H.BagCount(m, H.SILK), 30, "the order's silk stays in the bags")
    t.eq(H.BagCount(m, H.BOX), 1, "lockbox: the bank has none, so it isn't stored")
    t.eq(#CF.Bank:PutAwayList(), 0, "nothing more to put away")

    H.CloseBank(w)
    t.ok(not panel:IsShown(), "panel closes with the bank")

    ---------------------------------------------------------------- marking picks on your own snapshot
    w:Slash("/courier")
    CF.Window.viewChar = H.ME
    CF.Window:Refresh()
    local tinRow, boxRow = H.Row(w, H.TIN), H.Row(w, H.BOX)
    t.ok(tinRow and tinRow.check:IsShown(), "own view: an item in your bank can be ticked")
    t.ok(boxRow and not boxRow.check:IsShown(), "own view: a bags-only item can't")
    tinRow.check:Click()
    t.eq(CF.Window.pullSel[H.TIN], 10, "ticked at what the bank holds")
    t.eq(w.env.CourierForeverOrder:GetLabel(), "Pull at bank", "the footer button turns into Pull at bank")
    t.ok(w.env.CourierForeverOrder:IsEnabled(), "Pull at bank enabled")
    w.env.CourierForeverOrder:Click()
    t.eq(CF.Bank:Picks()[H.TIN], 10, "pick saved")
    t.ok(table.concat(w.output, "\n"):find("Marked to take out"), "chat confirms the pick")
    w:Slash("/courier")

    ---------------------------------------------------------------- the bank closes mid-job
    H.OpenBank(w)
    t.ok(panel:IsShown(), "panel again: the pick")
    w.env.CourierForeverBankRow1Take:Click()
    w:Advance(0.05)
    H.CloseBank(w)
    w:Advance(1)
    t.ok(CF.Bank.job == nil, "job ended")
    t.ok(CF.Bank.lastResult:find("the bank closed"), "stopped: " .. tostring(CF.Bank.lastResult))

    ---------------------------------------------------------------- soulbound never leaves; dismissing the panel
    H.OpenBank(w)
    CF.Bank:AddPicks({ [H.CLAW] = 4 })
    local claw
    for _, e in ipairs(CF.Bank:PullList()) do if e.itemID == H.CLAW then claw = e end end
    t.ok(claw == nil, "soulbound bank items are never on the pull list")
    w.env.CourierForeverBankClose:Click()
    t.ok(not panel:IsShown(), "X closes the panel")
    CF.Bank:AddPicks({ [H.SILK] = 1 })
    t.ok(not panel:IsShown(), "and it stays closed this visit")
    H.CloseBank(w)
    H.OpenBank(w)
    t.ok(panel:IsShown(), "next visit it's back")
    t.eq(#w.violations, 0, "no violations")
end
