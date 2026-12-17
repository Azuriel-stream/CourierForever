-- Fake mailbox + bags for CourierForever wowsim tests (require("helpers")).
-- Models what Courier relies on [in-game 2026-12-05]: inbox reads by index, TakeInboxItem (async, items land in the
-- bags, an emptied mail disappears so later mail numbers shift), attach from the cursor, SendMail (async success).
local H = {}

H.SILK, H.TIN, H.FADE, H.BOX = 4306, 2771, 3818, 4634
H.FEATHER, H.CLAW = 4776, 8146 -- small stacks [data: ItemSparse Stackable 10 / 5]
H.NAMES = { [4306] = "Silk Cloth", [2771] = "Tin Ore", [3818] = "Fadeleaf", [4634] = "Iron Lockbox",
            [4776] = "Long Tail Feather", [8146] = "Wicked Claw" }
H.STACK = { [4306] = 20, [2771] = 20, [3818] = 20, [4634] = 1, [4776] = 10, [8146] = 5 }
H.CLASS = { [4306] = { 7, 5 }, [2771] = { 7, 7 }, [3818] = { 7, 9 }, [4634] = { 15, 0 } }
H.ME = "Banky Vault"

local function Link(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[" .. H.NAMES[id] .. "]|h|r" end

-- opts: mails = { { days =, cod =, gm =, money =, items = { {id, count}, ... } }, ... }, slots = backpack size,
--       bagItems = { {id, count, bound}, ... }, money = copper, takeFails = true (server refuses takes),
--       bank = { [bagIndex] = { size =, items = { {id, count, bound}, ... } } } (readable only while open)
function H.Install(s, opts)
    opts = opts or {}
    local env = s.env
    local m = { mails = {}, bags = {}, attach = {}, cursor = nil, sent = {}, takes = {}, moneyTakes = {},
                money = opts.money or 100000, pending = false }
    s.mailbox = m
    s.units.player.name, s.units.player.surname = "Banky", "Vault"
    env.GetNormalizedRealmName = function() return "Realm" end
    if opts.alts then
        local chars = { [H.ME] = { faction = "Alliance", class = "WARRIOR" } }
        for _, a in ipairs(opts.alts) do chars[a[1]] = { faction = a[2] or "Alliance", class = a[3] or "MAGE" } end
        env.CourierForeverDB = { characters = { Realm = chars } }
    end

    for _, x in ipairs(opts.mails or {}) do
        local mail = { days = x.days or 30, cod = x.cod or 0, gm = x.gm or false, money = x.money or 0, items = {} }
        for j, it in ipairs(x.items or {}) do mail.items[j] = { id = it[1], count = it[2] } end
        table.insert(m.mails, mail)
    end
    for b = 0, 4 do m.bags[b] = { size = (b == 0) and (opts.slots or 16) or 0 } end
    m.bankOpen = false
    for b, def in pairs(opts.bank or {}) do
        m.bags[b] = { size = def.size or 28, bank = true }
        for slot, it in ipairs(def.items or {}) do m.bags[b][slot] = { id = it[1], count = it[2], bound = it[3] } end
    end

    -- A taken mail stack joins a partial stack only if it fits there whole, else it takes a free slot
    -- [in-game, user 2026-12-08: taken stacks end up as 12, 17, 16, 9 of a 20-stack item].
    local function Place(id, count, bound)
        local bag = m.bags[0]
        for slot = 1, bag.size do
            local st = bag[slot]
            if st and st.id == id and not st.locked and not st.bound == not bound
                and st.count + count <= H.STACK[id] then
                st.count = st.count + count
                return true
            end
        end
        for slot = 1, bag.size do
            if not bag[slot] then
                bag[slot] = { id = id, count = count, bound = bound }
                local used = 0
                for k = 1, bag.size do if bag[k] then used = used + 1 end end
                m.maxUsed = math.max(m.maxUsed or 0, used)
                return true
            end
        end
        return false
    end
    for _, it in ipairs(opts.bagItems or {}) do Place(it[1], it[2], it[3]) end
    H.Place = Place

    env.GetInboxNumItems = function() return #m.mails, math.max(#m.mails, opts.total or 0) end
    env.GetInboxHeaderInfo = function(i)
        local x = m.mails[i]
        if not x then return end
        local n = 0
        for j = 1, 16 do if x.items[j] then n = n + 1 end end
        return nil, nil, "Alt", "Stuff", x.money, x.cod, x.days, n > 0 and n or nil, true, false, false, true, x.gm
    end
    env.GetInboxItem = function(i, j)
        local it = m.mails[i] and m.mails[i].items[j]
        if not it then return end
        return H.NAMES[it.id], it.id, 1000 + it.id, it.count, 1, true, false
    end
    env.GetInboxItemLink = function(i, j)
        local it = m.mails[i] and m.mails[i].items[j]
        return it and Link(it.id) or nil
    end
    -- Like the live client: the stack lands in the bags first (0.3 s), the inbox data still shows it until the
    -- MAIL_INBOX_UPDATE (0.6 s), and an emptied mail is deleted a moment later (1.0 s), which renumbers the mails
    -- after it. A take aimed at a stack already on its way does nothing.
    env.TakeInboxItem = function(i, j)
        local x = m.mails[i]
        local it = x and x.items[j]
        table.insert(m.takes, { mail = i, att = j, id = it and it.id, count = it and it.count })
        if not it or it.taking then return end
        if (opts.ignoreTakes or 0) > 0 then        -- the server drops this request: nothing happens
            opts.ignoreTakes = opts.ignoreTakes - 1
            return
        end
        if opts.misroute then                       -- mail numbers shifted: the server hands over the next mail's item
            opts.misroute = nil
            x = m.mails[i + 1]
            j = x and next(x.items)
            it = x and x.items[j]
            if not it then return end
        end
        it.taking = true
        m.pending = true
        env.C_Timer.After(0.3, function()
            m.pending = false
            if opts.takeFails or not Place(it.id, it.count) then
                it.taking = nil
                s:Fire("UI_ERROR_MESSAGE", 1, "Inventory is full.")
                s:Fire("MAIL_FAILED", it.id)
                return
            end
            s:Fire("BAG_UPDATE_DELAYED")
        end)
        env.C_Timer.After(0.6, function()
            if not it.taking then return end
            x.items[j] = nil
            s:Fire("MAIL_INBOX_UPDATE")
            if not next(x.items) and x.money == 0 then
                env.C_Timer.After(0.4, function()
                    for k, mm in ipairs(m.mails) do if mm == x then table.remove(m.mails, k) break end end
                    s:Fire("MAIL_INBOX_UPDATE")
                end)
            end
        end)
    end
    -- Gold: same timing as items; a mail left with nothing is deleted.
    env.TakeInboxMoney = function(i)
        local x = m.mails[i]
        table.insert(m.moneyTakes, { mail = i, money = x and x.money })
        if not x or x.money == 0 or x.takingMoney then return end
        x.takingMoney = true
        m.pending = true
        env.C_Timer.After(0.3, function()
            m.pending = false
            m.money = m.money + x.money
            s:Fire("PLAYER_MONEY")
        end)
        env.C_Timer.After(0.6, function()
            x.money, x.takingMoney = 0, nil
            s:Fire("MAIL_INBOX_UPDATE")
            if not next(x.items) then
                env.C_Timer.After(0.4, function()
                    for k, mm in ipairs(m.mails) do if mm == x then table.remove(m.mails, k) break end end
                    s:Fire("MAIL_INBOX_UPDATE")
                end)
            end
        end)
    end
    -- More mail than the server sent: opts.total (> #mails); the server allows a fetch when m.canCheck is true.
    m.canCheck, m.checkWait, m.checks = false, 42, 0
    env.C_Mail = {
        IsCommandPending = function() return m.pending end,
        HasInboxMoney = function(i) return m.mails[i] ~= nil and m.mails[i].money > 0 end,
        CanCheckInbox = function() return m.canCheck, m.canCheck and 0 or m.checkWait end,
    }
    env.CheckInbox = function() m.checks = m.checks + 1 end

    local function Readable(b) return m.bags[b] ~= nil and (not m.bags[b].bank or m.bankOpen) end
    env.C_Container.GetContainerNumSlots = function(b) return Readable(b) and m.bags[b].size or 0 end
    env.C_Container.GetContainerNumFreeSlots = function(b)
        local bag, n = m.bags[b], 0
        if not bag then return 0, 0 end
        for slot = 1, bag.size do if not bag[slot] then n = n + 1 end end
        return n, 0
    end
    env.C_Container.GetContainerItemInfo = function(b, slot)
        local st = Readable(b) and m.bags[b][slot]
        if not st then return nil end
        return { itemID = st.id, stackCount = st.count, isLocked = st.locked or false, hyperlink = Link(st.id),
                 isBound = st.bound or false, itemName = H.NAMES[st.id], iconFileID = 1000 + st.id, quality = 1 }
    end
    m.moves = {}
    -- With an item on the cursor: drop it there. An empty slot takes it; the same item merges if it all fits
    -- (both stacks stay locked a moment, like the client); anything else does nothing (the item stays on the cursor).
    local function Drop(b, slot)
        local c, bag = m.cursor, m.bags[b]
        local st = bag and bag[slot]
        local src = c.st
        if st == src then
            env.ClearCursor()
            return
        end
        if not st then
            bag[slot] = { id = src.id, count = c.count, bound = src.bound, locked = true }
            st = bag[slot]
        elseif st.id == src.id and not st.locked and not st.bound == not src.bound
            and st.count + c.count <= H.STACK[st.id] then
            st.count = st.count + c.count
            st.locked = true
        else
            return
        end
        src.count = src.count - c.count
        if src.count <= 0 then
            for bb, bg in pairs(m.bags) do
                for k = 1, bg.size do if bg[k] == src then bg[k] = nil end end
            end
        end
        table.insert(m.moves, { to = { b, slot }, count = c.count })
        m.cursor = nil
        env.C_Timer.After(0.2, function()
            src.locked, st.locked = false, false
            s:Fire("BAG_UPDATE_DELAYED")
        end)
    end
    env.C_Container.PickupContainerItem = function(b, slot)
        if m.cursor then return Drop(b, slot) end
        local st = Readable(b) and m.bags[b][slot]
        if not st or st.locked then return end
        st.locked = true
        m.cursor = { st = st, count = st.count }
    end
    env.C_Container.SplitContainerItem = function(b, slot, n)
        local st = m.bags[b] and m.bags[b][slot]
        if m.cursor or not st or st.locked or n >= st.count then return end
        st.locked = true
        m.cursor = { st = st, count = n }
    end
    env.ClearCursor = function()
        if m.cursor then m.cursor.st.locked = false end
        m.cursor = nil
    end
    env.C_Bank = {
        CanViewBank = function(kind) return kind == 0 and m.bankOpen end,
        FetchBankLockedReason = function() return nil end,
    }
    env.CursorHasItem = function() return m.cursor ~= nil end
    env.ClickSendMailItemButton = function(i, clear)
        if clear then
            if m.attach[i] then m.attach[i].st.locked = false end
            m.attach[i] = nil
        elseif m.cursor and not m.attach[i] then
            -- Like the client: a split on the cursor attaches the whole stack it came from [in-game 2026-12-08]
            m.attach[i] = { st = m.cursor.st, count = m.cursor.st.count }
            m.cursor = nil
        end
    end
    env.HasSendMailItem = function(i) return m.attach[i] ~= nil end
    env.GetSendMailPrice = function()
        local n = 0
        for _ in pairs(m.attach) do n = n + 1 end
        return 30 * n
    end
    env.GetMoney = function() return m.money end
    env.SendMail = function(to, subject)
        local items, price = {}, env.GetSendMailPrice()
        for _, a in pairs(m.attach) do
            items[a.st.id] = (items[a.st.id] or 0) + a.count
        end
        table.insert(m.sent, { to = to, subject = subject, items = items, stacks = price / 30 })
        m.pending = true
        -- Like the live client: MAIL_SEND_SUCCESS comes while the sent stacks are still in their bag slots; they
        -- leave a moment later [in-game 2026-12-17]. opts.sentStuck keeps them there (never leave).
        local sent = m.attach
        m.attach = {}
        env.C_Timer.After(0.5, function()
            m.pending = false
            m.money = m.money - price
            s:Fire("MAIL_SEND_SUCCESS")
        end)
        if opts.sentStuck then return end
        env.C_Timer.After(0.8, function()
            for _, a in pairs(sent) do
                a.st.count = a.st.count - a.count
                a.st.locked = false
                if a.st.count <= 0 then
                    for slot = 1, m.bags[0].size do if m.bags[0][slot] == a.st then m.bags[0][slot] = nil end end
                end
            end
            s:Fire("BAG_UPDATE_DELAYED")
        end)
    end

    env.C_Item.GetItemMaxStackSizeByID = function(id) return H.STACK[id] end
    env.C_Item.GetItemFamily = function() return 0 end
    env.C_Item.GetItemInfoInstant = function(id)
        local c = H.CLASS[id] or { 15, 0 }
        return id, "", "", "", 1000 + id, c[1], c[2]
    end

    -- Blizzard's mail frame: two pages switched by the tabs
    -- Confirmation popups are recorded (H.AcceptPopup runs the shown one); Shift is up unless s.shift is set
    s.popups = {}
    env.StaticPopup_Show = function(which, a1, a2, data)
        table.insert(s.popups, { which = which, text = a1, text2 = a2, data = data })
    end
    env.IsShiftKeyDown = function() return s.shift == true end

    env.MailFrame = s:CreateFrame("Frame", "MailFrame")
    env.MailFrame:Hide()
    env.InboxFrame = s:CreateFrame("Frame", "InboxFrame", env.MailFrame)
    env.SendMailFrame = s:CreateFrame("Frame", "SendMailFrame", env.MailFrame)
    env.SendMailFrame:Hide()
    env.MailFrameTab1 = s:CreateFrame("Button", "MailFrameTab1", env.MailFrame)
    env.MailFrameTab1:SetScript("OnClick", function() env.InboxFrame:Show(); env.SendMailFrame:Hide() end)
    env.OpenMailFrame = s:CreateFrame("Frame", "OpenMailFrame")
    env.OpenMailFrame:Hide()
    env.MailFrameTab2 = s:CreateFrame("Button", "MailFrameTab2", env.MailFrame)
    env.MailFrameTab2:SetScript("OnClick", function() env.InboxFrame:Hide(); env.SendMailFrame:Show() end)
    return m
end

-- Press the first button of the newest confirmation popup; returns its text.
function H.AcceptPopup(s)
    local p = table.remove(s.popups)
    if not p then return nil end
    local d = s.env.StaticPopupDialogs[p.which]
    d.OnAccept(nil, p.data)
    return p.text
end

function H.OpenMailbox(s)
    s.env.MailFrame:Show()
    s.env.InboxFrame:Show()
    s:Fire("MAIL_SHOW")
    s:Fire("MAIL_INBOX_UPDATE")
    s:Advance(0.2)
end

function H.OpenBank(s)
    s.mailbox.bankOpen = true
    s:Fire("BANKFRAME_OPENED")
    s:Advance(0.6)
end

function H.CloseBank(s)
    s:Fire("BANKFRAME_CLOSED")
    s.mailbox.bankOpen = false
end

-- Stacks of an item in the backpack, sorted: { 12, 17, ... }
function H.Stacks(m, id)
    local list = {}
    for slot = 1, m.bags[0].size do
        local st = m.bags[0][slot]
        if st and st.id == id then list[#list + 1] = st.count end
    end
    table.sort(list)
    return list
end

function H.CloseMailbox(s)
    s.env.MailFrame:Hide()
    s:Fire("MAIL_CLOSED")
end

-- The row showing an item (nil if not on screen)
function H.Row(s, itemID)
    local i = 1
    while rawget(s.env, "CourierForeverRow" .. i) do
        local row = s.env["CourierForeverRow" .. i]
        if row.group and row.group.itemID == itemID and row:IsShown() then return row end
        i = i + 1
    end
end

function H.Win(s) return rawget(s.env, "CourierForeverWindow") end

function H.BagCount(m, id)
    local n = 0
    for slot = 1, m.bags[0].size do
        local st = m.bags[0][slot]
        if st and st.id == id then n = n + st.count end
    end
    return n
end

function H.InboxCount(m, id)
    local n = 0
    for _, x in ipairs(m.mails) do
        for _, it in pairs(x.items) do if it.id == id then n = n + it.count end end
    end
    return n
end

return H
