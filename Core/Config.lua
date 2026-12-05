local ADDON_NAME, CF = ...

CF.DefaultConfig = {
    probeRecipient = nil, -- last name used by /courier sendtest
}

-- Deep Copy Table Helper
local function CopyTable(src)
    if type(src) ~= "table" then return src end
    local copy = {}
    for k, v in pairs(src) do
        copy[k] = type(v) == "table" and CopyTable(v) or v
    end
    return copy
end
CF.CopyTable = CopyTable

-- Merge Defaults recursively without overwriting existing user values
local function MergeDefaults(target, source)
    for k, v in pairs(source) do
        if target[k] == nil then
            target[k] = type(v) == "table" and CopyTable(v) or v
        elseif type(target[k]) == "table" and type(v) == "table" then
            MergeDefaults(target[k], v)
        end
    end
end

function CF:InitConfig()
    if type(CourierForeverDB) ~= "table" then
        CourierForeverDB = CopyTable(CF.DefaultConfig)
    else
        MergeDefaults(CourierForeverDB, CF.DefaultConfig)
    end
    CF.db = CourierForeverDB
end
