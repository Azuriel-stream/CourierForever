local ADDON_NAME, CF = ...

-- v0.8.0: "Order reagents" on the profession window (Forever loads Retail's ProfessionsFrame with Camelot art [docs]).
-- For N crafts of the selected recipe (N = Courier's own count box beside the button: Blizzard's craft-count box stops
-- at what can be crafted now, 0 without reagents [in-game 2026-12-17]) it orders, from your other characters, only
-- what this character is missing (user decision 2026-12-17): reagents × N minus what it holds anywhere (bags, bank,
-- mailbox as last seen, Courier mail on its way) minus what its open orders already ask for.
-- Reagents come from C_TradeSkillUI.GetRecipeSchematic(recipeID, false).reagentSlotSchematics [docs]: required slots,
-- first reagent's itemID, quantityRequired per craft. Blizzard's frames are only read, never changed.
-- v0.12.0 (user 2026-12-25: "a recipe might have 3 ingredients and I only need to order 1"): the button opens a
-- checklist beside the window; unticked reagents (vendor items) are remembered for every recipe (Crafts:SetSkipped,
-- also used by Craft on the Orders tab). Shift-click orders the ticked ones without the list.
local R = CF:RegisterModule("Reagents")
local Utils = CF.Utils
local Kit = CF.Kit
local C = Kit.C
local L = CF.L

local WIDTH = 320
local BANNER_H = 44
local ROW_H = 34
local DOCK_X = 44         -- the profession tabs hang off the window's right edge (Camelot ProfessionsFrame, as the bank)

local button, countBox, panel
local rows = {}

local function OpenRemaining(itemID)
    for _, o in ipairs(CF.Orders:Open()) do
        if o.itemID == itemID and Utils.SameName(o.requester, CF.me) then return CF.Orders:Remaining(o) end
    end
    return 0
end

-- { { itemID =, name =, need =, have =, ordered =, missing =, skip =, add = }, ... } for `crafts` crafts, or nil if the recipe can't be read.
function R:Plan(recipeID, crafts)
    if not (recipeID and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then return nil end
    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table" then return nil end
    local list, byID = {}, {}
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        local r = slot.required and slot.reagents and slot.reagents[1]
        local id = r and r.itemID
        if id and (slot.quantityRequired or 0) > 0 then
            local e = byID[id]
            if not e then
                local info = CF.Inventory:ItemInfo(id)
                e = { itemID = id, name = info.n, icon = info.i, link = info.l, quality = info.q, need = 0 }
                byID[id] = e
                list[#list + 1] = e
            end
            e.need = e.need + slot.quantityRequired * crafts
        end
    end
    for _, e in ipairs(list) do
        e.have = CF.Stock:Have(CF.me, e.itemID)
        e.ordered = OpenRemaining(e.itemID)
        CF.Crafts:Fill(e)
    end
    return list, schematic.name
end

-- Order what's missing and ticked; returns the number of items ordered (chat says what happened either way).
function R:Order(recipeID, crafts)
    if not CF.me then return 0 end
    local list, recipe = self:Plan(recipeID, crafts)
    if not list or #list == 0 then
        CF:Print(L["REAGENTS_NONE"])
        return 0
    end
    local placed = {}
    for _, e in ipairs(list) do
        if e.add > 0 then
            CF.Orders:Add(e, e.add)
            placed[#placed + 1] = string.format("%s ×%d", e.name, e.add)
        end
    end
    local skipped = CF.Crafts:SkippedText(list)
    if #placed > 0 then
        CF:Print(L["REAGENTS_ORDERED"], crafts, recipe or "?", table.concat(placed, ", "))
    elseif not skipped then
        CF:Print(L["REAGENTS_ENOUGH"], crafts, recipe or "?")
    end
    if skipped then CF:Print(L["REAGENTS_SKIPPED"], skipped) end
    -- v0.9.0: a reagent nobody has that you can make yourself
    for _, e in ipairs(list) do
        local o
        for _, x in ipairs(CF.Orders:Open()) do
            if x.itemID == e.itemID and Utils.SameName(x.requester, CF.me) then o = x end
        end
        local s = o and not e.skip and CF.Crafts:Suggest(o)
        if s then
            CF:Print(L["CRAFT_NOTICE"], s.short, e.name, s.self and L["CRAFT_YOU"] or s.crafter, s.prof or "?",
                CF.Crafts:ReagentsText(s))
        end
    end
    return #placed
end

---------------------------------------------------------------------------------------------------
-- The button
---------------------------------------------------------------------------------------------------
local function Page()
    local f = ProfessionsFrame
    return type(f) == "table" and type(f.CraftingPage) == "table" and f.CraftingPage or nil
end

function R:Crafts()
    local n = countBox and tonumber(countBox:GetText())
    return (n and n >= 1) and math.floor(n) or 1
end

-- Selected recipe (Blizzard's crafting page) and craft count (Courier's box).
function R:Selected()
    local page = Page()
    if not page or type(page.SchematicForm) ~= "table" or type(page.SchematicForm.GetRecipeInfo) ~= "function" then
        return nil
    end
    local ok, info = pcall(page.SchematicForm.GetRecipeInfo, page.SchematicForm)
    local recipeID = ok and type(info) == "table" and info.recipeID or nil
    return recipeID, self:Crafts()
end

---------------------------------------------------------------------------------------------------
-- The checklist
---------------------------------------------------------------------------------------------------
local function BuildRow(i)
    local row = CreateFrame("Button", "CourierForeverReagentRow" .. i, panel)
    row:SetSize(WIDTH - 16, ROW_H - 2)
    row:SetPoint("TOPLEFT", 8, -BANNER_H - 30 - (i - 1) * ROW_H)
    Kit.Fill(row, C.hover, "HIGHLIGHT")
    local function Toggle()
        local e = row.entry
        if e and e.missing > 0 then CF.Crafts:SetSkipped(e.itemID, not e.skip) end
    end
    row.check = Kit.Check(row, "CourierForeverReagentRow" .. i .. "Check", Toggle)
    row.check:SetPoint("LEFT", 4, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 28, 0)
    row.state = Kit.Text(row, 11)
    row.state:SetPoint("TOPRIGHT", row, "TOPRIGHT", -4, -4)
    row.state:SetWidth(80)
    row.state:SetJustifyH("RIGHT")
    row.state:SetWordWrap(false)
    row.count = Kit.Text(row, 10, C.muted)
    row.count:SetPoint("TOPRIGHT", row.state, "BOTTOMRIGHT", 0, -2)
    row.name = Kit.Text(row, 12)
    row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 2)
    row.name:SetPoint("RIGHT", row, "RIGHT", -90, 0)
    row.name:SetWordWrap(false)
    row.held = Kit.Text(row, 10, C.muted)
    row.held:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
    row.held:SetPoint("RIGHT", row, "RIGHT", -90, 0)
    row.held:SetWordWrap(false)
    row:SetScript("OnClick", Toggle)
    row:SetScript("OnEnter", function(self)
        local e = self.entry
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if e.link then GameTooltip:SetHyperlink(e.link) else GameTooltip:SetText(e.name) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = row
    return row
end

local function BuildPanel(form)
    -- a child of the recipe page: closes with the window and with a switch to another page
    panel = CreateFrame("Frame", "CourierForeverReagentsPanel", form)
    panel:Hide()
    panel:SetWidth(WIDTH)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:SetPoint("TOPLEFT", ProfessionsFrame, "TOPRIGHT", DOCK_X, 0)
    panel:SetScript("OnHide", function(self) self:Hide() end) -- the window closed: don't come back with it
    Kit.Fill(panel, C.bg)
    Kit.Border(panel, C.goldDim, "OVERLAY")

    local banner = CreateFrame("Frame", nil, panel)
    banner:SetPoint("TOPLEFT", 1, -1)
    banner:SetPoint("TOPRIGHT", -1, -1)
    banner:SetHeight(BANNER_H)
    Kit.Gradient(Kit.Fill(banner, C.bannerBot), "VERTICAL", C.bannerBot, C.bannerTop)
    local logo = banner:CreateTexture(nil, "ARTWORK")
    logo:SetSize(30, 30)
    logo:SetPoint("LEFT", 8, 0)
    logo:SetTexture(Kit.MEDIA .. "icon")
    local title = Kit.Text(banner, 16, C.goldText)
    title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 8, -1)
    title:SetText(L["ADDON_TITLE"])
    local sub = Kit.Text(banner, 10, C.muted)
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 1, -2)
    sub:SetText(L["REAGENTS_BTN"])
    local close = CreateFrame("Button", "CourierForeverReagentsClose", banner, "UIPanelCloseButtonNoScripts")
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() panel:Hide() end)

    panel.head = Kit.Text(panel, 12, C.goldText)
    panel.head:SetPoint("TOPLEFT", 12, -BANNER_H - 10)
    panel.head:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
    panel.head:SetWordWrap(false)
    panel.order = Kit.Button(panel, "", 130, function()
        local recipeID = panel.recipeID
        panel:Hide()
        R:Order(recipeID, R:Crafts()) -- the recipe shown on the list
    end, "CourierForeverReagentsOrder")
    panel.order:SetPoint("BOTTOMRIGHT", -10, 10)
    Kit.Tooltip(panel.order, L["REAGENTS_BTN"], L["REAGENTS_ORDER_TIP"])
    panel.note = Kit.Text(panel, 10, C.muted)
    panel.note:SetPoint("BOTTOMLEFT", 12, 10)
    panel.note:SetWidth(WIDTH - 164)
    panel.note:SetText(L["REAGENTS_NOTE"])
end

-- Redraw the open checklist for the selected recipe (closes when no recipe is selected).
function R:Refresh()
    if not (panel and panel:IsShown()) then return end
    local recipeID, crafts = self:Selected()
    local list, recipe = self:Plan(recipeID, crafts)
    if not list or #list == 0 then
        panel:Hide()
        return
    end
    panel.recipeID = recipeID
    panel.head:SetText(string.format(L["REAGENTS_FOR"], recipe or "?", crafts))
    local ticked = 0
    for i = 1, math.max(#list, #rows) do
        local row, e = rows[i] or BuildRow(i), list[i]
        row.entry = e or false
        row:SetShown(e ~= nil)
        if e then
            row.icon:SetTexture(e.icon or select(5, C_Item.GetItemInfoInstant(e.itemID)))
            row.name:SetText(e.name)
            row.name:SetTextColor(Utils.QualityColor(e.quality))
            local holders = CF.Crafts.HoldersText(CF.me, e.itemID)
            row.held:SetText(holders ~= "" and holders or L["REAGENTS_NOBODY"])
            local state, r, g, b = CF.Crafts:StateText(e)
            row.state:SetText(state)
            row.state:SetTextColor(r, g, b)
            row.count:SetText(string.format("%d / %d", math.min(e.have + e.ordered, e.need), e.need))
            row.check:SetShown(e.missing > 0) -- nothing to choose when there's enough
            row.check:SetChecked(not e.skip)
            row:SetAlpha(e.add > 0 and 1 or 0.6)
            if e.add > 0 then ticked = ticked + 1 end
        end
    end
    panel.order:SetLabel(string.format(L["REAGENTS_ORDER_N"], ticked))
    panel.order:SetActive(ticked > 0)
    panel:SetHeight(BANNER_H + 30 + #list * ROW_H + 50)
end

-- The button: open the checklist (or close it). Nothing missing: say so in chat instead.
function R:Toggle()
    if panel:IsShown() then
        panel:Hide()
        return
    end
    local recipeID, crafts = self:Selected()
    local list = self:Plan(recipeID, crafts)
    local missing = false
    for _, e in ipairs(list or {}) do missing = missing or e.missing > 0 end
    if not missing then
        self:Order(recipeID, crafts)
        return
    end
    panel:Show()
    self:Refresh()
end

function R:Build()
    if button then return end
    local page = Page()
    local form = page and page.SchematicForm
    if type(form) ~= "table" or type(form.GetObjectType) ~= "function" then return end
    button = CreateFrame("Button", "CourierForeverReagents", form, "UIPanelButtonTemplate")
    button:SetSize(120, 22)
    button:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 12, 8)
    button:SetText(L["REAGENTS_BTN"])
    local times = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    times:SetPoint("LEFT", button, "RIGHT", 6, 0)
    times:SetText("×")
    countBox = CreateFrame("EditBox", "CourierForeverReagentsCount", form, "InputBoxTemplate")
    countBox:SetSize(34, 20)
    countBox:SetPoint("LEFT", times, "RIGHT", 8, 0)
    countBox:SetAutoFocus(false)
    countBox:SetNumeric(true)
    countBox:SetMaxLetters(3)
    countBox:SetJustifyH("CENTER")
    countBox:SetText("1")
    countBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    countBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    countBox:SetScript("OnEditFocusLost", function(self) self:SetText(tostring(R:Crafts())) end)
    countBox:HookScript("OnTextChanged", function() R:Refresh() end)
    countBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L["REAGENTS_COUNT"])
        GameTooltip:AddLine(L["REAGENTS_COUNT_TIP"], 1, 1, 1, true)
        GameTooltip:Show()
    end)
    countBox:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:SetScript("OnClick", function()
        local recipeID, crafts = R:Selected()
        if not recipeID then
            CF:Print(L["REAGENTS_NONE"])
            return
        end
        if IsShiftKeyDown() then
            panel:Hide()
            R:Order(recipeID, crafts)
        else
            R:Toggle()
        end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L["REAGENTS_BTN"])
        local recipeID, crafts = R:Selected()
        local list = recipeID and R:Plan(recipeID, crafts)
        GameTooltip:AddLine(string.format(L["REAGENTS_TIP"], crafts), 1, 1, 1, true)
        for _, e in ipairs(list or {}) do
            local state, r, g, b = CF.Crafts:StateText(e)
            GameTooltip:AddDoubleLine(string.format("%s %d / %d", e.name, math.min(e.have + e.ordered, e.need), e.need),
                state, 0.9, 0.9, 0.9, r, g, b)
        end
        GameTooltip:AddLine(L["REAGENTS_TIP_SHIFT"], 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    BuildPanel(form)
    -- another recipe selected: the open checklist follows
    if type(form.Init) == "function" then hooksecurefunc(form, "Init", function() pcall(R.Refresh, R) end) end
end

function R:OnInitialize()
    CF.Orders:OnChange(function() R:Refresh() end)
    CF.Inventory:OnChange(function() R:Refresh() end)
end

function R:OnEnable()
    local f = CreateFrame("Frame", "CF_ReagentsEvents")
    f:RegisterEvent("ADDON_LOADED")
    f:RegisterEvent("TRADE_SKILL_SHOW")
    f:SetScript("OnEvent", function(_, event, name)
        if event == "TRADE_SKILL_SHOW" or name == "Blizzard_Professions" then pcall(R.Build, R) end
    end)
    pcall(R.Build, R) -- already loaded (another addon opened it first)
end
