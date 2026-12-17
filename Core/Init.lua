local ADDON_NAME, CF = ...

_G["CourierForever"] = CF

CF.name = ADDON_NAME
CF.version = "0.10.0"
CF.modules = {}
CF.moduleOrder = {}
CF.isInitialized = false

local eventFrame = CreateFrame("Frame", "CF_EventFrame")

-- Security Action Interceptor: records blocked/forbidden actions for /courier debug.
-- Listeners (the send probe) can subscribe to hear about them as they happen.
CF.blockedListeners = {}
local securityFrame = CreateFrame("Frame", "CF_SecurityFrame")
pcall(securityFrame.RegisterEvent, securityFrame, "ADDON_ACTION_BLOCKED")
pcall(securityFrame.RegisterEvent, securityFrame, "ADDON_ACTION_FORBIDDEN")
securityFrame:SetScript("OnEvent", function(_, event, addonName, functionName)
    if addonName ~= ADDON_NAME then return end
    local stack = (debugstack and debugstack(2, 8, 8)) or "No stack available"
    if CourierForeverDB then
        CourierForeverDB._lastBlockedEvent = event
        CourierForeverDB._lastBlockedFunction = functionName
        CourierForeverDB._lastBlockedStack = stack
    end
    for _, fn in ipairs(CF.blockedListeners) do
        pcall(fn, event, functionName)
    end
end)

function CF:Print(msg, ...)
    if select("#", ...) > 0 then
        msg = string.format(msg, ...)
    end
    print("|cffC8A165[Courier]|r " .. tostring(msg))
end

-- Module Registration (initialized in registration order)
function CF:RegisterModule(name)
    local module = { name = name }
    CF.modules[name] = module
    CF[name] = module
    table.insert(CF.moduleOrder, name)
    return module
end

local function CallModules(method)
    for _, name in ipairs(CF.moduleOrder) do
        local mod = CF.modules[name]
        if type(mod[method]) == "function" then
            local ok, err = pcall(mod[method], mod)
            if not ok then
                CF:Print("|cffFF4444Error in %s:%s:|r %s", name, method, tostring(err))
            end
        end
    end
end

-- Slash commands: modules add handlers with CF:AddCommand(word, fn(rest))
CF.commands = {}
function CF:AddCommand(word, fn)
    CF.commands[word] = fn
end

local function OnSlash(msg)
    msg = strtrim(msg or "")
    local word, rest = msg:match("^(%S*)%s*(.-)$")
    word = (word or ""):lower()
    local L = CF.L
    if word == "help" or (word == "" and not CF.commands[""]) then
        CF:Print(L["HELP"])
    elseif word == "status" then
        local n = 0
        for _ in pairs((CF.db and CF.db.characters[CF.realm or ""]) or {}) do n = n + 1 end
        CF:Print(L["STATUS_HEADER"] .. " " .. string.format(L["STATUS_LINE"], CF.version,
            (CF.db and CF.db.autoOpen) and L["ON"] or L["OFF"], n))
    elseif word == "debug" then
        local db = CF.db
        if db and db._lastBlockedEvent then
            CF:Print(L["DEBUG_LAST"], tostring(db._lastBlockedEvent), tostring(db._lastBlockedFunction))
            print(tostring(db._lastBlockedStack))
        else
            CF:Print(L["DEBUG_NONE"])
        end
    elseif CF.commands[word] then
        CF.commands[word](rest)
    else
        CF:Print(L["UNKNOWN_COMMAND"])
    end
end

SLASH_COURIERFOREVER1 = "/courier"
SlashCmdList["COURIERFOREVER"] = OnSlash

local function OnEvent(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        if not CF.isInitialized then
            CF.isInitialized = true
            CF:InitConfig()
            CallModules("OnInitialize")
        end
        eventFrame:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        eventFrame:UnregisterEvent("PLAYER_LOGIN")
        CallModules("OnEnable")
        CF:Print(CF.L["ADDON_LOADED"], CF.version)
    end
end

eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", OnEvent)
