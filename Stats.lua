-- AHScout: 价格历史与合理价
-- 每件物品每天记一条「最低一口价单价,在售数量」（数量不知道时记 -1）
local ADDON, ns = ...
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

-- 记今天的价格：同一天多次取到价格，保留最近一次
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

-- 合理价：最近 refDays 天（不含今天）每天的最低价，再取中位数。
-- 某一天有人乱挂低价或高价，都拉不动中位数。
-- 自己的历史不足 minDays 天时，用图鉴的起步价（只给 PvP·联盟，过期不用）。
-- 返回 合理价, 说明（"自己 N 天" / "图鉴 11-26"）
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
        return S.Median(mins), "自己 " .. #mins .. " 天"
    end
    local seed = ns.SEED
    if cfg.useSeed and seed.items[itemID] and seed.items[itemID] > 0
        and UnitFactionGroup("player") == seed.faction
        and ns.DayNumber(today) - ns.DayNumber(seed.day) <= cfg.dip.refDays then
        return seed.items[itemID], string.format("图鉴 %d-%d", math.floor(seed.day / 100) % 100, seed.day % 100)
    end
    return nil
end
