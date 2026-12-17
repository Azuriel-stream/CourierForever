local ADDON_NAME, CF = ...

-- Minimap button (as Bulwark's): drag along the minimap edge, click opens/closes Courier. Away from a mailbox
-- that's the mailbox snapshot, so you can check what's waiting without walking to a mailbox.
local Mini = CF:RegisterModule("MinimapButton")
local L, Kit = CF.L, CF.Kit
local button

local atan2 = math.atan2

local function Shape()
    local fn = rawget(_G, "GetMinimapShape")   -- defined by minimap addons, not by Blizzard
    if type(fn) == "function" then
        local ok, shape = pcall(fn)
        if ok and type(shape) == "string" then return shape end
    end
    return "ROUND"
end

local function Place()
    local angle = math.rad(CF.db.minimap.angle or 200)
    local x, y = math.cos(angle), math.sin(angle)
    local w = (Minimap:GetWidth() or 140) / 2
    local h = (Minimap:GetHeight() or 140) / 2
    if Shape() == "SQUARE" then
        local m = math.max(math.abs(x), math.abs(y))
        x, y = x / m * (w + 4), y / m * (h + 4)
    else
        x, y = x * (w + 10), y * (h + 10)
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function ShowTooltip(self)
    if self.dragging then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(L["ADDON_TITLE"], 1, 0.82, 0.38)
    GameTooltip:AddLine(L["MINIMAP_TIP_LEFT"], 1, 1, 1)
    GameTooltip:AddLine(L["MINIMAP_TIP_DRAG"], 0.6, 0.6, 0.6)
    -- Gold per character on this realm (v0.6.0)
    local list, total = CF.Inventory:GoldList()
    if #list > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L["MINIMAP_TIP_GOLD"], 1, 0.82, 0.38)
        for i, x in ipairs(list) do
            if i > 10 then break end
            GameTooltip:AddDoubleLine(CF.Inventory.ClassColored(x.name), CF.Utils.Money(x.money), 1, 1, 1, 1, 1, 1)
        end
        if #list > 1 then
            GameTooltip:AddDoubleLine(L["TIP_TOTAL"], CF.Utils.Money(total), 0.78, 0.63, 0.4, 1, 1, 1)
        end
    end
    GameTooltip:Show()
end

local function Create()
    button = CreateFrame("Button", "CourierForever_MinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel((Minimap:GetFrameLevel() or 0) + 8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("TOPLEFT", 6, -5)
    icon:SetTexture(Kit.MEDIA .. "minimap")
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    button:SetScript("OnClick", function() CF.Window:Toggle() end)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:SetScript("OnDragStart", function(self)
        self.dragging = true
        GameTooltip:Hide()
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local cx, cy = GetCursorPosition()
            if not (mx and my and scale and cx and cy) then return end
            CF.db.minimap.angle = math.deg(atan2(cy / scale - my, cx / scale - mx)) % 360
            Place()
        end)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self.dragging = false
    end)
    if Minimap.HookScript then Minimap:HookScript("OnSizeChanged", Place) end
    Place()
end

function Mini:SetEnabled(show)
    CF.db.minimap.hide = not show
    if show and not button and Minimap then Create() end
    if button then button:SetShown(show) end
end

function Mini:GetButton() return button end

function Mini:OnInitialize()
    CF:AddCommand("minimap", function(rest)
        rest = strtrim(rest or ""):lower()
        local show
        if rest == "on" then show = true elseif rest == "off" then show = false else show = CF.db.minimap.hide end
        Mini:SetEnabled(show)
        CF:Print(L["MINIMAP_SET"], show and L["ON"] or L["OFF"])
    end)
end

function Mini:OnEnable()
    if Minimap and not CF.db.minimap.hide then Create() end
end
