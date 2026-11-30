-- AHScout: 查询物品价格
-- 不查整个拍卖行，只查：包里能卖店的物品 + 图鉴挑出的候选物品（Data.lua）。
-- 用 C_AuctionHouse.SearchForItemKeys 一次查一批（默认 50 件），拿每件的最低一口价和在售数量。
--
-- 为了快、不让人干等：
--   · 每批查完立刻更新结果窗口和包里标绿，不等全部查完；
--   · 先查要紧的：包里的物品 → 价格贴近卖店价或图鉴确认能卖店的 → 其余；同一档里先查最久没查的；
--   · 打开拍卖行时自动查询只查前 maxAuto 件（默认 150），其余下次再查，几次之后全部轮到；
--   · 查过的物品一段时间内不再查（要紧的 30 分钟，其余 6 小时）；Auctionator 今天有价的直接用；
--   · 服务器节流时每 0.25 秒看一次能不能发（不只等通知，避免卡住）；一批 8 秒没回应就跳过，最后重试一次。
local ADDON, ns = ...
local Q = {}
ns.Query = Q

local PRICE_SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }
local BATCH_TIMEOUT = 8
local THROTTLE_POLL = 0.25

local run          -- 当前这一轮：{ queue, pos, total, found, started, retried }
local waiting      -- 当前批：{ ids = {[id]=true}, sentAt }
local timeoutTimer, pollTimer

-- 统计（本次登录），/ahs check 里显示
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
        status("拍卖行已关闭，查询停止（已查到的价格都保留了）")
    end
end

local sendBatch

local function progressText()
    local done = math.min(run.pos - 1, run.total)
    local text = string.format("查询中… %d / %d", done, run.total)
    if done > 0 then
        local left = (GetTime() - run.started) / done * (run.total - done)
        text = text .. string.format("，约还要 %d 秒", math.floor(left + 0.5))
    end
    return text
end

local function finishAll()
    local r = run
    cleanup()
    local msg = string.format("查询完成：%d 件，%d 件在售，用时 %.0f 秒", r.total, r.found, GetTime() - r.started)
    if r.skipped > 0 then msg = msg .. string.format("（还有 %d 件下次打开拍卖行再查）", r.skipped) end
    status(msg)
    ns.Deals.Run()
end

local function afterBatch()
    waiting = nil
    cancelTimers()
    ns.Deals.Run(true) -- 每批查完就更新窗口和包里标绿；有新结果就提示
    if run.pos > run.total then
        -- 没回应的那些再试一次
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

-- 读一批的结果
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
            -- 装备的不同属性会分成几条，取最低价、数量相加
            if r.minPrice < s.min then s.min = r.minPrice end
            s.qty = s.qty + (r.totalQuantity or 0)
        end
    end
    -- 结果里一件都没有我们要的，却有别的东西：是别的插件或玩家自己的搜索，继续等
    if not next(seen) and results[1] then return end
    local realm, now = ns.Realm(), time()
    for id in pairs(waiting.ids) do
        realm.queried[id] = now
        if seen[id] then
            ns.Sources.SetCurrent(id, seen[id].min, seen[id].qty, "查询")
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
        -- 等服务器允许：既等通知，也定时看一眼，避免通知早就发过了而一直卡住
        if not pollTimer then
            local t0 = GetTime()
            status("等待服务器允许下一次查询…")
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
        -- 这一批没回应：记下来，最后再试一次
        Q.stats.timeouts = Q.stats.timeouts + 1
        run.retry = run.retry or {}
        for id in pairs(waiting.ids) do run.retry[#run.retry + 1] = id end
        afterBatch()
    end)
end

---------------------------------------------------------------------------
-- 排队：先查要紧的，同一档里先查最久没查的
---------------------------------------------------------------------------
local HOT_FRESH, COLD_FRESH = 30 * 60, 6 * 3600

-- 要紧：图鉴确认能卖店的，或上次的价格不到卖店价的 1.5 倍（随时可能跌破卖店价）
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
        if not manual and cur and cur.src == "Auctionator" then return end -- 自动查询：Auctionator 今天有价的不查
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

-- auto = true：打开拍卖行时自动触发，只查前 maxAuto 件，没东西要查就不说话
function Q.Start(auto)
    if run then if not auto then ns.Print("正在查询，请稍候") end return end
    if not ns.ahOpen then ns.Print("请先打开拍卖行") return end
    local queue = Q.BuildQueue(not auto)
    local skipped = 0
    if auto and #queue > ns.cfg.maxAuto then
        skipped = #queue - ns.cfg.maxAuto
        for i = #queue, ns.cfg.maxAuto + 1, -1 do queue[i] = nil end
    end
    if #queue == 0 then
        if not auto then ns.Print("这些物品刚查过，价格都是新的，不用再查") end
        return
    end
    run = { queue = queue, pos = 1, total = #queue, found = 0, started = GetTime(), skipped = skipped }
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function()
        -- 服务器拒绝了这一批：放回队尾稍后再查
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
    status(string.format("查询 %d 件物品…", run.total))
    sendBatch()
end

-- /ahs check 用
function Q.StatsText()
    local st = Q.stats
    if st.batches == 0 and st.timeouts == 0 then return "本次登录还没查询过。" end
    return string.format("本次登录查询了 %d 批 %d 件；每批平均 %.1f 秒，没回应 %d 批，等服务器允许共 %.0f 秒。",
        st.batches + st.timeouts, st.items, st.batches > 0 and st.batchTime / st.batches or 0,
        st.timeouts, st.throttleWait)
end
