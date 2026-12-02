-- BagWorth: auction prices
-- Each price is either the going rate (read from the individual listings, robust against bait listings)
-- or only the lowest buyout (quick check, saved older checks, Auctionator). Sources, freshest first:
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

-- Saved format: "lowest buyout per unit,quantity on sale,time,going rate"
-- (quantity -1 when unknown; lowest 0 = none on sale; going rate 0 = not read yet)
local function encode(min, qty, t, rate) return string.format("%d,%d,%d,%d", min, qty or -1, t, rate or 0) end
local function decode(s)
    local min, qty, t, rate = s:match("^(%d+),(%-?%d+),(%d+),?(%d*)$")
    if not min then return nil end
    rate = tonumber(rate)
    return tonumber(min), tonumber(qty), tonumber(t), (rate and rate > 0) and rate or nil
end
P.Encode, P.Decode = encode, decode

-- Record a quick-check price (min = nil when nothing is on sale)
function P.Set(itemID, min, qty)
    local now = time()
    if min then
        ns.current[itemID] = { min = min, qty = qty, t = now }
    else
        ns.current[itemID] = { none = true, t = now }
    end
    ns.Realm().prices[itemID] = encode(min or 0, min and qty or 0, now)
end

-- Record the going rate read from the individual listings (Query.lua, see P.GoingRate)
function P.SetRate(itemID, rate, min, qty, baitUnits)
    local now = time()
    local cur = ns.current[itemID] or {}
    cur.min, cur.qty, cur.t, cur.none = min or cur.min, qty or cur.qty, now, nil
    cur.rate, cur.bait = rate, baitUnits
    ns.current[itemID] = cur
    ns.Realm().prices[itemID] = encode(cur.min or 0, cur.qty, now, rate)
end

-- Going rate: the unit price you would have to beat to sell your stack, read from the listings.
-- listings = { {unit, qty}, ... } (your own listings already removed).
-- Depth = the largest of: your own count, 10% of everything on sale, 3 units. A handful of cheap
-- bait units below that depth can't set the price. Returns rate, units priced below the rate.
function P.GoingRate(listings, myCount)
    table.sort(listings, function(a, b) return a[1] < b[1] end)
    local total = 0
    for _, l in ipairs(listings) do total = total + l[2] end
    if total == 0 then return nil, 0 end
    local depth = math.max(myCount or 1, math.ceil(total * 0.10), 3)
    depth = math.min(depth, total)
    local cum = 0
    for _, l in ipairs(listings) do
        cum = cum + l[2]
        if cum >= depth then
            local below = 0
            for _, m in ipairs(listings) do if m[1] < l[1] then below = below + m[2] end end
            return l[1], below
        end
    end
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

-- Returns: price per unit (nil = unknown, 0 = nobody is selling it), quantity on sale, source,
-- seconds since seen, and whether the price is a going rate (true) or only the lowest buyout (false).
-- The going rate is used whenever known; the lowest buyout can be dragged down by a few bait units.
function P.Get(itemID)
    local now, maxAge = time(), ns.cfg.maxAgeDays * 86400
    local cur = ns.current[itemID]
    if cur then
        if cur.none then return 0, 0, "query", now - cur.t, false end
        if cur.rate then return cur.rate, cur.qty, "query", now - cur.t, true, cur.min, cur.bait end
        return cur.min, cur.qty, "query", now - cur.t, false, cur.min
    end
    local s = ns.Realm().prices[itemID]
    local savedMin, savedQty, savedT, savedRate
    if s then savedMin, savedQty, savedT, savedRate = decode(s) end
    local aPrice, aAge = auctionatorPrice(itemID)
    local aSeconds = aPrice and aAge * 86400 or nil
    -- take whichever is fresher
    if savedT and now - savedT <= maxAge and (not aSeconds or now - savedT <= aSeconds) then
        local qty = savedQty >= 0 and savedQty or nil
        if savedRate then return savedRate, qty, "saved", now - savedT, true, savedMin end
        return savedMin, qty, "saved", now - savedT, false, savedMin
    end
    if aPrice and aSeconds <= maxAge then return aPrice, nil, "Auctionator", aSeconds, false, aPrice end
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
