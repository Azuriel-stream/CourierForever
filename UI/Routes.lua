local ADDON_NAME, CF = ...

-- v0.11.0: the Routes tab of the Courier window. At a mailbox: the preview (what Send all sends where, and why), each
-- line with a target dropdown (picking saves an item rule); then the rules (item and category, × removes) and a row
-- to add a category rule. Away from a mailbox: the rules only. Send all sits in the window's footer (UI/Window.lua).
local P = CF:RegisterModule("RoutesUI")
local Kit = CF.Kit
local C = Kit.C
local L = CF.L

local ROWS, ROW_H, GAP = 11, 32, 2
local page, rows = nil, {}
local offset = 0
P.entries = {}
local addCat, addTo -- the "add a category rule" row's choices

local function CategoryLabel(key) return L["CAT_" .. key] end

-- Your other characters (+ "keep here"), for a target dropdown. candidates first (recipe users), marked.
local function TargetOptions(candidates)
    local list, seen = {}, {}
    for _, name in ipairs(candidates or {}) do
        list[#list + 1] = { key = name, label = name .. "  |cff888888" .. L["ROUTE_USES"] .. "|r", short = name }
        seen[name] = true
    end
    for _, r in ipairs(CF.Roster:GetRecipients()) do
        if r.own and not seen[r.name] then list[#list + 1] = { key = r.name, label = r.name } end
    end
    list[#list + 1] = { key = CF.Routes.KEEP, label = L["ROUTE_KEEP"], color = C.muted }
    return list
end

local function CategoryOptions()
    local list = {}
    for _, c in ipairs(CF.Categories) do
        if not c.hidden and c.key ~= "ALL" and c.key ~= "EXPIRING" then
            list[#list + 1] = { key = c.key, label = CategoryLabel(c.key) }
        end
    end
    return list
end

local WHY = { order = "ROUTE_WHY_ORDER", item = "ROUTE_WHY_ITEM", cat = "ROUTE_WHY_CAT", recipes = "ROUTE_WHY_RECIPES",
              choose = "ROUTE_WHY_CHOOSE", keep = "ROUTE_WHY_KEEP", keeprule = "ROUTE_WHY_KEEPRULE",
              none = "ROUTE_WHY_NONE" }

local function Who(name)
    if name == CF.Routes.KEEP then return L["ROUTE_KEEP"] end
    return name or "?"
end

---------------------------------------------------------------------------------------------------
-- Entries: { kind = header / line / rule / empty / add, ... }
---------------------------------------------------------------------------------------------------
local function BuildEntries()
    local list = {}
    if CF.Inbox.isOpen then
        local lines = CF.Routes:Preview()
        list[#list + 1] = { kind = "header", text = L["ROUTE_HEAD_PREVIEW"] }
        for _, l in ipairs(lines) do list[#list + 1] = { kind = "line", line = l } end
        if #lines == 0 then list[#list + 1] = { kind = "empty", text = L["ROUTE_EMPTY_MAIL"] } end
    end
    list[#list + 1] = { kind = "header", text = L["ROUTE_HEAD_RULES"] }
    local rules = CF.Routes:Rules()
    local items, cats = {}, {}
    for id, to in pairs(rules.items) do
        items[#items + 1] = { kind = "rule", itemID = id, to = to, name = CF.Inventory:ItemName(id) }
    end
    for key, to in pairs(rules.cats) do
        cats[#cats + 1] = { kind = "rule", cat = key, to = to, name = CategoryLabel(key) or key }
    end
    table.sort(items, function(a, b) return a.name < b.name end)
    table.sort(cats, function(a, b) return a.name < b.name end)
    for _, e in ipairs(items) do list[#list + 1] = e end
    for _, e in ipairs(cats) do list[#list + 1] = e end
    if #items + #cats == 0 then list[#list + 1] = { kind = "empty", text = L["ROUTE_EMPTY_RULES"] } end
    list[#list + 1] = { kind = "add" }
    return list
end

---------------------------------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------------------------------
local function Paint(row, e)
    row.entry = e
    for _, k in ipairs({ "check", "icon", "sub", "target", "fixed", "remove", "catDD", "toDD", "addBtn" }) do
        row[k]:Hide()
    end
    row.bg:SetShown(e.kind ~= "header" and e.kind ~= "empty")
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", 10, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -10, 0)
    Kit.SetTextColor(row.name, C.text)
    if e.kind == "header" then
        row.name:SetText(e.text)
        Kit.SetTextColor(row.name, C.goldText)
    elseif e.kind == "empty" then
        row.name:SetText(e.text)
        Kit.SetTextColor(row.name, C.muted)
    elseif e.kind == "line" then
        local l = e.line
        row.check:SetShown(l.send)
        row.check:SetChecked(l.on)
        row.icon:SetTexture(l.icon or select(5, C_Item.GetItemInfoInstant(l.itemID)))
        row.icon:Show()
        row.name:ClearAllPoints()
        row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
        row.name:SetPoint("RIGHT", row, "RIGHT", -150, 0)
        row.name:SetText(string.format("%s ×%d", l.name or "?", l.n))
        row.name:SetTextColor(CF.Utils.QualityColor(l.quality))
        row.sub:SetText(L[WHY[l.why]] or "")
        row.sub:Show()
        if l.why == "order" or l.why == "keep" then
            row.fixed:SetText(l.why == "keep" and L["ROUTE_STAYS"] or string.format(L["ROUTE_TO"], l.to))
            row.fixed:Show()
        else
            row.target:Show()
            row.target:Refresh()
        end
        row:SetAlpha(l.send and not l.on and 0.55 or 1)
        return
    elseif e.kind == "rule" then
        row.name:SetPoint("RIGHT", row, "RIGHT", -40, 0)
        -- no "→": the game font has no glyph for it (draws a box, in-game 2026-12-17); Latin-1 only
        row.name:SetText(string.format("%s%s  |cff888888»|r  %s", e.name or "?",
            e.cat and ("  |cff888888" .. L["ROUTE_CATEGORY"] .. "|r") or "", Who(e.to)))
        row.remove:Show()
    elseif e.kind == "add" then
        row.name:SetText("")
        row.catDD:Show()
        row.toDD:Show()
        row.addBtn:Show()
        row.catDD:Refresh()
        row.toDD:Refresh()
        row.addBtn:SetActive(addCat ~= nil and addTo ~= nil)
    end
    row:SetAlpha(1)
end

local function BuildRow(i)
    local row = CreateFrame("Frame", "CourierForeverRouteRow" .. i, page)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -10 - (i - 1) * (ROW_H + GAP))
    row:SetPoint("RIGHT", page, "RIGHT", -20, 0) -- room for the scroll bar
    row.bg = Kit.Fill(row, C.card)
    row.check = Kit.Check(row, "CourierForeverRouteRow" .. i .. "Check", function(on)
        local e = row.entry
        if e and e.line then CF.Routes:Toggle(e.line.key, on) end
    end)
    row.check:SetPoint("LEFT", 6, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 28, 0)
    row.name = Kit.Text(row, 12)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.sub = Kit.Text(row, 10, C.muted)
    row.sub:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 6, -2)
    row.sub:SetPoint("RIGHT", row, "RIGHT", -150, 0)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    row.fixed = Kit.Text(row, 12, C.goldText)
    row.fixed:SetPoint("RIGHT", -10, 0)
    row.fixed:SetWidth(136)
    row.fixed:SetJustifyH("RIGHT")
    row.fixed:SetWordWrap(false)
    -- target of a preview line: picking saves an item rule
    row.target = Kit.Dropdown(row, 136, function()
        local l = row.entry and row.entry.line
        return TargetOptions(l and l.candidates)
    end, function()
        local l = row.entry and row.entry.line
        return l and l.to
    end, function(key)
        local l = row.entry and row.entry.line
        if l then CF.Routes:SetItem(l.itemID, key) end
    end, "CourierForeverRouteRow" .. i .. "Target", 200)
    row.target:SetHeight(22)
    row.target:SetPoint("RIGHT", -6, 0)
    Kit.Tooltip(row.target, L["ROUTE_TARGET"], L["ROUTE_TARGET_TIP"])
    row.remove = Kit.Button(row, "×", 22, function()
        local e = row.entry
        if not e or e.kind ~= "rule" then return end
        -- asks first, like orders and stock rules; Shift-click removes at once
        CF.Window:Confirm(string.format(L["CONFIRM_ROUTE"], e.name or "?", Who(e.to)), function()
            if e.cat then CF.Routes:RemoveCat(e.cat) else CF.Routes:RemoveItem(e.itemID) end
        end)
    end, "CourierForeverRouteRow" .. i .. "Remove")
    row.remove:SetHeight(22)
    row.remove:SetPoint("RIGHT", -6, 0)
    row.remove:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["ROUTE_REMOVE_TIP"])
        GameTooltip:AddLine(L["CONFIRM_SHIFT_TIP"], 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    row.remove:HookScript("OnLeave", function() GameTooltip:Hide() end)
    -- add a category rule: [category] → [character] [Add]
    row.catDD = Kit.Dropdown(row, 140, CategoryOptions, function() return addCat end, function(key)
        addCat = key
        P:Update()
    end, "CourierForeverRouteAddCat", 160)
    row.catDD:SetHeight(22)
    row.catDD:SetPoint("LEFT", 6, 0)
    row.toDD = Kit.Dropdown(row, 150, function() return TargetOptions() end, function() return addTo end, function(key)
        addTo = key
        P:Update()
    end, "CourierForeverRouteAddTo", 200)
    row.toDD:SetHeight(22)
    row.toDD:SetPoint("LEFT", row.catDD, "RIGHT", 6, 0)
    row.addBtn = Kit.Button(row, L["ROUTE_ADD"], 60, function()
        if addCat and addTo then
            CF.Routes:SetCat(addCat, addTo)
            addCat, addTo = nil, nil
        end
    end, "CourierForeverRouteAdd")
    row.addBtn:SetHeight(22)
    row.addBtn:SetPoint("RIGHT", -6, 0)
    Kit.Tooltip(row.addBtn, L["ROUTE_ADD"], L["ROUTE_ADD_TIP"])
    rows[i] = row
end

function P:Build(parent)
    page = parent
    for i = 1, ROWS do BuildRow(i) end
    local function SetOffset(n)
        offset = math.max(0, math.floor(n + 0.5))
        P:Update()
    end
    page:EnableMouseWheel(true)
    page:SetScript("OnMouseWheel", function(_, delta) SetOffset(offset - delta * 2) end)
    P.scroll = Kit.ScrollBar(page, "CourierForeverRouteScrollBar", {
        Total = function() return #P.entries end,
        Shown = function() return ROWS end,
        Offset = function() return offset end,
        SetOffset = SetOffset,
    })
    P.scroll:SetPoint("TOPRIGHT", page, "TOPRIGHT", -7, -10)
    P.scroll:SetHeight(ROWS * (ROW_H + GAP) - GAP)
    P.scroll:Hide()
end

function P:Update()
    if not page then return end
    P.entries = BuildEntries()
    local maxOffset = math.max(0, #P.entries - ROWS)
    if offset > maxOffset then offset = maxOffset end
    P.scroll:Update()
    for i, row in ipairs(rows) do
        local e = P.entries[offset + i]
        if e then
            Paint(row, e)
            row:Show()
        else
            row.entry = nil
            row:Hide()
        end
    end
end

-- Footer text: what Send all would do (at a mailbox), else how routing works.
function P:FooterText()
    if not CF.Inbox.isOpen then return L["ROUTE_NOTE_AWAY"] end
    local q = CF.Routes.queue
    if q then return string.format(L["ROUTE_SENDING"], q.running or "...", q.i, #q.list) end
    local s = CF.Routes:Summary()
    if s.recipients == 0 then return L["ROUTE_NOTE_NONE"] end
    local text = string.format(L["ROUTE_SUMMARY"], s.units, s.recipients, s.mails, CF.Utils.Money(s.postage))
    if s.problem then text = text .. "\n|cffFF5555" .. s.problem .. "|r" end
    return text, s
end
