-- AHScout: 查询候选物品
-- 只查图鉴挑出来的几百件物品（Data.lua），不查整个拍卖行。
-- 用 C_AuctionHouse.SearchForItemKeys 一次查一批（默认 50 件），拿每件的最低一口价和在售数量。
-- 发送前看服务器的节流状态（IsThrottledMessageSystemReady），没准备好就等它通知，不硬发。
-- Auctionator 今天已经有价、或 15 分钟内查过的物品跳过。
local ADDON, ns = ...
local Q = {}
ns.Query = Q

local queue, pos, waiting, timeoutTimer, startedAt, found, total
local PRICE_SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0, reverseSort = false } }

local function status(text) if ns.UI.SetStatus then ns.UI.SetStatus(text) end end

function Q.IsBusy() return queue ~= nil end

local function cleanup()
    queue, waiting = nil, nil
    if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    ns.Off("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    ns.Off("AUCTION_HOUSE_BROWSE_FAILURE")
    ns.Off("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
end

function Q.Stop()
    if queue then
        cleanup()
        status("拍卖行已关闭，查询停止")
    end
end

local sendBatch

local function finishAll()
    local n = total
    cleanup()
    local msg = string.format("查询完成：%d 件物品，%d 件在售（%.0f 秒）", n, found, GetTime() - startedAt)
    status(msg)
    ns.Deals.Run()
end

-- 读一批的结果
local function readResults()
    if not waiting then return end
    if not C_AuctionHouse.HasFullBrowseResults() then
        C_AuctionHouse.RequestMoreBrowseResults()
        return
    end
    local seen = {}
    for _, r in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
        local id = r.itemKey and r.itemKey.itemID
        if id and waiting[id] and r.minPrice and r.minPrice > 0 then
            local s = seen[id]
            if not s then s = { min = r.minPrice, qty = 0 }; seen[id] = s end
            -- 装备的不同属性会分成几条，取最低价、数量相加
            if r.minPrice < s.min then s.min = r.minPrice end
            s.qty = s.qty + (r.totalQuantity or 0)
        end
    end
    -- 结果里一件都没有我们要的，说明这是别的插件或玩家自己的搜索，继续等
    local any = next(seen) ~= nil
    if not any and next(waiting) and C_AuctionHouse.GetBrowseResults()[1] then return end
    for id in pairs(waiting) do
        if seen[id] then
            ns.Sources.SetCurrent(id, seen[id].min, seen[id].qty, "查询")
            found = found + 1
        else
            ns.Sources.MarkNone(id)
        end
    end
    waiting = nil
    if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
    status(string.format("查询中… %d / %d", math.min(pos - 1, total), total))
    if pos > total then finishAll() else sendBatch() end
end

sendBatch = function()
    if not queue then return end
    if not ns.ahOpen then Q.Stop() return end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        status("等待服务器允许下一次查询…")
        return -- 等 AUCTION_HOUSE_THROTTLED_SYSTEM_READY
    end
    local keys = {}
    waiting = {}
    local last = math.min(pos + ns.cfg.batchSize - 1, total)
    for i = pos, last do
        local id = queue[i]
        keys[#keys + 1] = C_AuctionHouse.MakeItemKey(id)
        waiting[id] = true
    end
    pos = last + 1
    C_AuctionHouse.SearchForItemKeys(keys, PRICE_SORT)
    timeoutTimer = C_Timer.NewTimer(20, function()
        timeoutTimer = nil
        if not waiting then return end
        -- 这一批没回应：跳过，继续下一批
        waiting = nil
        if pos > total then finishAll() else sendBatch() end
    end)
end

-- auto = true：打开拍卖行时自动触发，没东西要查就不说话
function Q.Start(auto)
    if queue then if not auto then ns.Print("正在查询，请稍候") end return end
    if not ns.ahOpen then ns.Print("请先打开拍卖行") return end
    local now = time()
    local list, seen = {}, {}
    local function consider(id)
        if seen[id] then return end
        seen[id] = true
        local cur = ns.current[id]
        local fresh = cur and (cur.src == "Auctionator" or now - cur.t < ns.cfg.freshSeconds)
        if not ns.IsIgnored(id) and (not auto or not fresh) then list[#list + 1] = id end
    end
    -- 包里能卖店的物品先查（包里染色要用它们的拍卖价），再查图鉴挑的候选物品
    if ns.cfg.bags.enabled then
        for _, id in ipairs(ns.Bags.SellableItemIDs()) do consider(id) end
    end
    for _, id in ipairs(ns.Candidates()) do consider(id) end
    if #list == 0 then
        if not auto then ns.Print("候选物品都有最新价格，不用查询") end
        return
    end
    queue, pos, total, found, startedAt = list, 1, #list, 0, GetTime()
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", readResults)
    ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function()
        -- 服务器拒绝了这一批：稍后重发
        if waiting then
            for _ in pairs(waiting) do pos = pos - 1 end
            waiting = nil
            if timeoutTimer then timeoutTimer:Cancel(); timeoutTimer = nil end
            C_Timer.After(5, sendBatch)
        end
    end)
    ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
        if queue and not waiting then sendBatch() end
    end)
    status(string.format("查询 %d 件候选物品…", total))
    sendBatch()
end
