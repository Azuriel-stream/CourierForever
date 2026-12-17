-- v0.11.0 routing rules: the preview at a mailbox (your Keep in stock amount stays, open orders first, item rule >
-- category rule > recipe users; several users → pick, saved as an item rule; unticking), Send all recipient by
-- recipient from the mailbox only, Stop halts the queue.
local H = require("helpers")

local CAELIA, KAELEN, CULTER, ZAN = "Caelia Dawnstriker", "Kaelen Cloudshaper", "Culter Vault", "Zan Flameblood"

local function Sent(m)
    local by = {}
    for _, mail in ipairs(m.sent) do
        by[mail.to] = by[mail.to] or {}
        for id, n in pairs(mail.items) do by[mail.to][id] = (by[mail.to][id] or 0) + n end
    end
    return by
end

local function Find(lines, itemID, why)
    for _, l in ipairs(lines) do
        if l.itemID == itemID and (not why or l.why == why) then return l end
    end
end

return function(_, t)
    local now = os.time()
    local w = t.fresh(function(s)
        H.Install(s, {
            alts = { { CAELIA }, { KAELEN }, { CULTER }, { ZAN } },
            slots = 16,
            bagItems = { { H.SILK, 5 } },
            mails = {
                { days = 20, items = { { H.SILK, 20 }, { H.SILK, 20 } } },
                { days = 20, items = { { H.TIN, 20 }, { H.TIN, 10 } } },
                { days = 20, items = { { H.FADE, 15 } } },
                { days = 20, items = { { H.BOX, 1 } } },
            },
        })
        local db = s.env.CourierForeverDB
        db.orders = { Realm = { { id = 1, itemID = H.TIN, name = "Tin Ore", qty = 10, filled = 0, seen = 0,
                                  requester = CAELIA, created = now, from = {} } } }
        db.stock = { Realm = { [H.ME] = { [H.TIN] = { qty = 5, name = "Tin Ore" } } } }
        local rec = function(id) return { id = 1, n = "x", y = 1, g = { [id] = 2 } } end
        db.crafts = { Realm = {
            [KAELEN] = { [197] = { name = "Tailoring", r = { [9001] = rec(H.SILK) } } },
            [CULTER] = { [182] = { name = "Herbalism", r = { [9002] = rec(H.FADE) } } },
            [ZAN] = { [171] = { name = "Alchemy", r = { [9003] = rec(H.FADE) } } },
        } }
    end)
    local CF, m = w.env.CourierForever, w.mailbox

    H.OpenMailbox(w)
    t.ok(H.Win(w):IsShown(), "window opens with the mailbox")
    CF.Window:SelectTab("routes")
    t.ok(w.env.CourierForeverTab_routes:IsShown(), "Routes tab")

    ---------------------------------------------------------------- preview
    local lines = CF.Routes:Preview()
    local keep = Find(lines, H.TIN, "keep")
    t.ok(keep and keep.n == 5 and not keep.send, "your Keep in stock 5 tin stays")
    local order = Find(lines, H.TIN, "order")
    t.ok(order and order.n == 10 and order.to == CAELIA and order.on, "Caelia's order: 10 tin first")
    local rest = Find(lines, H.TIN, "none")
    t.ok(rest and rest.n == 15 and not rest.send, "the other 15 tin: no rule")
    local silk = Find(lines, H.SILK)
    t.ok(silk and silk.why == "recipes" and silk.to == KAELEN and silk.n == 40, "silk → Kaelen (his recipes use it)")
    local fade = Find(lines, H.FADE)
    t.ok(fade and fade.why == "choose" and not fade.send, "fadeleaf: two characters use it, pick one")
    t.eq(table.concat(fade.candidates, ","), CULTER .. "," .. ZAN, "candidates")
    t.ok(Find(lines, H.BOX, "none"), "lockbox: no rule")
    local seenRest = false
    for _, l in ipairs(lines) do
        if not l.send then seenRest = true end
        t.ok(not (l.send and seenRest), "sendable lines come first: " .. l.name .. " " .. l.why)
    end
    t.ok(lines[1].send and not lines[#lines].send, "first sendable, last not")
    t.ok(w.env.CourierForeverRouteRow1.name:GetText():find("From this mailbox"), "preview header")
    local foot = CF.RoutesUI:FooterText()
    t.ok(foot:find("Send all: 50 items to 2 character%(s%), about 2 mail%(s%)"), "footer summary: " .. foot)

    ---------------------------------------------------------------- rules change the preview
    CF.Routes:SetItem(H.FADE, ZAN) -- picked on the line's dropdown
    fade = Find(CF.Routes:Preview(), H.FADE)
    t.ok(fade.why == "item" and fade.to == ZAN and fade.on, "picked: item rule → Zan")
    CF.Routes:SetCat("METAL", KAELEN)
    rest = Find(CF.Routes:Preview(), H.TIN, "cat")
    t.ok(rest and rest.n == 15 and rest.to == KAELEN, "category rule: the rest of the tin → Kaelen")
    CF.Routes:SetItem(H.SILK, CULTER)
    silk = Find(CF.Routes:Preview(), H.SILK)
    t.ok(silk.why == "item" and silk.to == CULTER, "an item rule beats the recipe users")
    CF.Routes:SetCat("CLOTH", ZAN)
    t.eq(Find(CF.Routes:Preview(), H.SILK).to, CULTER, "and beats a category rule")
    CF.Routes:RemoveCat("CLOTH")
    CF.Routes:SetItem(H.BOX, CF.Routes.KEEP)
    t.eq(Find(CF.Routes:Preview(), H.BOX).why, "keeprule", "Keep here: stays")
    CF.Routes:Toggle(Find(CF.Routes:Preview(), H.FADE).key, false)
    t.ok(not Find(CF.Routes:Preview(), H.FADE).on, "unticked")
    CF.Window:Refresh()

    -- the rules list on the page
    local texts = {}
    for _, e in ipairs(CF.RoutesUI.entries) do
        if e.kind == "rule" then texts[#texts + 1] = e.name .. ">" .. e.to end
    end
    t.eq(#texts, 4, "4 rules listed (3 items + 1 category): " .. table.concat(texts, "; "))

    ---------------------------------------------------------------- Send all
    local s = CF.Routes:Summary()
    t.eq(s.recipients, 3, "3 recipients: Caelia, Culter, Kaelen")
    t.eq(s.units, 65, "10 + 40 + 15")
    local btn = w.env.CourierForeverRouteSend
    t.ok(btn:IsShown() and btn:IsEnabled(), "Send all button")
    local plans, plan = {}, CF.Dispatcher.Plan -- record what each recipient's send was planned from
    CF.Dispatcher.Plan = function(self, ...)
        local p = plan(self, ...)
        plans[#plans + 1] = p
        return p
    end
    btn:Click()
    t.ok(CF.Routes.queue ~= nil, "queue running")
    w:Advance(120)
    t.ok(CF.Routes.queue == nil, "queue done")
    local by = Sent(m)
    t.eq((by[CAELIA] or {})[H.TIN], 10, "Caelia: 10 tin")
    t.eq((by[CULTER] or {})[H.SILK], 40, "Culter: 40 silk")
    t.eq((by[KAELEN] or {})[H.TIN], 15, "Kaelen: 15 tin")
    t.ok(by[ZAN] == nil, "Zan: nothing (unticked)")
    t.eq(H.BagCount(m, H.SILK), 5, "the bags' own silk stays (mailbox only)")
    local fromBags = 0
    for _, p in ipairs(plans) do fromBags = fromBags + (p.bagUnits or 0) end
    t.eq(fromBags, 0, "no send was planned from the bags")
    CF.Dispatcher.Plan = plan
    -- mail stacks can't be split in the mailbox: 15 of a 20-stack leaves the other 5 in your bags
    t.eq(H.InboxCount(m, H.TIN) + H.BagCount(m, H.TIN), 5, "5 tin stay with you (your Keep in stock)")
    t.eq(H.InboxCount(m, H.FADE), 15, "fadeleaf stays (unticked)")
    t.eq(#CF.Orders:Open(), 0, "Caelia's order filled")
    t.ok(table.concat(w.output, "\n"):find("Sent by rules to 3 character%(s%)"), "chat sums it up")

    ---------------------------------------------------------------- Stop halts the queue
    CF.Routes:Toggle(Find(CF.Routes:Preview(), H.FADE).key, true)
    CF.Routes:SetItem(H.BOX, CULTER)
    t.eq(#CF.Routes:Batches(), 2, "two recipients now (Culter the lockbox, Zan fadeleaf)")
    btn:Click()
    w:Advance(0.05)
    btn:Click() -- Stop
    w:Advance(30)
    t.ok(CF.Routes.queue == nil, "queue ended")
    t.ok(table.concat(w.output, "\n"):find("Send all stopped"), "chat says it stopped")
    t.eq(H.InboxCount(m, H.FADE), 15, "the second recipient never got anything")
    ---------------------------------------------------------------- scroll bar, glyphs, removing a rule asks first
    for _, key in ipairs({ "CLOTH", "HERB", "LEATHER", "COOKING" }) do CF.Routes:SetCat(key, ZAN) end
    CF.Window:Refresh()
    local sb = w.env.CourierForeverRouteScrollBar
    t.ok(#CF.RoutesUI.entries > 11 and sb:IsShown(), "scroll bar shown with " .. #CF.RoutesUI.entries .. " entries")
    local page = sb:GetParent()
    for _ = 1, 10 do page:GetScript("OnMouseWheel")(page, -1) end -- to the end
    local ruleRow
    for i = 1, 11 do
        local row = w.env["CourierForeverRouteRow" .. i]
        local text = row:IsShown() and row.name:GetText() or ""
        t.ok(not text:find("[\224-\239]"), "row text: no 3-byte characters (the font draws a box): " .. text)
        if row.entry and row.entry.kind == "rule" and row.entry.itemID == H.SILK then ruleRow = row end
    end
    t.ok(ruleRow, "silk rule row reached by scrolling")
    ruleRow.remove:Click()
    t.eq(#w.popups, 1, "removing a rule asks first")
    t.ok(w.popups[1].text:find("Bolt of Silk Cloth") or w.popups[1].text:find("Silk Cloth"), "names the rule: " .. w.popups[1].text)
    table.remove(w.popups) -- Keep
    t.ok(CF.Routes:Rules().items[H.SILK], "Keep: rule stays")
    ruleRow.remove:Click()
    H.AcceptPopup(w)
    t.ok(not CF.Routes:Rules().items[H.SILK], "Remove: rule gone")
    local catRow
    for i = 1, 11 do
        local row = w.env["CourierForeverRouteRow" .. i]
        if row:IsShown() and row.entry and row.entry.kind == "rule" and row.entry.cat then catRow = row end
    end
    w.shift = true
    catRow.remove:Click()
    w.shift = false
    t.eq(#w.popups, 0, "Shift-click: no confirmation")
    local cats = 0
    for _ in pairs(CF.Routes:Rules().cats) do cats = cats + 1 end
    t.eq(cats, 4, "one category rule gone at once")
    local bad = {}
    for k, v in pairs(CF.L) do
        if type(v) == "string" and v:find("[\224-\239]") then bad[#bad + 1] = k end
    end
    t.eq(table.concat(bad, ", "), "", "no locale string uses characters outside Latin-1")

    t.eq(#w.violations, 0, "no violations")
end
