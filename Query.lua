-- AHScout: price queries
-- Never scans the whole auction house. Only queries sellable bag items plus the candidate items
-- picked from wuxianwow.com (Data.lua), with C_AuctionHouse.SearchForItemKeys in batches
-- (50 items by default), reading each item's lowest buyout and quantity on sale.
--
-- Kept fast so nobody has to wait at the auction house:
--   * results window and bag tint update after every batch, not at the end;
--   * most important first: bag items -> items near vendor price or confirmed vendor-sellable -> the rest;
--     within a tier, the item queried longest ago goes first;
--   * an automatic query stops after maxAuto items (150 by default); the rest come up next time;
--   * recently queried items are skipped (important ones 30 minutes, others 6 hours);
--     an automatic query also skips items Auctionator priced today;
--   * while the server throttles, readiness is polled every 0.25 s (not only the event, which can be missed);
--     a batch without an answer for 8 s is skipped and retried once at the end.
local ADDON, ns = ...
local L = ns.L
local Q = {}
ns.Query = Q

local PRICE_SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }
local BATCH_TIMEOUT = 8
local THROTTLE_POLL = 0.25

local run          -- current run: { queue, pos, total, found, started, skipped, retry, retried }
local waiting      -- current batch: { ids = {[id]=true}, sentAt }
local timeoutTimer, pollTimer

-- Session statistics, shown by /ahs check
Q.stats = { batches = 0, items = 0, batchTime = 0, timeouts = 0, throttleWait = 0 }

local function status(text) if ns.UI.SetStatus then ns.UI.SetStatus(text) end end

function Q.IsBusy() return run ~= nil end

local function cancelTimers()
    if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
    if pollTimer then pollTimer:Cancel(); pollTimer = nil end
end

local function cleanup()
    run, waiting = nil, nil
    cancelTimers()
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    ns.Off("AUCTION_HOUSE_BROWSE_FAILURE")
    ns.Off("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
end

function Q.Stop()
    if run then
        cleanup()
        status(L["Auction house closed; query stopped (prices found so far are kept)."])
    end
end

local sendBatch

local function progressText()
    local done = math.min(run.pos - 1, run.total)
    local text = string.format(L["Querying... %d / %d"], done, run.total)
    if done > 0 then
        local left = (GetTime() - run.started) / done * (run.total - done)
        text = text .. string.format(L[", about %d s left"], math.floor(left + 0.5))
    end
    return text
end

local function finishAll()
    local r = run
    cleanup()
    local msg = string.format(L["Query done: %d items, %d on sale, %.0f s."], r.total, r.found, GetTime() - r.started)
    if r.skipped > 0 then msg = msg .. " " .. string.format(L["%d more next time the auction house opens."], r.skipped) end
    status(msg)
    ns.Deals.Run()
end

local function afterBatch()
    waiting = nil
    cancelTimers()
    ns.Deals.Run(true) -- refresh window and bag tint after each batch; alert on new results
    if run.pos > run.total then
        -- retry the batches that got no answer, once
        if run.retry and #run.retry > 0 and not run.retried then
            run.retried = true
            for _, id in ipairs(run.retry) do run.queue[#run.queue + 1] = id end
            run.total = #run.queue
            run.retry = nil
            sendBatch()
        else
            finishAll()
        end
    else
        status(progressText())
        sendBatch()
    end
end

-- Read one batch's results
local function readResults()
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
            -- gear variants (suffixes) come as separate rows: take the lowest price, add quantities
            if r.minPrice < s.min then s.min = r.minPrice end
            s.qty = s.qty + (r.totalQuantity or 0)
        end
    end
    -- results contain none of our items but something else: another addon's or the player's search; keep waiting
    if not next(seen) and results[1] then return end
    local realm, now = ns.Realm(), time()
    for id in pairs(waiting.ids) do
        realm.queried[id] = now
        if seen[id] then
            ns.Sources.SetCurrent(id, seen[id].min, seen[id].qty, "query")
            run.found = run.found + 1
        else
            ns.Sources.MarkNone(id)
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
        -- wait for the server: listen for the event and also poll, in case the event already fired
        if not pollTimer then
            local t0 = GetTime()
            status(L["Waiting for the server to allow the next query..."])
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
        -- no answer for this batch: note it and retry at the end
        Q.stats.timeouts = Q.stats.timeouts + 1
        run.retry = run.retry or {}
        for id in pairs(waiting.ids) do run.retry[#run.retry + 1] = id end
        afterBatch()
    end)
end

---------------------------------------------------------------------------
-- Queue: most important first; within a tier, longest since last query first
---------------------------------------------------------------------------
local HOT_FRESH, COLD_FRESH = 30 * 60, 6 * 3600

-- Important: confirmed vendor-sellable by wuxianwow.com, or last price under 1.5x vendor price
local function isHot(id)
    if ns.SEED.vendorOK and ns.SEED.vendorOK[id] then return true end
    local sell = AHScoutDB.sellPrice[id]
    if not sell or sell == 0 then return false end
    local last = ns.Sources.LastPrice(id)
    return last ~= nil and last <= sell * 1.5
end

function Q.BuildQueue(manual)
    local realm, now = ns.Realm(), time()
    local tiers = { {}, {}, {} }
    local seen = {}
    local function consider(id, tier)
        if seen[id] or ns.IsIgnored(id) then return end
        seen[id] = true
        local cur = ns.current[id]
        if not manual and cur and cur.src == "Auctionator" then return end -- automatic: Auctionator priced it today
        if tier ~= 1 and isHot(id) then tier = 2 end
        local age = now - (realm.queried[id] or 0)
        local fresh = manual and 5 * 60 or (tier == 3 and COLD_FRESH or HOT_FRESH)
        if age < fresh then return end
        local t = tiers[tier]
        t[#t + 1] = { id = id, age = age }
    end
    if ns.cfg.bags.enabled then
        for _, id in ipairs(ns.Bags.SellableItemIDs()) do consider(id, 1) end
    end
    for _, id in ipairs(ns.Candidates()) do consider(id, 3) end
    local queue = {}
    for _, t in ipairs(tiers) do
        table.sort(t, function(a, b) return a.age > b.age end)
        for _, e in ipairs(t) do queue[#queue + 1] = e.id end
    end
    return queue
end

-- auto = true: started when the auction house opens; capped at maxAuto items; silent when nothing to do
function Q.Start(auto)
    if run then if not auto then ns.Print(L["A query is already running."]) end return end
    if not ns.ahOpen then ns.Print(L["Open the auction house first."]) return end
    local queue = Q.BuildQueue(not auto)
    local skipped = 0
    if auto and #queue > ns.cfg.maxAuto then
        skipped = #queue - ns.cfg.maxAuto
        for i = #queue, ns.cfg.maxAuto + 1, -1 do queue[i] = nil end
    end
    if #queue == 0 then
        if not auto then ns.Print(L["All items were queried moments ago; prices are fresh."]) end
        return
    end
    run = { queue = queue, pos = 1, total = #queue, found = 0, started = GetTime(), skipped = skipped }
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function()
        -- the server rejected this batch: put it back at the end and try again shortly
        if waiting and run then
            for id in pairs(waiting.ids) do run.queue[#run.queue + 1] = id end
            run.total = #run.queue
            waiting = nil
            cancelTimers()
            C_Timer.After(2, sendBatch)
        end
    end)
    ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
        if run and not waiting then sendBatch() end
    end)
    status(string.format(L["Querying %d items..."], run.total))
    sendBatch()
end

-- For /ahs check
function Q.StatsText()
    local st = Q.stats
    if st.batches == 0 and st.timeouts == 0 then return L["no queries yet this session."] end
    return string.format(L["%d batches, %d items this session; %.1f s per batch on average, %d batches unanswered, %.0f s waiting for the server."],
        st.batches + st.timeouts, st.items, st.batches > 0 and st.batchTime / st.batches or 0,
        st.timeouts, st.throttleWait)
end
