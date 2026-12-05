local ADDON_NAME, CF = ...

-- Item categories for the filter. Forever uses the modern item classes [data: Item DB2, wowf, 2026-12-05]:
-- Trade Goods (7): 5 Cloth (Silk Cloth), 6 Leather (Raptor Hide), 7 Metal & Stone (Tin Ore, Heavy Stone, Gold Bar),
-- 8 Cooking (Mystery Meat, Raptor Egg), 9 Herb (Fadeleaf), 11 Other (gems like Aquamarine, Large Fang),
-- 12 Enchanting (Strange Dust), 1 Parts (Heavy Blasting Powder). Lockboxes and quest drops are Miscellaneous (15),
-- Waylaid Crates / Writs are Consumables (0).
CF.Categories = {
    { key = "ALL" },
    { key = "EXPIRING" },   -- special: items with a stack in mail that expires soon (Inbox:IsUrgent)
    { key = "CLOTH",       class = 7, sub = 5 },
    { key = "LEATHER",     class = 7, sub = 6 },
    { key = "METAL",       class = 7, sub = 7 },
    { key = "HERB",        class = 7, sub = 9 },
    { key = "COOKING",     class = 7, sub = 8 },
    { key = "ENCHANTING",  class = 7, sub = 12 },
    { key = "TRADE_OTHER", class = 7 },
    { key = "CONSUMABLE",  class = 0 },
    { key = "GEAR",        class = 2 },
    { key = "GEAR",        class = 4, hidden = true },
    { key = "RECIPE",      class = 9 },
    { key = "CONTAINER",   class = 1 },
    { key = "MISC" },
}

function CF.Categorize(classID, subClassID)
    for _, c in ipairs(CF.Categories) do
        if c.class ~= nil and c.class == classID and (c.sub == nil or c.sub == subClassID) then
            return c.key
        end
    end
    return "MISC"
end
