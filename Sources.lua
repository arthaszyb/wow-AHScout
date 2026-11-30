-- AHScout: 价格来源
--   1. Auctionator（如果装了）：通过它公开给其他插件用的 Auctionator.API.v1 读它扫描到的价格，
--      不读它的存档文件、不改它的数据。
--   2. 自己向拍卖行查询候选物品（Query.lua）。
-- 两边的价格都记进自己的历史，用来算合理价。
local ADDON, ns = ...
local Src = {}
ns.Sources = Src

local function auctionatorAPI()
    local A = _G.Auctionator
    local v1 = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function" then return v1 end
    return nil
end
Src.AuctionatorAPI = auctionatorAPI

-- 记下一件物品现在的价格（同时记进今天的历史）
function Src.SetCurrent(itemID, min, qty, src)
    ns.current[itemID] = { min = min, qty = qty, src = src, t = time() }
    ns.Stats.Record(ns.Realm(), itemID, ns.Today(), min, qty)
end

function Src.MarkNone(itemID)
    ns.current[itemID] = { none = true, src = "查询", t = time() }
end

-- 一件物品现在的拍卖价：本次查到的 > 自己最近 3 天的记录 > Auctionator 最近 3 天的价格。
-- 返回 价格, 来源；不知道返回 nil
function Src.LastPrice(itemID)
    local cur = ns.current[itemID]
    if cur and cur.min then return cur.min, cur.src end
    if cur and cur.none then return nil end -- 刚查过，拍卖行没有在卖
    local realm, today = ns.Realm(), ns.DayNumber(ns.Today())
    local days = realm.items[itemID]
    if days then
        local bestDay, bestMin
        for day, s in pairs(days) do
            if today - ns.DayNumber(day) <= 3 and (not bestDay or day > bestDay) then
                bestDay, bestMin = day, ns.Stats.Decode(s)
            end
        end
        if bestMin then return bestMin, "记录" end
    end
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if v1 then
        local ok, price = pcall(v1.GetAuctionPriceByItemID, ADDON, itemID)
        if ok and type(price) == "number" and price > 0 then
            local age = 0
            if type(v1.GetAuctionAgeByItemID) == "function" then
                local ok2, a = pcall(v1.GetAuctionAgeByItemID, ADDON, itemID)
                if ok2 and type(a) == "number" then age = a end
            end
            if age <= 3 then return price, "Auctionator" end
        end
    end
    return nil
end

-- 从 Auctionator 拉候选物品的价格。返回 今天有价的件数, 有价的件数
function Src.PullAuctionator()
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 then return 0, 0 end
    local realm, today = ns.Realm(), ns.Today()
    local fresh, any = 0, 0
    for _, id in ipairs(ns.Candidates()) do
        local ok, price = pcall(v1.GetAuctionPriceByItemID, ADDON, id)
        if ok and type(price) == "number" and price > 0 then
            any = any + 1
            local age
            if type(v1.GetAuctionAgeByItemID) == "function" then
                local ok2, a = pcall(v1.GetAuctionAgeByItemID, ADDON, id)
                if ok2 and type(a) == "number" then age = a end
            end
            if age == 0 then
                fresh = fresh + 1
                local cur = ns.current[id]
                -- 自己刚查过的更准（有数量），不覆盖
                if not cur or cur.src ~= "查询" then
                    Src.SetCurrent(id, price, nil, "Auctionator")
                end
            elseif age and age > 0 and age <= ns.cfg.dip.refDays then
                -- 以前某天的价格：那天没有记录就补上，帮合理价更快攒够天数
                local day = tonumber(date("%Y%m%d", time() - age * 86400))
                local it = realm.items[id]
                if not (it and it[day]) then ns.Stats.Record(realm, id, day, price, nil) end
            end
        end
    end
    return fresh, any
end

function Src.Init()
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 or type(v1.RegisterForDBUpdate) ~= "function" then return end
    -- Auctionator 每次扫描或搜索更新了价格，就重新算一遍（2 秒内的多次更新合并成一次）
    local pending = false
    pcall(v1.RegisterForDBUpdate, ADDON, function()
        if pending then return end
        pending = true
        C_Timer.After(2, function()
            pending = false
            Src.PullAuctionator()
            ns.Deals.Run(true)
        end)
    end)
end

-- /ahs check：告诉玩家现在用得上哪些数据
function Src.Check()
    local v1 = auctionatorAPI()
    if v1 then
        local fresh, any = Src.PullAuctionator()
        ns.Print(string.format("Auctionator：可用。候选 %d 件里，它有价格的 %d 件，其中今天的 %d 件。",
            #ns.Candidates(), any, fresh))
        if not ns.cfg.useAuctionator then ns.Print("（设置里关掉了「读取 Auctionator 价格」）") end
    else
        ns.Print("Auctionator：没检测到（没装，或它的版本没有 Auctionator.API.v1 接口）。只用自己的查询。")
    end
    local ok = type(C_AuctionHouse.SearchForItemKeys) == "function" and type(C_AuctionHouse.GetBrowseResults) == "function"
    ns.Print("拍卖行查询接口：" .. (ok and "可用" or "|cffff4040不可用|r"))
    ns.Print("查询速度：" .. ns.Query.StatsText())
    if v1 then
        ns.Print("最快的办法：在 Auctionator 里点一次全量扫描，本插件直接读它的价格，基本不用自己逐批查。")
    end
    ns.Print(string.format("价格历史：%d 天。合理价要 %d 天，不够时用图鉴的起步价（%s）。",
        ns.DataDays(), ns.cfg.dip.minDays, ns.SEED.source))
end
