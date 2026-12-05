local ADDON_NAME, CF = ...

CF.L = setmetatable({}, {
    __index = function(_, key)
        -- Fallback to the raw key if translation is missing
        return key
    end
})

local currentLocale = GetLocale and GetLocale() or "enUS"

function CF:NewLocale(locale)
    if locale == "enUS" or locale == currentLocale then
        return CF.L
    end
    return nil
end
