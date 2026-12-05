local ADDON_NAME, CF = ...

-- Your characters (registered when they log in with Courier) + names you typed and mailed.
local Roster = CF:RegisterModule("Roster")
local Utils = CF.Utils

function Roster:OnEnable()
    local realm = Utils.Realm()
    local me = Utils.PlayerFullName()
    if not me then return end
    CF.me, CF.realm = me, realm
    CF.db.characters[realm] = CF.db.characters[realm] or {}
    local _, class = UnitClass("player")
    CF.db.characters[realm][me] = {
        faction = UnitFactionGroup("player"),
        class = class,
        level = UnitLevel("player"),
        seen = time(),
    }
end

-- Sorted list for the recipient picker: { { name =, class =, own = true/false }, ... }
-- Own characters of the same faction (mail can't cross factions), then typed names. This character is left out.
function Roster:GetRecipients()
    local realm = CF.realm or Utils.Realm()
    local myFaction = UnitFactionGroup("player")
    local own, typed = {}, {}
    for name, info in pairs(CF.db.characters[realm] or {}) do
        if not Utils.SameName(name, CF.me) and (not info.faction or not myFaction or info.faction == myFaction) then
            own[#own + 1] = { name = name, class = info.class, own = true }
        end
    end
    for name in pairs(CF.db.recipients[realm] or {}) do
        if not self:IsOwn(name) then typed[#typed + 1] = { name = name, own = false } end
    end
    local byName = function(a, b) return a.name < b.name end
    table.sort(own, byName)
    table.sort(typed, byName)
    for _, t in ipairs(typed) do own[#own + 1] = t end
    return own
end

function Roster:IsOwn(name)
    for n in pairs(CF.db.characters[CF.realm or Utils.Realm()] or {}) do
        if Utils.SameName(n, name) then return true end
    end
    return false
end

-- A mail went out to a typed name: keep it on the list.
function Roster:Remember(name)
    if not name or name == "" or self:IsOwn(name) then return end
    local realm = CF.realm or Utils.Realm()
    CF.db.recipients[realm] = CF.db.recipients[realm] or {}
    CF.db.recipients[realm][name] = true
end

function Roster:Forget(name)
    local list = CF.db.recipients[CF.realm or Utils.Realm()]
    if not list then return false end
    for n in pairs(list) do
        if Utils.SameName(n, name) then
            list[n] = nil
            return true
        end
    end
    return false
end

function Roster:LastRecipient()
    return CF.db.lastRecipient[(CF.realm or "?") .. "|" .. (CF.me or "?")]
end

function Roster:SetLastRecipient(name)
    CF.db.lastRecipient[(CF.realm or "?") .. "|" .. (CF.me or "?")] = name
end

function Roster:OnInitialize()
    CF:AddCommand("forget", function(rest)
        rest = strtrim(rest or "")
        if Roster:Forget(rest) then
            CF:Print(CF.L["FORGOT"], rest)
        else
            CF:Print(CF.L["FORGET_UNKNOWN"], rest)
        end
    end)
end
