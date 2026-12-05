local ADDON_NAME, CF = ...

-- TEMPORARY probe. Settles how Courier may send mail on Forever:
--   SendMail() from /run is refused ("Interface action failed because of an AddOn" [in-game 2026-12-05]);
--   the wiki marks it #noscript (protected only when called from a macro script, since 9.1.5).
--   Test "click": SendMail from this addon's own button OnClick (a hardware event, addon code).
--   Test "timer": SendMail 2 s after the click, no hardware event (would allow batch sends).
-- Remove once the result is recorded in kb/api-migration.md#mail.

local Probe = CF:RegisterModule("SendProbe")
local L = CF.L

local frame
local currentTest -- "click" / "timer" while a send is in flight

local BACKPACK, FIRST_SLOT = 0, 1

local function Report(fmt, ...)
    CF:Print(fmt, ...)
end

local function FirstFreeAttachSlot()
    local max = ATTACHMENTS_MAX_SEND or 12
    for i = 1, max do
        if not HasSendMailItem(i) then return i end
    end
    return nil
end

-- Attach backpack slot 1 and call SendMail. Returns nothing; results arrive as events.
local function DoSend(test)
    if not (MailFrame and MailFrame:IsShown()) then
        Report(L["PROBE_NEED_MAILBOX"]); return
    end
    if not (SendMailFrame and SendMailFrame:IsShown()) then
        Report(L["PROBE_NEED_SENDTAB"]); return
    end
    local info = C_Container.GetContainerItemInfo(BACKPACK, FIRST_SLOT)
    if not info then
        Report(L["PROBE_NEED_ITEM"]); return
    end
    local slot = FirstFreeAttachSlot()
    if not slot then return end

    ClearCursor()
    C_Container.PickupContainerItem(BACKPACK, FIRST_SLOT)
    ClickSendMailItemButton(slot)

    local to = CF.db.probeRecipient
    currentTest = test
    Report(L["PROBE_CALLING"], test, tostring(info.hyperlink), to)
    local ok, err = pcall(SendMail, to, "Courier test (" .. test .. ")", "")
    if ok then
        Report(L["PROBE_RETURNED"], test)
    else
        Report(L["PROBE_LUA_ERROR"], test, tostring(err))
    end
end

local function OnEvent(_, event)
    if event == "MAIL_SEND_SUCCESS" then
        Report(L["PROBE_SUCCESS"], tostring(currentTest))
        currentTest = nil
    elseif event == "MAIL_FAILED" then
        Report(L["PROBE_FAILED"], tostring(currentTest))
        currentTest = nil
    elseif event == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then
        Report(L["PROBE_CONFIRM"], tostring(currentTest))
    elseif event == "MAIL_CLOSED" and frame then
        frame:Hide()
    end
end

local function BuildFrame()
    local f = CreateFrame("Frame", "CourierForeverProbeFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(220, 120)
    f:SetFrameStrata("HIGH")
    f.TitleText:SetText(L["PROBE_TITLE"])

    f.to = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.to:SetPoint("TOP", 0, -32)

    local click = CreateFrame("Button", "CourierForeverProbeClick", f, "UIPanelButtonTemplate")
    click:SetSize(180, 24)
    click:SetPoint("TOP", 0, -52)
    click:SetText(L["PROBE_BTN_CLICK"])
    click:SetScript("OnClick", function() DoSend("click") end)

    local timer = CreateFrame("Button", "CourierForeverProbeTimer", f, "UIPanelButtonTemplate")
    timer:SetSize(180, 24)
    timer:SetPoint("TOP", click, "BOTTOM", 0, -4)
    timer:SetText(L["PROBE_BTN_TIMER"])
    timer:SetScript("OnClick", function()
        Report(L["PROBE_TIMER_STARTED"])
        C_Timer.After(2, function() DoSend("timer") end)
    end)

    f:RegisterEvent("MAIL_SEND_SUCCESS")
    f:RegisterEvent("MAIL_FAILED")
    f:RegisterEvent("MAIL_CLOSED")
    pcall(f.RegisterEvent, f, "SECURE_TRANSFER_CONFIRM_SEND_MAIL")
    f:SetScript("OnEvent", OnEvent)

    table.insert(CF.blockedListeners, function(event, functionName)
        Report(L["PROBE_BLOCKED"], event, tostring(functionName), tostring(currentTest))
    end)
    return f
end

function Probe:Open(name)
    name = strtrim(name or "")
    if name ~= "" then CF.db.probeRecipient = name end
    if not CF.db.probeRecipient then
        Report(L["PROBE_NEED_NAME"]); return
    end
    if not (MailFrame and MailFrame:IsShown()) then
        Report(L["PROBE_NEED_MAILBOX"]); return
    end
    frame = frame or BuildFrame()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
    frame.to:SetText(string.format(L["PROBE_TO"], CF.db.probeRecipient))
    frame:Show()
end

function Probe:OnInitialize()
    CF:AddCommand("sendtest", function(rest) Probe:Open(rest) end)
end
