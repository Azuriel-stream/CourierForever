local ADDON_NAME, CF = ...

-- CourierForeverDB is account-wide: the character list must be shared by all characters.
CF.DefaultConfig = {
    autoOpen = true,       -- show the window when a mailbox opens
    expiryWarnDays = 3,    -- red day count on items in mail expiring sooner than this
    category = "ALL",      -- last category filter
    characters = {},       -- [realm] = { [fullName] = { faction =, class =, level =, seen = } }
    recipients = {},       -- [realm] = { [fullName] = true }: names typed by hand that a mail went to
    lastRecipient = {},    -- [realm .. "|" .. sender] = fullName
    lastTrace = {},        -- the last send, step by step (/courier log)
    snapshots = {},        -- [realm] = { [fullName] = mailbox as last seen } (Modules/Snapshot.lua)
    orders = {},           -- [realm] = { standing order, ... } (Modules/Orders.lua)
    inventory = {},        -- [realm] = { [fullName] = bags, bank, gold as last seen } (Modules/Inventory.lua)
    items = {},            -- [itemID] = name, link, icon, quality, category (offline views)
    tooltipCounts = true,  -- item tooltips list who holds the item where
    place = "ALL",         -- last place filter (everywhere / mailbox / bags / bank)
    pulls = {},            -- [realm] = { [fullName] = { [itemID] = units to take out of the bank } } (Modules/Bank.lua)
    bankKeep = {},         -- [realm] = { [fullName] = { [itemID] = { off = never put away, keep = units to hold back } } }
    bankTrace = {},        -- the last bank take / put away, step by step (/courier banklog)
    stock = {},            -- [realm] = { [fullName] = { [itemID] = minimum stock rule } } (Modules/Stock.lua)
    transit = {},          -- [realm] = { [fullName] = { [itemID] = { n, at } } }: Courier mail not yet seen there
    expiryAlert = true,
    routes = {},           -- [realm] = { items = { [itemID] = name }, cats = { [category] = name } } (Modules/Routes.lua)
    crafts = {},           -- [realm] = { [fullName] = { [professionID] = learned item recipes } } (Modules/Crafts.lua)    -- at login, list mail expiring soon on any character
    skipReagents = {},     -- [itemID] = true: unticked in the Order reagents checklist, never ordered as a reagent
    nextOrderId = 0,
    minimap = { angle = 200, hide = false },
    browsePos = nil,       -- { left, top } of the snapshot window after the player dragged it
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
    CourierForeverDB.probeRecipient = nil -- v0.1.0 send probe, removed
    CF.db = CourierForeverDB
end
