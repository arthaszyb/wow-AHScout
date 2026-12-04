-- BagWorth: auction prices for what is in your bags
--
-- Two ways in, both only while the auction house is open:
--
-- 1. Reading what passes by. Every search result the client receives is read for items in your bags (or
--    already in the cache), whoever asked for it: BagWorth, you, or another addon. That includes another
--    addon's full scan (ReplicateItems), read in slices so the game doesn't stall. While another addon
--    scans, BagWorth gets your bag prices from that scan instead of waiting behind it.
--
-- 2. BagWorth's own check, started when the auction house opens:
--    * quick check: C_AuctionHouse.SearchForItemKeys for your bag items in batches of 50 gives the lowest
--      buyout of each; bag marks update after every batch;
--    * then the listings (C_AuctionHouse.SendSearchQuery, at most 90 a minute, documented limit 100) of
--      only the items whose advice a few cheap bait units could have flipped: those the lowest price
--      sends to a vendor. Lowest prices that already say "auction house" can't be bait-flipped.
--    * skipped: items checked in the last 15 minutes (2 for a manual check);
--    * while the server throttles, readiness is polled every 0.25 s; a batch without an answer for 8 s is
--      retried once at the end.
local ADDON, ns = ...
local L = ns.L
local P = ns.Prices
local Q = {}
ns.Query = Q

local PRICE_SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }
local BATCH_TIMEOUT, THROTTLE_POLL = 8, 0.25
local AUTO_FRESH, MANUAL_FRESH = 15 * 60, 2 * 60
local LISTING_GAP, LISTING_TIMEOUT = 0.67, 6
local SCAN_SLICE, SCAN_SETTLE = 2000, 2

Q.stats = { batches = 0, items = 0, batchTime = 0, timeouts = 0, throttleWait = 0, harvested = 0, scans = 0 }

local function status(text) if ns.UI.SetStatus then ns.UI.SetStatus(text) end end

-- Bag item set, rebuilt on demand
local bagSet
local function wanted(id)
    if not bagSet then
        bagSet = {}
        for _, i in ipairs(ns.Bags.ItemIDs()) do bagSet[i] = true end
    end
    return P.Wanted(id, bagSet)
end
function Q.BagsChanged() bagSet = nil end

-- Redraw at most twice a second while results stream in
local redrawPending = false
local function redraw()
    if redrawPending then return end
    redrawPending = true
    C_Timer.After(0.5, function() redrawPending = false; ns.Refresh() end)
end

---------------------------------------------------------------------------
-- 1. Reading what passes by
---------------------------------------------------------------------------
local listingDone -- set by the listing phase: called when results for an item were read

local function harvestBrowse()
    local results = C_AuctionHouse.GetBrowseResults() or {}
    local changed = 0
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and r.minPrice and r.minPrice > 0 and wanted(id) then
            if P.Record(id, r.minPrice, P.LOWEST) then changed = changed + 1 end
        end
    end
    if changed > 0 then Q.stats.harvested = Q.stats.harvested + changed; redraw() end
    return results
end

local function myCount(id)
    local r = ns.Advice.byItem[id]
    return r and r.count or 1
end

local function harvestCommodity(itemID)
    if not wanted(itemID) then return end
    local listings = {}
    for i = 1, (C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.unitPrice > 0 then
            local q = (info.quantity or 0) - (info.numOwnerItems or 0) -- leave out your own listings
            if q > 0 then listings[#listings + 1] = { info.unitPrice, q } end
        end
    end
    local rate = P.GoingRate(listings, myCount(itemID))
    if rate then
        P.Record(itemID, rate, P.RATE)
        Q.stats.harvested = Q.stats.harvested + 1
    elseif C_AuctionHouse.HasFullCommoditySearchResults(itemID) then
        P.RecordNone(itemID)
    end
    redraw()
    if listingDone then listingDone(itemID) end
end

-- Item (non-commodity) auctions: buyoutAmount is per auction in some clients and per unit in others.
-- Take whichever reading is closer to the price we already know.
local function harvestItem(itemKey)
    local itemID = itemKey and itemKey.itemID
    if not itemID or not wanted(itemID) then return end
    local rows = {}
    for i = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0 and not info.containsOwnerItem then
            rows[#rows + 1] = { info.buyoutAmount, math.max(1, info.quantity or 1) }
        end
    end
    local perAuction, perUnit, minA, minU = {}, {}, nil, nil
    for _, r in ipairs(rows) do
        local a = r[1] / r[2]
        perAuction[#perAuction + 1] = { a, r[2] }
        perUnit[#perUnit + 1] = { r[1], r[2] }
        minA = minA and math.min(minA, a) or a
        minU = minU and math.min(minU, r[1]) or r[1]
    end
    local known = P.Get(itemID)
    local useUnit = minU and known and known > 0 and math.abs(minU - known) < math.abs(minA - known)
    local rate = P.GoingRate(useUnit and perUnit or perAuction, myCount(itemID))
    if rate then
        P.Record(itemID, math.floor(rate + 0.5), P.RATE)
        Q.stats.harvested = Q.stats.harvested + 1
    elseif C_AuctionHouse.HasFullItemSearchResults(itemKey) then
        P.RecordNone(itemID)
    end
    redraw()
    if listingDone then listingDone(itemID) end
end

-- Someone ran a full scan: read it in slices once the list stops changing
local scanTimer, scanJob
local function readScanSlice()
    local job = scanJob
    if not job then return end
    local last = math.min(job.pos + SCAN_SLICE - 1, job.n)
    for i = job.pos, last do
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
        if itemID and buyout and buyout > 0 and wanted(itemID) then
            count = math.max(1, count or 1)
            local l = job.items[itemID]
            if not l then l = {}; job.items[itemID] = l end
            l[#l + 1] = { buyout / count, count }
        end
    end
    job.pos = last + 1
    if job.pos <= job.n then C_Timer.After(0, readScanSlice) return end
    scanJob = nil
    local n = 0
    for id, l in pairs(job.items) do
        local rate = P.GoingRate(l, myCount(id))
        if rate and P.Record(id, math.floor(rate + 0.5), P.SCAN) then n = n + 1 end
    end
    for id in pairs(bagSet or {}) do if not job.items[id] then P.RecordNone(id) end end
    Q.stats.scans = Q.stats.scans + 1
    Q.stats.harvested = Q.stats.harvested + n
    status(string.format(L["Read %d bag prices from a full scan."], n))
    ns.Refresh()
end

local function onReplicate()
    if scanTimer then scanTimer:Cancel() end
    scanTimer = C_Timer.NewTimer(SCAN_SETTLE, function()
        scanTimer = nil
        local n = C_AuctionHouse.GetNumReplicateItems() or 0
        if n == 0 then return end
        scanJob = { pos = 1, n = n, items = {} }
        readScanSlice()
    end)
end

local listening = false
function Q.Listen(on)
    if on == listening then return end
    listening = on
    local f = on and ns.On or ns.Off
    f("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", harvestBrowse)
    f("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", harvestBrowse)
    f("COMMODITY_SEARCH_RESULTS_UPDATED", harvestCommodity)
    f("ITEM_SEARCH_RESULTS_UPDATED", harvestItem)
    f("REPLICATE_ITEM_LIST_UPDATE", onReplicate)
    if not on then
        if scanTimer then scanTimer:Cancel(); scanTimer = nil end
        scanJob = nil
    end
end

---------------------------------------------------------------------------
-- 2. BagWorth's own check: quick check
---------------------------------------------------------------------------
local run, waiting, timeoutTimer, pollTimer

function Q.IsBusy() return run ~= nil or Q.ListingsBusy() end

local function cancelTimers()
    if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
    if pollTimer then pollTimer:Cancel(); pollTimer = nil end
end

local readResults, onFailure, onReady, sendBatch

local function cleanup()
    run, waiting = nil, nil
    cancelTimers()
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.Off("AUCTION_HOUSE_BROWSE_FAILURE", onFailure)
    ns.Off("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", onReady)
end

function Q.Stop()
    if run then cleanup(); status(L["Auction house closed; price check stopped."]) end
    Q.StopListings()
end

local function finish()
    local r = run
    cleanup()
    status(string.format(L["Prices checked: %d item types, %d on sale (%.0f s)."], r.total, r.found, GetTime() - r.started))
    ns.Refresh()
    Q.StartListings(r.manual)
end

local function afterBatch()
    waiting = nil
    cancelTimers()
    ns.Refresh()
    if run.pos > run.total then
        if run.retry and #run.retry > 0 and not run.retried then
            run.retried = true
            for _, id in ipairs(run.retry) do run.queue[#run.queue + 1] = id end
            run.total, run.retry = #run.queue, nil
            sendBatch()
        else
            finish()
        end
    else
        status(string.format(L["Checking prices... %d / %d"], run.pos - 1, run.total))
        sendBatch()
    end
end

-- Our batch's answer. Prices were already recorded by harvestBrowse (registered first).
-- Items of the batch missing from the answer are recorded as "nobody selling" only when every row
-- belongs to the batch; results mixed with someone else's search prove nothing.
readResults = function()
    if not waiting then return end
    if not C_AuctionHouse.HasFullBrowseResults() then
        C_AuctionHouse.RequestMoreBrowseResults()
        return
    end
    local results = C_AuctionHouse.GetBrowseResults() or {}
    local seen, foreign = {}, false
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and waiting.ids[id] then seen[id] = true else foreign = true end
    end
    if foreign and not next(seen) then return end -- someone else's search; keep waiting
    for id in pairs(waiting.ids) do
        if seen[id] then
            run.found = run.found + 1
        elseif foreign then
            run.retry = run.retry or {}
            run.retry[#run.retry + 1] = id
        else
            P.RecordNone(id)
        end
    end
    local st = Q.stats
    st.batches = st.batches + 1
    st.batchTime = st.batchTime + (GetTime() - waiting.sentAt)
    afterBatch()
end

sendBatch = function()
    if not run or waiting then return end
    if not ns.ahOpen then Q.Stop() return end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        if not pollTimer then
            local t0 = GetTime()
            status(L["Waiting for the server..."])
            pollTimer = C_Timer.NewTicker(THROTTLE_POLL, function()
                if C_AuctionHouse.IsThrottledMessageSystemReady() then
                    Q.stats.throttleWait = Q.stats.throttleWait + (GetTime() - t0)
                    pollTimer:Cancel(); pollTimer = nil
                    sendBatch()
                end
            end)
        end
        return
    end
    if pollTimer then pollTimer:Cancel(); pollTimer = nil end
    local keys, ids = {}, {}
    local last = math.min(run.pos + ns.cfg.batchSize - 1, run.total)
    for i = run.pos, last do
        local id = run.queue[i]
        keys[#keys + 1] = C_AuctionHouse.MakeItemKey(id)
        ids[id] = true
    end
    run.pos = last + 1
    waiting = { ids = ids, sentAt = GetTime() }
    Q.stats.items = Q.stats.items + #keys
    C_AuctionHouse.SearchForItemKeys(keys, PRICE_SORT)
    timeoutTimer = C_Timer.NewTimer(BATCH_TIMEOUT, function()
        timeoutTimer = nil
        if not waiting then return end
        Q.stats.timeouts = Q.stats.timeouts + 1
        run.retry = run.retry or {}
        for id in pairs(waiting.ids) do run.retry[#run.retry + 1] = id end
        afterBatch()
    end)
end

onFailure = function()
    if waiting and run then
        for id in pairs(waiting.ids) do run.queue[#run.queue + 1] = id end
        run.total = #run.queue
        waiting = nil
        cancelTimers()
        C_Timer.After(2, sendBatch)
    end
end

onReady = function() if run and not waiting then sendBatch() end end

-- Items not checked recently; never-priced ones first
function Q.BuildQueue(manual)
    local fresh = manual and MANUAL_FRESH or AUTO_FRESH
    local never, stale = {}, {}
    for _, id in ipairs(ns.Bags.ItemIDs()) do
        local ago = P.CheckedAgo(id)
        if not ago then never[#never + 1] = id
        elseif ago >= fresh then stale[#stale + 1] = id end
    end
    for _, id in ipairs(stale) do never[#never + 1] = id end
    return never
end

-- auto = true: started when the auction house opens; silent when there is nothing to check
function Q.Start(auto)
    if run then if not auto then ns.Print(L["A price check is already running."]) end return end
    if not ns.ahOpen then ns.Print(L["Open the auction house first."]) return end
    Q.BagsChanged()
    local queue = Q.BuildQueue(not auto)
    if #queue == 0 then
        if not auto then ns.Print(L["Every item in your bags was checked a moment ago."]) end
        Q.StartListings(not auto)
        return
    end
    run = { queue = queue, pos = 1, total = #queue, found = 0, started = GetTime(), manual = not auto }
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_FAILURE", onFailure)
    ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", onReady)
    status(string.format(L["Checking prices of %d item types..."], run.total))
    sendBatch()
end

---------------------------------------------------------------------------
-- 2b. Listings of the items bait could have sent to a vendor, one at a time
---------------------------------------------------------------------------
local lrun, lwait, lTimer, lastSearch = nil, nil, nil, -100

function Q.ListingsBusy() return lrun ~= nil end

local function lcleanup()
    lrun, lwait, listingDone = nil, nil, nil
    if lTimer then lTimer:Cancel(); lTimer = nil end
end
function Q.StopListings() if lrun then lcleanup() end end

local nextListing

local function advance()
    if lTimer then lTimer:Cancel(); lTimer = nil end
    lwait = nil
    if lrun.pos > #lrun.queue then
        local n = lrun.read
        lcleanup()
        status(string.format(L["Listings read for %d items; prices use the going rate."], n))
        ns.Refresh()
    else
        status(string.format(L["Reading listings... %d / %d"], lrun.pos - 1, #lrun.queue))
        nextListing()
    end
end

nextListing = function()
    if not lrun or lwait then return end
    if not ns.ahOpen then Q.StopListings() return end
    local wait = LISTING_GAP - (GetTime() - lastSearch)
    if wait > 0 or not C_AuctionHouse.IsThrottledMessageSystemReady() then
        C_Timer.After(math.max(wait, THROTTLE_POLL), nextListing)
        return
    end
    local id = lrun.queue[lrun.pos]
    lrun.pos = lrun.pos + 1
    lwait = id
    lastSearch = GetTime()
    C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(id), PRICE_SORT, false)
    lTimer = C_Timer.NewTimer(LISTING_TIMEOUT, function()
        lTimer = nil
        if lwait then advance() end -- no answer: keep the price we have
    end)
end

-- Items a lowest price (not a going rate) sends to a vendor; most valuable first
function Q.ListingQueue(manual)
    local list = {}
    for id, r in pairs(ns.Advice.byItem) do
        if r.advice == "vendor" and r.ahEach and r.ahEach > 0 and not r.bound
            and (manual or (r.kind ~= P.RATE and r.kind ~= P.SCAN)) then
            list[#list + 1] = { id = id, value = r.ahEach * (r.count or 1) }
        end
    end
    table.sort(list, function(a, b) return a.value > b.value end)
    local ids = {}
    for i, e in ipairs(list) do ids[i] = e.id end
    return ids
end

function Q.StartListings(manual)
    if lrun or not ns.ahOpen then return end
    ns.Advice.Compute()
    local queue = Q.ListingQueue(manual)
    if #queue == 0 then return end
    lrun = { queue = queue, pos = 1, read = 0 }
    listingDone = function(id)
        if lrun and lwait == id then lrun.read = lrun.read + 1; advance() end
    end
    nextListing()
end

function Q.StatsText()
    local st = Q.stats
    if st.batches == 0 and st.timeouts == 0 and st.harvested == 0 then return L["no checks yet this session."] end
    return string.format(L["%d batches, %d items; %.1f s per batch, %d unanswered, %.0f s waiting for the server; %d prices read from other searches, %d full scans."],
        st.batches + st.timeouts, st.items, st.batches > 0 and st.batchTime / st.batches or 0,
        st.timeouts, st.throttleWait, st.harvested, st.scans)
end
