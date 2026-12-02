-- BagWorth: auction price check for what is in your bags
-- Runs when the auction house opens (and from the "Check prices" button). Only item types in your bags
-- that can be auctioned are checked -- a few dozen, so it takes seconds, never a whole-house scan.
-- C_AuctionHouse.SearchForItemKeys in batches of 50 gives each item's lowest buyout and quantity on sale.
--   * marks update after every batch;
--   * skipped: items checked in the last 30 minutes (5 for a manual check); on automatic checks also items
--     Auctionator priced today;
--   * while the server throttles, readiness is polled every 0.25 s (the ready event alone can be missed);
--     a batch without an answer for 8 s is skipped and retried once at the end.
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
function Q.IsBusy() return run ~= nil end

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
end

local sendBatch

local function finish()
    local r = run
    cleanup()
    status(string.format(L["Prices checked: %d item types, %d on sale (%.0f s)."], r.total, r.found, GetTime() - r.started))
    ns.Refresh()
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
        return
    end
    run = { queue = queue, pos = 1, total = #queue, found = 0, started = GetTime() }
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_FAILURE", onFailure)
    ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", onReady)
    status(string.format(L["Checking prices of %d item types..."], run.total))
    sendBatch()
end

function Q.StatsText()
    local st = Q.stats
    if st.batches == 0 and st.timeouts == 0 then return L["no checks yet this session."] end
    return string.format(L["%d batches, %d items; %.1f s per batch, %d unanswered, %.0f s waiting for the server."],
        st.batches + st.timeouts, st.items, st.batches > 0 and st.batchTime / st.batches or 0,
        st.timeouts, st.throttleWait)
end
