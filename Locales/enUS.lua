local ADDON_NAME, CF = ...

local L = CF:NewLocale("enUS")
if not L then return end

L["ADDON_LOADED"] = "v%s loaded. Type |cffFFFFFF/courier help|r."
L["UNKNOWN_COMMAND"] = "Unknown command. Type |cffFFFFFF/courier help|r."
L["HELP"] = "|cffFFFFFF/courier sendtest <name>|r send probe at the mailbox  "
    .. "|cffFFFFFF/courier status|r  |cffFFFFFF/courier debug|r last blocked action"
L["STATUS_HEADER"] = "Status:"
L["DEBUG_NONE"] = "No blocked action recorded."
L["DEBUG_LAST"] = "Last blocked action: %s, function %s"

-- Send probe (temporary: settles whether addon code may call SendMail on Forever)
L["PROBE_TITLE"] = "Courier send test"
L["PROBE_TO"] = "To: %s"
L["PROBE_BTN_CLICK"] = "Send now"
L["PROBE_BTN_TIMER"] = "Send in 2 s"
L["PROBE_NEED_NAME"] = "Usage: |cffFFFFFF/courier sendtest Firstname Surname|r (the recipient's full name)."
L["PROBE_NEED_MAILBOX"] = "Open a mailbox first."
L["PROBE_NEED_SENDTAB"] = "Switch to the Send Mail tab first."
L["PROBE_NEED_ITEM"] = "Put a cheap item in the top-left backpack slot first."
L["PROBE_CALLING"] = "Test %s: attached %s, calling SendMail to %s..."
L["PROBE_RETURNED"] = "Test %s: SendMail returned without a Lua error."
L["PROBE_LUA_ERROR"] = "Test %s: SendMail raised an error: %s"
L["PROBE_SUCCESS"] = "|cff44FF44MAIL_SEND_SUCCESS|r (test %s)"
L["PROBE_FAILED"] = "|cffFF4444MAIL_FAILED|r (test %s)"
L["PROBE_BLOCKED"] = "|cffFF4444%s|r: %s (test %s)"
L["PROBE_CONFIRM"] = "|cffFFD100Blizzard's confirmation popup was requested|r (test %s)"
L["PROBE_TIMER_STARTED"] = "Test timer: sending in 2 seconds, don't touch anything."
