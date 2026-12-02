-- BagWorth: auction prices
-- Sources, freshest first:
--   1. our own query this session (Query.lua);
--   2. our saved price from an earlier query (kept per realm and faction, with its time);
--   3. Auctionator's price through Auctionator.API.v1, the API it offers to other addons.
-- Prices older than maxAgeDays count as unknown.
local ADDON, ns = ...
local L = ns.L
local P = {}
ns.Prices = P

local function auctionatorAPI()
    local A = _G.Auctionator
    local v1 = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function" then return v1 end
    return nil
end
P.AuctionatorAPI = auctionatorAPI

-- Saved format: "lowest buyout per unit,quantity on sale,time" (quantity -1 when unknown; lowest 0 = none on sale)
local function encode(min, qty, t) return string.format("%d,%d,%d", min, qty or -1, t) end
local function decode(s)
    local min, qty, t = s:match("^(%d+),(%-?%d+),(%d+)$")
    if not min then return nil end
    return tonumber(min), tonumber(qty), tonumber(t)
end
P.Encode, P.Decode = encode, decode

-- Record a queried price (min = nil when nothing is on sale)
function P.Set(itemID, min, qty)
    local now = time()
    if min then
        ns.current[itemID] = { min = min, qty = qty, t = now }
    else
        ns.current[itemID] = { none = true, t = now }
    end
    ns.Realm().prices[itemID] = encode(min or 0, min and qty or 0, now)
end

local function auctionatorPrice(itemID)
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 then return nil end
    local ok, price = pcall(v1.GetAuctionPriceByItemID, ADDON, itemID)
    if not (ok and type(price) == "number" and price > 0) then return nil end
    local age = 0
    if type(v1.GetAuctionAgeByItemID) == "function" then
        local ok2, a = pcall(v1.GetAuctionAgeByItemID, ADDON, itemID)
        if ok2 and type(a) == "number" then age = a end
    end
    return price, age
end

-- Returns: price per unit (nil = unknown, 0 = nobody is selling it), quantity on sale, source, seconds since seen
function P.Get(itemID)
    local now, maxAge = time(), ns.cfg.maxAgeDays * 86400
    local cur = ns.current[itemID]
    if cur then
        if cur.none then return 0, 0, "query", now - cur.t end
        return cur.min, cur.qty, "query", now - cur.t
    end
    local s = ns.Realm().prices[itemID]
    local savedMin, savedQty, savedT
    if s then savedMin, savedQty, savedT = decode(s) end
    local aPrice, aAge = auctionatorPrice(itemID)
    local aSeconds = aPrice and aAge * 86400 or nil
    -- take whichever is fresher
    if savedT and now - savedT <= maxAge and (not aSeconds or now - savedT <= aSeconds) then
        return savedMin, savedQty >= 0 and savedQty or nil, "saved", now - savedT
    end
    if aPrice and aSeconds <= maxAge then return aPrice, nil, "Auctionator", aSeconds end
    return nil
end

-- Pull Auctionator's prices for what is in the bags into this session (shown at once on opening the AH)
function P.PullAuctionator()
    if not (ns.cfg.useAuctionator and auctionatorAPI()) then return 0 end
    local n = 0
    for _, id in ipairs(ns.Bags.ItemIDs()) do
        local price, age = auctionatorPrice(id)
        if price and age == 0 and not ns.current[id] then n = n + 1 end
    end
    return n
end

function P.Init()
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 or type(v1.RegisterForDBUpdate) ~= "function" then return end
    -- Auctionator updated its prices: redraw (updates within 2 seconds are merged)
    local pending = false
    pcall(v1.RegisterForDBUpdate, ADDON, function()
        if pending then return end
        pending = true
        C_Timer.After(2, function() pending = false; ns.Refresh() end)
    end)
end

function P.SourceLabel(src)
    if src == "query" then return L["just checked"] end
    if src == "saved" then return L["saved"] end
    return src or ""
end

-- /bw check
function P.Check()
    if auctionatorAPI() then
        local ids, n = ns.Bags.ItemIDs(), 0
        for _, id in ipairs(ids) do if auctionatorPrice(id) then n = n + 1 end end
        ns.Print(string.format(L["Auctionator: available, has prices for %d of %d item types in your bags."], n, #ids))
        if not ns.cfg.useAuctionator then ns.Print(L["(reading Auctionator prices is turned off in settings)"]) end
    else
        ns.Print(L["Auctionator: not detected. BagWorth uses its own auction house queries."])
    end
    local ok = type(C_AuctionHouse.SearchForItemKeys) == "function" and type(C_AuctionHouse.GetBrowseResults) == "function"
    ns.Print(L["Auction house queries: "] .. (ok and L["available"] or ("|cffff4040" .. L["unavailable"] .. "|r")))
    ns.Print(L["Query speed: "] .. ns.Query.StatsText())
end
