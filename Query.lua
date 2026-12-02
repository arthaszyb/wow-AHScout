-- BagWorth: auction price check for what is in your bags
-- Runs when the auction house opens (and from the "Check prices" button). Only item types in your bags
-- that can be auctioned are checked -- a few dozen, so it takes seconds, never a whole-house scan.
-- C_AuctionHouse.SearchForItemKeys in batches of 50 gives each item's lowest buyout and quantity on sale.
--   * marks update after every batch;
--   * skipped: items checked in the last 30 minutes (5 for a manual check); on automatic checks also items
--     Auctionator priced today;
--   * while the server throttles, readiness is polled every 0.25 s (the ready event alone can be missed);
--     a batch without an answer for 8 s is skipped and retried once at the end.
-- Then the listings of each item on sale are read one item at a time (C_AuctionHouse.SendSearchQuery,
-- at most 90 a minute, under the documented 100) to get the going rate instead of the lowest buyout:
-- items the quick check would send to a vendor first (a few cheap bait units can only make an item look
-- cheaper), then the rest by value.
local ADDON, ns = ...
local L = ns.L
local Q = {}
ns.Query = Q

local PRICE_SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }
local BATCH_TIMEOUT, THROTTLE_POLL = 8, 0.25
local AUTO_FRESH, MANUAL_FRESH = 30 * 60, 5 * 60

local run, waiting, timeoutTimer, pollTimer
Q.stats = { batches = 0, items = 0, batchTime = 0, timeouts = 0, throttleWait = 0 }

local function status(text) if ns.UI.SetStatus then ns.UI.SetStatus(text) end end
function Q.IsBusy() return run ~= nil or Q.ListingsBusy() end

local function cancelTimers()
    if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
    if pollTimer then pollTimer:Cancel(); pollTimer = nil end
end

local readResults, onFailure, onReady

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
    if Q.StopListings then Q.StopListings() end
end

local sendBatch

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

readResults = function()
    if not waiting then return end
    if not C_AuctionHouse.HasFullBrowseResults() then
        C_AuctionHouse.RequestMoreBrowseResults()
        return
    end
    local results = C_AuctionHouse.GetBrowseResults() or {}
    local seen = {}
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and waiting.ids[id] and r.minPrice and r.minPrice > 0 then
            local s = seen[id]
            if not s then s = { min = r.minPrice, qty = 0 }; seen[id] = s end
            if r.minPrice < s.min then s.min = r.minPrice end -- gear variants come as separate rows
            s.qty = s.qty + (r.totalQuantity or 0)
        end
    end
    -- none of ours, but something else: another addon's or the player's own search; keep waiting
    if not next(seen) and results[1] then return end
    for id in pairs(waiting.ids) do
        if seen[id] then
            ns.Prices.Set(id, seen[id].min, seen[id].qty)
            run.found = run.found + 1
        else
            ns.Prices.Set(id, nil)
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

function Q.BuildQueue(manual)
    local queue = {}
    local fresh = manual and MANUAL_FRESH or AUTO_FRESH
    for _, id in ipairs(ns.Bags.ItemIDs()) do
        local _, _, src, age = ns.Prices.Get(id)
        local skip = age and age < fresh and (src == "query" or src == "saved")
        if not manual and src == "Auctionator" and age == 0 then skip = true end
        if not skip then queue[#queue + 1] = id end
    end
    return queue
end

-- auto = true: started when the auction house opens; silent when there is nothing to check
function Q.Start(auto)
    if run then if not auto then ns.Print(L["A price check is already running."]) end return end
    if not ns.ahOpen then ns.Print(L["Open the auction house first."]) return end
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
-- Listings: going rate per item, one item at a time
---------------------------------------------------------------------------
local LISTING_GAP, LISTING_TIMEOUT = 0.67, 6     -- at most 90 searches a minute (documented limit: 100)
local lrun, lwait, lTimer, lastSearch = nil, nil, nil, -100

function Q.ListingsBusy() return lrun ~= nil end

local onCommodity, onItem
local function lcleanup()
    lrun, lwait = nil, nil
    if lTimer then lTimer:Cancel(); lTimer = nil end
    ns.Off("COMMODITY_SEARCH_RESULTS_UPDATED", onCommodity)
    ns.Off("ITEM_SEARCH_RESULTS_UPDATED", onItem)
end
function Q.StopListings() if lrun then lcleanup() end end

local nextListing

local function doneOne(id, listings)
    if lTimer then lTimer:Cancel(); lTimer = nil end
    lwait = nil
    if listings then
        local r = ns.Advice.byItem[id]
        local rate, below = ns.Prices.GoingRate(listings, r and r.count or 1)
        local min, qty = nil, 0
        for _, l in ipairs(listings) do
            if not min or l[1] < min then min = l[1] end
            qty = qty + l[2]
        end
        if rate then ns.Prices.SetRate(id, rate, min, qty, below) else ns.Prices.Set(id, nil) end
        lrun.read = lrun.read + 1
        ns.Refresh()
    end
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

onCommodity = function(itemID)
    if not lwait or lwait.id ~= itemID then return end
    local listings = {}
    for i = 1, (C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice and info.unitPrice > 0 then
            local q = (info.quantity or 0) - (info.numOwnerItems or 0) -- leave out your own listings
            if q > 0 then listings[#listings + 1] = { info.unitPrice, q } end
        end
    end
    doneOne(itemID, listings)
end

-- Item (non-commodity) auctions: buyoutAmount is per auction in some clients and per unit in others.
-- Take whichever reading matches the lowest unit price the quick check saw.
onItem = function(itemKey)
    if not lwait or not itemKey or lwait.id ~= itemKey.itemID then return end
    local rows = {}
    for i = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0 and not info.containsOwnerItem then
            rows[#rows + 1] = { info.buyoutAmount, math.max(1, info.quantity or 1) }
        end
    end
    local perAuction, perUnit = {}, {}
    local minA, minU
    for _, r in ipairs(rows) do
        local a = r[1] / r[2]
        perAuction[#perAuction + 1] = { a, r[2] }
        perUnit[#perUnit + 1] = { r[1], r[2] }
        minA = minA and math.min(minA, a) or a
        minU = minU and math.min(minU, r[1]) or r[1]
    end
    local seen = lwait.min or minA
    local useUnit = minU and seen and math.abs(minU - seen) < math.abs((minA or 0) - seen)
    doneOne(lwait.id, useUnit and perUnit or perAuction)
end

nextListing = function()
    if not lrun or lwait then return end
    if not ns.ahOpen then Q.StopListings() return end
    local wait = LISTING_GAP - (GetTime() - lastSearch)
    if wait > 0 or not C_AuctionHouse.IsThrottledMessageSystemReady() then
        C_Timer.After(math.max(wait, THROTTLE_POLL), nextListing)
        return
    end
    local entry = lrun.queue[lrun.pos]
    lrun.pos = lrun.pos + 1
    lwait = { id = entry.id, min = entry.min }
    lastSearch = GetTime()
    C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(entry.id), PRICE_SORT, false)
    lTimer = C_Timer.NewTimer(LISTING_TIMEOUT, function()
        lTimer = nil
        if lwait then doneOne(lwait.id, nil) end -- no answer: keep the quick-check price
    end)
end

-- Which items get their listings read: on sale, no going rate yet (or a manual check), vendor-advised first
function Q.ListingQueue(manual)
    local vendorFirst, rest = {}, {}
    for id, r in pairs(ns.Advice.byItem) do
        if r.ahEach and r.ahEach > 0 and not r.bound and (manual or not r.isRate) then
            local e = { id = id, min = r.lowest or r.ahEach, value = (r.ahEach or 0) * (r.count or 1) }
            if r.advice == "vendor" then vendorFirst[#vendorFirst + 1] = e else rest[#rest + 1] = e end
        end
    end
    local byValue = function(a, b) return a.value > b.value end
    table.sort(vendorFirst, byValue)
    table.sort(rest, byValue)
    for _, e in ipairs(rest) do vendorFirst[#vendorFirst + 1] = e end
    return vendorFirst
end

function Q.StartListings(manual)
    if lrun or not ns.ahOpen then return end
    ns.Advice.Compute()
    local queue = Q.ListingQueue(manual)
    if #queue == 0 then return end
    lrun = { queue = queue, pos = 1, read = 0 }
    ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", onCommodity)
    ns.On("ITEM_SEARCH_RESULTS_UPDATED", onItem)
    nextListing()
end

function Q.StatsText()
    local st = Q.stats
    if st.batches == 0 and st.timeouts == 0 then return L["no checks yet this session."] end
    return string.format(L["%d batches, %d items; %.1f s per batch, %d unanswered, %.0f s waiting for the server."],
        st.batches + st.timeouts, st.items, st.batches > 0 and st.batchTime / st.batches or 0,
        st.timeouts, st.throttleWait)
end
