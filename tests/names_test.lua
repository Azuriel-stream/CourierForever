-- Item names for bag rows when the client hasn't loaded the item yet: the container read gives an empty name and a
-- "[]" link [in-game 2026-12-08: bag rows without names]. Courier must not cache "", must ask the client to load the
-- item and redraw when GET_ITEM_INFO_RECEIVED comes; empty names saved by the first v0.6.0 build are dropped.
local H = require("helpers")

local LINEN = 2589

return function(_, t)
    local requested = {}
    local w = t.fresh(function(s)
        H.NAMES[LINEN], H.STACK[LINEN], H.CLASS[LINEN] = "Linen Cloth", 20, { 7, 5 }
        H.Install(s, { bagItems = { { LINEN, 12 } }, mails = { { items = { { H.SILK, 5 } } } } })
        local loaded = false
        local info = s.env.C_Container.GetContainerItemInfo
        s.env.C_Container.GetContainerItemInfo = function(b, slot)
            local x = info(b, slot)
            if x and x.itemID == LINEN and not loaded then
                x.itemName = ""
                x.hyperlink = "|cffffffff|Hitem:" .. LINEN .. "::::::::60:::::|h[]|h|r"
            end
            return x
        end
        s.env.C_Item.RequestLoadItemDataByID = function(id)
            requested[#requested + 1] = id
            s.env.C_Timer.After(0.5, function()
                loaded = true
                s.itemNames[id] = H.NAMES[id]
                s:Fire("GET_ITEM_INFO_RECEIVED", id, true)
            end)
        end
        -- What the first v0.6.0 build saved: an empty name
        s.env.CourierForeverDB = { items = { [LINEN] = { n = "", i = 1 } } }
    end)
    local CF = w.env.CourierForever -- luacheck: ignore
    local db = w.env.CourierForeverDB
    t.ok(db.items[LINEN] == nil or db.items[LINEN].n ~= "", "empty cached name dropped / not saved again")
    t.ok(#requested >= 1 and requested[1] == LINEN, "item data requested from the client")

    H.OpenMailbox(w)
    local row = H.Row(w, LINEN)
    t.ok(row ~= nil, "bag row listed")
    local name = row.name:GetText()
    t.ok(type(name) == "string" and name ~= "", "row has a name while loading: " .. tostring(name))

    w:Advance(1)
    row = H.Row(w, LINEN)
    t.eq(row and row.name:GetText(), "Linen Cloth", "real name once the client has it")
    t.eq(db.items[LINEN].n, "Linen Cloth", "cached")
    t.eq(H.Row(w, H.SILK).name:GetText(), "Silk Cloth", "mail rows unaffected")
    t.eq(#w.violations, 0, "no violations")
end
