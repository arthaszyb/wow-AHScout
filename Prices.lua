-- BagWorth: auction price cache
-- One saved record per item and auction house (realm + faction). It survives leaving the auction house,
-- logging out and reloading; a record is only ever replaced by a newer price, never wiped by an empty
-- or doubtful answer. Where prices come from:
--   RATE      going rate read from the individual listings (robust against a few cheap bait units)
--   LOWEST    lowest buyout from a quick check, or from any search result seen at the auction house
--             (our own, the player's or another addon's)
--   SCAN      going rate from a full auction house scan someone else started (ReplicateItems)
--   AUCTIONATOR  Auctionator's price, copied in when it is newer than ours
-- "Nobody is selling it" is kept as a separate time stamp; the last known price stays.
local ADDON, ns = ...
local L = ns.L
local P = {}
ns.Prices = P

P.RATE, P.LOWEST, P.SCAN, P.AUCTIONATOR = 1, 2, 3, 4
local KEEP_RATE = 3600            -- a going rate younger than this is not replaced by a lower lowest-buyout
local PRUNE_AFTER = 30 * 86400    -- records older than this are dropped at login

local function auctionatorAPI()
    local A = _G.Auctionator
    local v1 = type(A) == "table" and type(A.API) == "table" and A.API.v1
    if type(v1) == "table" and type(v1.GetAuctionPriceByItemID) == "function" then return v1 end
    return nil
end
P.AuctionatorAPI = auctionatorAPI

-- Saved format "price,time,kind,noneTime" (numbers only; price 0 = never seen on sale)
local function encode(r) return string.format("%d,%d,%d,%d", r.price, r.t, r.kind, r.noneT or 0) end
local function decode(s)
    local a, b, c, d = s:match("^(%d+),(%-?%d+),(%d+),(%d*)$")
    if not a then return nil end
    a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
    if c >= 1 and c <= 4 then -- old records have a time stamp in the third field
        return { price = a, t = b, kind = c, noneT = (d and d > 0) and d or nil }
    end
    -- 1.1.x format "lowest,quantity,time,goingRate"
    local lowest, t, rate = a, c, d
    if rate and rate > 0 then return { price = rate, t = t, kind = P.RATE } end
    if lowest > 0 then return { price = lowest, t = t, kind = P.LOWEST } end
    return { price = 0, t = t, kind = P.LOWEST, noneT = t }
end
P.Decode = decode

local function store() return ns.Realm().prices end
local function read(itemID) local s = store()[itemID]; return s and decode(s) end
local function write(itemID, r) store()[itemID] = encode(r) end

-- Record a price seen now (or at time t). Returns true when the record changed.
function P.Record(itemID, price, kind, t)
    if not price or price <= 0 then return false end
    t = t or time()
    local old = read(itemID)
    if old and old.price > 0 then
        if t < old.t then return false end
        -- a lower lowest-buyout can be bait: keep a recent going rate
        if (kind == P.LOWEST or kind == P.AUCTIONATOR) and (old.kind == P.RATE or old.kind == P.SCAN)
            and t - old.t < KEEP_RATE and price <= old.price then
            old.t = t
            write(itemID, old)
            return false
        end
    end
    write(itemID, { price = price, t = t, kind = kind, noneT = (old and old.noneT and old.noneT > t) and old.noneT or nil })
    return true
end

-- A complete answer said nobody is selling it. The last known price is kept.
function P.RecordNone(itemID)
    local r = read(itemID) or { price = 0, t = time(), kind = P.LOWEST }
    r.noneT = time()
    write(itemID, r)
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

-- Copy Auctionator's price in when it is newer than what we have
local function pullAuctionator(itemID)
    local v1 = ns.cfg.useAuctionator and auctionatorAPI()
    if not v1 then return end
    local ok, price = pcall(v1.GetAuctionPriceByItemID, ADDON, itemID)
    if not (ok and type(price) == "number" and price > 0) then return end
    local days = 0
    if type(v1.GetAuctionAgeByItemID) == "function" then
        local ok2, a = pcall(v1.GetAuctionAgeByItemID, ADDON, itemID)
        if ok2 and type(a) == "number" then days = a end
    end
    -- Auctionator counts whole days; "today" is placed 12 hours back so our own fresher checks win
    P.Record(itemID, price, P.AUCTIONATOR, time() - days * 86400 - 43200)
end

-- Returns: price per unit (nil = never priced, 0 = never seen on sale), kind, seconds since seen,
-- nobodySelling (the newest answer said nobody is selling it; the price is then the last one known)
function P.Get(itemID)
    pullAuctionator(itemID)
    local r = read(itemID)
    if not r then return nil end
    local now = time()
    local none = r.noneT and r.noneT >= r.t
    return r.price, r.kind, now - (none and r.noneT or r.t), none or false
end

-- Seconds since this item was last checked (price or "nobody selling"), nil if never
function P.CheckedAgo(itemID)
    local r = read(itemID)
    if not r then return nil end
    return time() - math.max(r.t, r.noneT or 0)
end

-- Items worth recording: what is in the bags, plus everything already in the cache
function P.Wanted(itemID, bagSet)
    return (bagSet and bagSet[itemID]) or store()[itemID] ~= nil
end

function P.Init()
    local now, prices = time(), store()
    for id, s in pairs(prices) do
        local r = decode(s)
        if not r or now - math.max(r.t, r.noneT or 0) > PRUNE_AFTER then prices[id] = nil
        else prices[id] = encode(r) end -- converts the 1.1.x format
    end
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

-- /bw check
function P.Check()
    local ids = ns.Bags.ItemIDs()
    local cached = 0
    for _, id in ipairs(ids) do if read(id) then cached = cached + 1 end end
    ns.Print(string.format(L["Saved prices: %d of %d item types in your bags."], cached, #ids))
    if auctionatorAPI() then
        ns.Print(L["Auctionator: detected; its prices are copied in when newer."])
        if not ns.cfg.useAuctionator then ns.Print(L["(reading Auctionator prices is turned off in settings)"]) end
    else
        ns.Print(L["Auctionator: not detected."])
    end
    ns.Print(L["Query speed: "] .. ns.Query.StatsText())
end
