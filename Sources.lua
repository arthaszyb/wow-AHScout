-- AHScout: price sources
--   1. Auctionator (if installed): read the prices it scanned through Auctionator.API.v1, the API it
--      offers to other addons. Its saved data is never read or changed.
--   2. Our own auction house queries (Query.lua).
-- Prices from both go into our own history, which the fair price is computed from.
-- Source codes stored in ns.current[id].src: "query", "history", "Auctionator".
local ADDON, ns = ...
local L = ns.L
local Src = {}
ns.Sources = Src

local function auctionatorAPI()
    local A = _G.Auctionator
    local v1 = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function" then return v1 end
    return nil
end
Src.AuctionatorAPI = auctionatorAPI

-- Display name of a source code
function Src.Label(src)
    if src == "query" then return L["Just queried"] end
    if src == "history" then return L["History"] end
    return src or ""
end

-- Store an item's current price (and record it in today's history)
function Src.SetCurrent(itemID, min, qty, src)
    ns.current[itemID] = { min = min, qty = qty, src = src, t = time() }
    ns.Stats.Record(ns.Realm(), itemID, ns.Today(), min, qty)
end

function Src.MarkNone(itemID)
    ns.current[itemID] = { none = true, src = "query", t = time() }
end

local function auctionatorPrice(v1, itemID)
    local ok, price = pcall(v1.GetAuctionPriceByItemID, ADDON, itemID)
    if not (ok and type(price) == "number" and price > 0) then return nil end
    local age
    if type(v1.GetAuctionAgeByItemID) == "function" then
        local ok2, a = pcall(v1.GetAuctionAgeByItemID, ADDON, itemID)
        if ok2 and type(a) == "number" then age = a end
    end
    return price, age
end

-- An item's auction price now: queried this session > own history of the last 3 days >
-- Auctionator's price from the last 3 days. Returns price, source code; nil when unknown.
function Src.LastPrice(itemID)
    local cur = ns.current[itemID]
    if cur and cur.min then return cur.min, cur.src end
    if cur and cur.none then return nil end -- just queried: nothing on sale
    local realm, today = ns.Realm(), ns.DayNumber(ns.Today())
    local days = realm.items[itemID]
    if days then
        local bestDay, bestMin
        for day, s in pairs(days) do
            if today - ns.DayNumber(day) <= 3 and (not bestDay or day > bestDay) then
                bestDay, bestMin = day, ns.Stats.Decode(s)
            end
        end
        if bestMin then return bestMin, "history" end
    end
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if v1 then
        local price, age = auctionatorPrice(v1, itemID)
        if price and (age or 0) <= 3 then return price, "Auctionator" end
    end
    return nil
end

-- Pull candidate prices from Auctionator. Returns: items priced today, items priced at all
function Src.PullAuctionator()
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 then return 0, 0 end
    local realm = ns.Realm()
    local fresh, any = 0, 0
    for _, id in ipairs(ns.Candidates()) do
        local price, age = auctionatorPrice(v1, id)
        if price then
            any = any + 1
            if age == 0 then
                fresh = fresh + 1
                local cur = ns.current[id]
                -- our own fresh query is more precise (it has a quantity); keep it
                if not cur or cur.src ~= "query" then
                    Src.SetCurrent(id, price, nil, "Auctionator")
                end
            elseif age and age > 0 and age <= ns.cfg.dip.refDays then
                -- an older price: fill that day if we have nothing, so fair prices are ready sooner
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
    -- Recompute whenever Auctionator updates its prices (updates within 2 seconds are merged)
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

-- /ahs check: tell the player which sources work right now
function Src.Check()
    local v1 = auctionatorAPI()
    if v1 then
        local fresh, any = Src.PullAuctionator()
        ns.Print(string.format(L["Auctionator: available. Of %d candidate items it has prices for %d, %d of them from today."],
            #ns.Candidates(), any, fresh))
        if not ns.cfg.useAuctionator then ns.Print(L["(\"Read Auctionator prices\" is turned off in settings)"]) end
    else
        ns.Print(L["Auctionator: not detected (not installed, or its version has no Auctionator.API.v1). Using own queries only."])
    end
    local ok = type(C_AuctionHouse.SearchForItemKeys) == "function" and type(C_AuctionHouse.GetBrowseResults) == "function"
    ns.Print(L["Auction house queries: "] .. (ok and L["available"] or ("|cffff4040" .. L["unavailable"] .. "|r")))
    ns.Print(L["Query speed: "] .. ns.Query.StatsText())
    if v1 then
        ns.Print(L["Fastest: run one full scan in Auctionator; AHScout reads its prices and barely needs its own queries."])
    end
    ns.Print(string.format(L["Price history: %d days. Fair prices need %d days; until then the starter prices from %s are used."],
        ns.DataDays(), ns.cfg.dip.minDays, L[ns.SEED.source]))
end
