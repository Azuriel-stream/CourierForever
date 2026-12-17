local ADDON_NAME, CF = ...

-- v0.8.0: "Order reagents" on the profession window (Forever loads Retail's ProfessionsFrame with Camelot art [docs]).
-- For N crafts of the selected recipe (N = Courier's own count box beside the button: Blizzard's craft-count box stops
-- at what can be crafted now, 0 without reagents [in-game 2026-12-17]) it orders, from your other characters, only
-- what this character is missing (user decision 2026-12-17): reagents × N minus what it holds anywhere (bags, bank,
-- mailbox as last seen, Courier mail on its way) minus what its open orders already ask for.
-- Reagents come from C_TradeSkillUI.GetRecipeSchematic(recipeID, false).reagentSlotSchematics [docs]: required slots,
-- first reagent's itemID, quantityRequired per craft. Blizzard's frames are only read, never changed.
local R = CF:RegisterModule("Reagents")
local Utils = CF.Utils
local L = CF.L

local button, countBox

local function OpenRemaining(itemID)
    for _, o in ipairs(CF.Orders:Open()) do
        if o.itemID == itemID and Utils.SameName(o.requester, CF.me) then return CF.Orders:Remaining(o) end
    end
    return 0
end

-- { { itemID =, name =, need =, have =, ordered =, add = }, ... } for `crafts` crafts, or nil if the recipe can't be read.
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
        e.add = math.max(0, e.need - e.have - e.ordered)
    end
    return list, schematic.name
end

-- Order what's missing; returns the number of items ordered (chat says what happened either way).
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
    if #placed == 0 then
        CF:Print(L["REAGENTS_ENOUGH"], crafts, recipe or "?")
    else
        CF:Print(L["REAGENTS_ORDERED"], crafts, recipe or "?", table.concat(placed, ", "))
    end
    -- v0.9.0: a reagent nobody has that you can make yourself
    for _, e in ipairs(list) do
        local o
        for _, x in ipairs(CF.Orders:Open()) do
            if x.itemID == e.itemID and Utils.SameName(x.requester, CF.me) then o = x end
        end
        local s = o and CF.Crafts:Suggest(o)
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
        R:Order(recipeID, crafts)
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L["REAGENTS_BTN"])
        local recipeID, crafts = R:Selected()
        local list = recipeID and R:Plan(recipeID, crafts)
        GameTooltip:AddLine(string.format(L["REAGENTS_TIP"], crafts), 1, 1, 1, true)
        for _, e in ipairs(list or {}) do
            local right = e.add > 0 and string.format(L["REAGENTS_TIP_ORDER"], e.add) or L["REAGENTS_TIP_OK"]
            GameTooltip:AddDoubleLine(string.format("%s %d / %d", e.name, math.min(e.have + e.ordered, e.need), e.need),
                right, 0.9, 0.9, 0.9, e.add > 0 and 1 or 0.4, e.add > 0 and 0.82 or 1, e.add > 0 and 0 or 0.4)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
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
