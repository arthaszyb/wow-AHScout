-- AHScout: price history and fair price
-- One entry per item per day: "lowest buyout per unit,quantity on sale" (quantity -1 when unknown)
local ADDON, ns = ...
local L = ns.L
local S = {}
ns.Stats = S

function S.Encode(min, qty)
    return string.format("%d,%d", min, qty or -1)
end

function S.Decode(s)
    local min, qty = s:match("^(%d+),(%-?%d+)$")
    if not min then return nil end
    return tonumber(min), tonumber(qty)
end

-- Record today's price; several readings on one day keep the latest
function S.Record(realm, itemID, day, min, qty)
    local it = realm.items[itemID]
    if not it then it = {}; realm.items[itemID] = it end
    it[day] = S.Encode(min, qty)
    realm.days[day] = true
end

function S.Prune(realm, today, keepDays)
    local cutoff = ns.DayNumber(today) - keepDays
    for itemID, days in pairs(realm.items) do
        local any = false
        for day in pairs(days) do
            if ns.DayNumber(day) < cutoff then days[day] = nil else any = true end
        end
        if not any then realm.items[itemID] = nil end
    end
    for day in pairs(realm.days) do
        if ns.DayNumber(day) < cutoff then realm.days[day] = nil end
    end
end

function S.Median(t)
    local n = #t
    if n == 0 then return nil end
    local c = {}
    for i = 1, n do c[i] = t[i] end
    table.sort(c)
    if n % 2 == 1 then return c[(n + 1) / 2] end
    return (c[n / 2] + c[n / 2 + 1]) / 2
end

-- Fair price: median of the daily lows over the last refDays days (today excluded).
-- One odd day of very cheap or very expensive listings cannot move a median.
-- Until own history has minDays days, fall back to the bundled starter price
-- (only for the faction it was collected on, and only while it is recent).
-- Returns: price, note (shown to the player), isOwn
function S.Reference(realm, itemID, today, cfg)
    local days = realm.items[itemID]
    local mins = {}
    if days then
        local cutoff = ns.DayNumber(today) - cfg.dip.refDays
        for day, s in pairs(days) do
            if day ~= today and ns.DayNumber(day) >= cutoff then
                local min = S.Decode(s)
                if min then mins[#mins + 1] = min end
            end
        end
    end
    if #mins >= cfg.dip.minDays then
        return S.Median(mins), string.format(L["own data, %d days"], #mins), true
    end
    local seed = ns.SEED
    if cfg.useSeed and seed.items[itemID] and seed.items[itemID] > 0
        and UnitFactionGroup("player") == seed.faction
        and ns.DayNumber(today) - ns.DayNumber(seed.day) <= cfg.dip.refDays then
        local md = string.format("%02d-%02d", math.floor(seed.day / 100) % 100, seed.day % 100)
        return seed.items[itemID], string.format(L["wuxianwow.com %s"], md), false
    end
    return nil
end
