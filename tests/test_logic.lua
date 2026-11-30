-- 离线测试：模拟游戏接口与 Auctionator，检查查询、两类机会、图鉴起步价、Auctionator 读取、节流、忽略
-- 运行：在 AHScout 目录下 lua5.1 tests/test_logic.lua
local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end

---------------------------------------------------------------------------
-- 游戏接口的桩
---------------------------------------------------------------------------
local stubMT = {}
local function newStub() return setmetatable({}, stubMT) end
stubMT.__index = function() return newStub() end
stubMT.__call = function() return newStub() end

local eventFrame
CreateFrame = function()
    local f = newStub()
    local scripts, events = {}, {}
    rawset(f, "SetScript", function(_, k, fn) scripts[k] = fn end)
    rawset(f, "RegisterEvent", function(_, e) events[e] = true end)
    rawset(f, "UnregisterEvent", function(_, e) events[e] = nil end)
    rawset(f, "Fire", function(self, e, ...) if events[e] and scripts.OnEvent then scripts.OnEvent(self, e, ...) end end)
    eventFrame = eventFrame or f
    return f
end
UIParent, GameTooltip = newStub(), newStub()
tinsert, wipe = table.insert, function(t) for k in pairs(t) do t[k] = nil end return t end
IsShiftKeyDown = function() return false end
local chat = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) chat[#chat + 1] = m; if os.getenv("VERBOSE") then print(m) end end }
local function lastChat() return chat[#chat] or "" end
SlashCmdList = {}
GetRealmName = function() return "测试服" end
local faction = "Alliance"
UnitFactionGroup = function() return faction end

local fakeDay = 20261117
local function dayTime(day)
    return os.time({ year = math.floor(day / 10000), month = math.floor(day / 100) % 100, day = day % 100, hour = 12 })
end
local clock = 0
date = function(fmt, t)
    if t then return os.date(fmt, t) end
    return tostring(fakeDay)
end
time = function(t) if t then return os.time(t) end return dayTime(fakeDay) + clock end
GetTime = function() return clock end

local timers = {}
local delayed, tickers = {}, {}
C_Timer = {
    After = function(_, fn) timers[#timers + 1] = fn end,
    -- NewTimer / NewTicker：测试里手动触发（fireTimeouts / tick）
    NewTimer = function(_, fn)
        local h = { fn = fn }
        h.Cancel = function() h.cancelled = true end
        delayed[#delayed + 1] = h
        return h
    end,
    NewTicker = function(_, fn)
        local h = { fn = fn }
        h.Cancel = function() h.cancelled = true end
        tickers[#tickers + 1] = h
        return h
    end,
}
local function fireTimeouts()
    local list = delayed; delayed = {}
    for _, h in ipairs(list) do if not h.cancelled then h.fn() end end
end
local function tick()
    for _, h in ipairs(tickers) do if not h.cancelled then h.fn() end end
end
local function runTimers()
    local guard = 0
    while #timers > 0 and guard < 10000 do table.remove(timers, 1)(); guard = guard + 1 end
end
local sounds = 0
C_Sound = { PlaySound = function() sounds = sounds + 1 end }

local ITEMS = {
    [1] = { name = "测试布", sell = 100, class = 7 },
    [2] = { name = "测试皮", sell = 500, class = 7 },
    [3] = { name = "测试垃圾", sell = 5000, class = 15 },
    [4] = { name = "测试披风", sell = 100, class = 4 },
    [5] = { name = "未缓存物品", sell = 9000, class = 15, uncached = true },
    [6] = { name = "假收购价（像致盲粉）", sell = 125, class = 15 },
    [7] = { name = "常见价高于收购价", sell = 300, class = 15 },
}
C_Item = {
    GetItemInfo = function(id)
        local it = ITEMS[id]
        if not it or it.uncached then return nil end
        return it.name, "[" .. it.name .. "]", 1, 1, 1, "", "", 20, "", 0, it.sell
    end,
    GetItemInfoInstant = function(id) return id, "", "", "", 0, ITEMS[id] and ITEMS[id].class end,
    GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id].name end,
    RequestLoadItemDataByID = function(id) if ITEMS[id] then ITEMS[id].uncached = nil end end,
}

-- 拍卖行：market[itemID] = { min, qty }；查询后在下一次 runTimers 时发结果事件
local market, browse, sent, throttleReady = {}, {}, {}, true
C_AuctionHouse = {
    MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
    IsThrottledMessageSystemReady = function() return throttleReady end,
    SearchForItemKeys = function(keys)
        sent[#sent + 1] = #keys
        local res = {}
        for _, k in ipairs(keys) do
            local m = market[k.itemID]
            if m then res[#res + 1] = { itemKey = k, totalQuantity = m.qty, minPrice = m.min, containsOwnerItem = false } end
        end
        timers[#timers + 1] = function() browse = res; eventFrame:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end
    end,
    HasFullBrowseResults = function() return true end,
    RequestMoreBrowseResults = function() end,
    GetBrowseResults = function() return browse end,
}

-- Auctionator 的公开接口（模拟）
local atr = {}
local atrCallback
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id) assert(caller == "AHScout") return atr[id] and atr[id].price end,
    GetAuctionAgeByItemID = function(caller, id) return atr[id] and atr[id].age end,
    RegisterForDBUpdate = function(caller, cb) atrCallback = cb end,
} } }


-- 背包：bag 0 有 4 格
local bagItems = {
    [1] = { itemID = 3, stackCount = 5 },                   -- 拍卖 20 银 ≤ 卖店 50 银 → 标绿
    [2] = { itemID = 2, stackCount = 10 },                  -- 拍卖 40 银 远高于卖店 5 银 → 不标
    [3] = { itemID = 3, stackCount = 1, hasNoValue = true },-- 没有卖店价值 → 不标
    [4] = { itemID = 99, stackCount = 1 },                  -- 不知道拍卖价 → 不标
}
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end,
    GetContainerItemInfo = function(bag, slot) return bag == 0 and bagItems[slot] or nil end,
}
ITEMS[99] = { name = "无价物品", sell = 100, class = 15 }
local buttons = {}
for slot = 1, 4 do
    -- 普通表：和游戏里一样，没有的字段是 nil；插件不该往上写任何东西
    buttons[slot] = {
        GetBagID = function() return 0 end,
        GetID = function() return slot end,
        IsVisible = function() return true end,
        GetFrameStrata = function() return "MEDIUM" end,
        GetFrameLevel = function() return 3 end,
    }
end
ContainerFrame1 = {
    IsVisible = function() return true end,
    GetChildren = function() return buttons[1], buttons[2], buttons[3], buttons[4] end,
}
-- 暴雪背包界面的函数：插件不该调用
ContainerFrameUtil_EnumerateContainerFrames = function() error("插件不该调用暴雪背包函数") end
---------------------------------------------------------------------------
-- 载入插件
---------------------------------------------------------------------------
local ns = {}
for _, file in ipairs({ "Core.lua", "Data.lua", "Stats.lua", "Sources.lua", "Query.lua", "Deals.lua", "Bags.lua", "UI.lua" }) do
    assert(loadfile(file))("AHScout", ns)
end
check(#(function() local t = {} for k in pairs(ns.SEED.items) do t[#t + 1] = k end return t end)() > 500, "图鉴候选清单有 500 件以上")
-- 测试用小清单
ns.SEED = { source = "测试", day = 20261126, faction = "Alliance", items = { [1] = 3000, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0, [7] = 0 },
    vendorOK = { [3] = true, [5] = true } }

local ev = eventFrame
ev:Fire("ADDON_LOADED", "AHScout")
ev:Fire("PLAYER_LOGIN")
check(atrCallback ~= nil, "登录时向 Auctionator 注册了价格更新回调")
ns.cfg.autoQuery = false

local function openAndQuery(day)
    fakeDay = day
    ns.current = {}
    ev:Fire("AUCTION_HOUSE_SHOW")
    ns.Query.Start()
    runTimers()
    ev:Fire("AUCTION_HOUSE_CLOSED")
end

---------------------------------------------------------------------------
-- 10 天历史：物品 1 约 30 银、物品 2 约 1 金
---------------------------------------------------------------------------
market = { [1] = { min = 3000, qty = 200 }, [2] = { min = 10000, qty = 50 }, [4] = { min = 50000, qty = 6 },
           [6] = { min = 60, qty = 7000 }, [7] = { min = 500, qty = 40 } }
for day = 20261117, 20261126 do openAndQuery(day) end
check(ns.DataDays() == 10, "攒了 10 天历史，实际 " .. ns.DataDays())

-- 第 11 天：物品 2 最低 40 银；物品 3 最低 20 银（商店收 50 银）；物品 5 本地没缓存；物品 4 装备 1 金
market = { [1] = { min = 3000, qty = 200 }, [2] = { min = 4000, qty = 60 }, [3] = { min = 2000, qty = 3 },
           [4] = { min = 10000, qty = 7 }, [5] = { min = 1000, qty = 1 }, [6] = { min = 58, qty = 7000 }, [7] = { min = 100, qty = 3 } }
sounds = 0
fakeDay = 20261127
ns.current = {}
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
runTimers()
local r = ns.Deals.results

local function has(list, id) for _, x in ipairs(list) do if x.itemID == id then return x end end end
check(has(r.vendor, 3) and has(r.vendor, 3).profit == 3000, "物品 3：商店 50 银 - 最低 20 银 = 每个赚 30 银")
local d2 = has(r.dip, 2)
check(d2 and d2.ref == 10000 and d2.refNote == "自己 10 天", "物品 2 合理价 1 金（自己 10 天）")
check(d2 and math.abs(d2.profit - (10000 * 0.95 - 4000)) < 0.01, "物品 2 每个赚 = 合理价扣 5% - 最低价")
check(not has(r.dip, 4), "装备默认不判断低于合理价")
check(not has(r.dip, 1), "物品 1 价格正常，不应出现")
check(sounds >= 1, "有结果时响提示音")
-- 物品 5：第一次拿不到商店价，再算一次就有
ns.Deals.Recalc()
check(has(r.vendor, 5), "物品 5 数据加载后出现在低于商店价")
check(lastChat():find("低于商店价"), "查询完在聊天框说一句总结")

-- 商店收购价可信度
check(not has(r.vendor, 6), "平时就挂得比收购价低的物品（像致盲粉）不列进低于商店价")
check(has(r.vendor, 7), "自己记录的常见价高于收购价的物品可以列")
ns.cfg.noVendor[7] = true
ns.Deals.Recalc()
check(not has(r.vendor, 7), "标记「商人不收」后不再列")
ns.cfg.noVendor[7] = nil
check(ns.cfg.noVendor[5530] == true, "致盲粉默认标记为商人不收")

-- 忽略
ns.cfg.ignore[3] = true
ns.Deals.Recalc()
check(not has(r.vendor, 3), "忽略后物品 3 不再显示")
wipe(ns.cfg.ignore)

-- 15 分钟内自动查询跳过已查过的
local before = #sent
ns.Query.Start(true)
runTimers()
check(#sent == before, "刚查过的物品，自动查询不再发请求")
ev:Fire("AUCTION_HOUSE_CLOSED")

---------------------------------------------------------------------------
-- 图鉴起步价：新服务器没有历史
---------------------------------------------------------------------------
GetRealmName = function() return "新服" end
market = { [1] = { min = 1000, qty = 10 } }
openAndQuery(20261127)
local d1 = has(ns.Deals.results.dip, 1)
check(d1 and d1.ref == 3000 and d1.refNote == "图鉴 11-26", "没有历史时用图鉴起步价")
faction = "Horde"
ns.Deals.Recalc()
check(not has(ns.Deals.results.dip, 1), "部落不用联盟的图鉴起步价")
faction = "Alliance"
ns.cfg.useSeed = false
ns.Deals.Recalc()
check(not has(ns.Deals.results.dip, 1), "关掉图鉴起步价后不用")
ns.cfg.useSeed = true

---------------------------------------------------------------------------
-- Auctionator：今天的价格直接用；以前的价格补进历史；查询时跳过它今天有价的
---------------------------------------------------------------------------
GetRealmName = function() return "测试服" end
fakeDay = 20261128
ns.current = {}
atr = { [2] = { price = 4500, age = 0 }, [3] = { price = 1500, age = 0 }, [1] = { price = 2900, age = 3 } }
market = {}
sent = {}
ns.cfg.autoQuery = true
ev:Fire("AUCTION_HOUSE_SHOW")
check(ns.current[2] and ns.current[2].src == "Auctionator" and ns.current[2].min == 4500, "打开拍卖行先读 Auctionator 今天的价格")
check(has(ns.Deals.results.vendor, 3) and has(ns.Deals.results.dip, 2), "只靠 Auctionator 的价格也能出结果")
local realm = ns.Realm()
check(realm.items[1][20261125] ~= nil, "Auctionator 3 天前的价格补进了历史")
runTimers()
local total = 0
for _, n in ipairs(sent) do total = total + n end
check(total == 6, "自动查询查 Auctionator 今天没价的 5 件候选 + 包里 1 件没价的，实际 " .. total)
ev:Fire("AUCTION_HOUSE_CLOSED")

-- Auctionator 扫描后回调：自动重算
atr[3] = { price = 1000, age = 0 }
atrCallback()
runTimers()
check(ns.current[3].min == 1000, "Auctionator 更新后重新读取")

---------------------------------------------------------------------------
-- 节流：服务器没准备好时不发，等通知再发
---------------------------------------------------------------------------
ns.cfg.autoQuery = false
ns.current = {}
sent = {}
clock = clock + 7 * 3600 -- 过了 7 小时，上次查过的都该重查了
throttleReady = false
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
check(#sent == 0, "节流中不发查询")
throttleReady = true
ev:Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
check(#sent == 1, "收到服务器允许后才发")
runTimers()
check(not ns.Query.IsBusy(), "查询完回到空闲")

-- 别人的搜索结果不当成自己的
clock = clock + 7 * 3600
sent = {}
ns.current = {}
local realSearch = C_AuctionHouse.SearchForItemKeys
C_AuctionHouse.SearchForItemKeys = function(keys) sent[#sent + 1] = #keys end
ns.Query.Start()
browse = { { itemKey = { itemID = 999 }, minPrice = 1, totalQuantity = 1 } }
ev:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
check(ns.Query.IsBusy() and ns.current[1] == nil, "别的搜索结果不影响自己的查询")
-- 中途关闭拍卖行
ev:Fire("AUCTION_HOUSE_CLOSED")
check(not ns.Query.IsBusy(), "关闭拍卖行后停止查询")
C_AuctionHouse.SearchForItemKeys = realSearch


---------------------------------------------------------------------------
-- 包里染色
---------------------------------------------------------------------------
ns.current[3] = { min = 2000, qty = 3, src = "查询", t = time() }
ns.current[2] = { min = 4000, qty = 3, src = "查询", t = time() }
ns.Bags.Update()
local function tinted(slot) return ns.Bags.marked["0:" .. slot] ~= nil end
check(tinted(1), "拍卖价低于卖店价的物品标绿")
check(not tinted(2), "拍卖价远高于卖店价的物品不标")
check(not tinted(3), "没有卖店价值的物品不标")
check(not tinted(4), "不知道拍卖价的物品不标")
ns.current[3] = { min = 5400, qty = 3, src = "查询", t = time() }
ns.Bags.Update()
check(tinted(1), "拍卖价 54 银 ≤ 卖店 50 银 × 110% 也标绿")
ns.current[3] = { min = 5600, qty = 3, src = "查询", t = time() }
ns.Bags.Update()
check(not tinted(1), "拍卖价 56 银 > 55 银就不标，并清掉旧的绿色")
ns.cfg.bags.ratio = 1.2
ns.Bags.Update()
check(tinted(1), "比例调到 120% 后又标绿")
ns.cfg.noVendor[3] = true
ns.Bags.Update()
check(not tinted(1), "标记商人不收的物品不标")
ns.cfg.noVendor[3] = nil
ns.cfg.bags.enabled = false
ns.Bags.Update()
check(not tinted(1), "关掉功能后全部清掉")
ns.cfg.bags.enabled = true
ns.Bags.Update()
check(ns.Bags.painted == 1, "只给标绿的 1 格盖了覆盖层，实际 " .. tostring(ns.Bags.painted))
local keys = 0
for _, btn in ipairs(buttons) do for _ in pairs(btn) do keys = keys + 1 end end
check(keys == 4 * 5, "没有往暴雪的格子按钮上写任何字段")
ev:Fire("MERCHANT_SHOW")
local report = chat[#chat - 1] or ""
check(report:find("已标绿") and report:find("2金50银"), "打开商人时报件数和卖店总价（5 个 × 50 银）")
check(lastChat():find("还不知道拍卖价"), "还提示有几格不知道拍卖价")

-- 打开拍卖行时，包里能卖店的物品也查价格（排在候选物品前面）
clock = clock + 7 * 3600
local queried = {}
local realSearch2 = C_AuctionHouse.SearchForItemKeys
C_AuctionHouse.SearchForItemKeys = function(keys)
    for _, k in ipairs(keys) do queried[#queried + 1] = k.itemID end
    realSearch2(keys)
end
ns.current = {}
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
runTimers()
ev:Fire("AUCTION_HOUSE_CLOSED")
C_AuctionHouse.SearchForItemKeys = realSearch2
check(queried[1] == 3 and queried[2] == 2 and queried[3] == 99, "包里的物品先查，实际 " .. table.concat(queried, ","))
local n99 = 0
for _, id in ipairs(queried) do if id == 3 then n99 = n99 + 1 end end
check(n99 == 1, "同一物品只查一次")

-- 游戏拦下操作时记下来
ev:Fire("ADDON_ACTION_FORBIDDEN", "AHScout", "UseContainerItem()")
check(AHScoutDB.blocked and AHScoutDB.blocked[1].func == "UseContainerItem()" and lastChat():find("拦下"), "被拦下时记录并提示")
ev:Fire("ADDON_ACTION_FORBIDDEN", "别的插件", "X()")
check(#AHScoutDB.blocked == 1, "别的插件被拦不记")


---------------------------------------------------------------------------
-- 查询提速
---------------------------------------------------------------------------
local realSearch3 = C_AuctionHouse.SearchForItemKeys
local order = {}
C_AuctionHouse.SearchForItemKeys = function(keys)
    for _, k in ipairs(keys) do order[#order + 1] = k.itemID end
    realSearch3(keys)
end
ns.cfg.batchSize = 1
atr = {} -- 这段不用 Auctionator 的价格
-- 优先级：包里的（3、2、99）→ 要紧的（图鉴确认能卖店的 5，价格贴近卖店价的 6、7）→ 其余（1、4）；自动查询最多 maxAuto 件
clock = clock + 7 * 3600
ns.current = {}
ns.cfg.maxAuto = 4
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start(true)
runTimers()
check(#order == 4, "自动查询只查前 maxAuto=4 件，实际 " .. #order)
check(order[1] == 3 and order[2] == 2 and order[3] == 99 and (order[4] == 5 or order[4] == 6 or order[4] == 7),
    "先查包里的，再查要紧的，实际 " .. table.concat(order, ","))
-- 刚查过的，下次自动查询跳过它们，轮到别的
order = {}
ns.Query.Start(true)
runTimers()
local again = false
for _, id in ipairs(order) do if id == 3 or id == 2 or id == 99 or id == 5 then again = true end end
check(#order > 0 and not again, "刚查过的跳过，轮到没查过的")
ev:Fire("AUCTION_HOUSE_CLOSED")

-- 节流：通知没来也能靠定时检查发出去
clock = clock + 7 * 3600
ns.current = {}
order = {}
throttleReady = false
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
check(#order == 0, "节流中不发")
throttleReady = true
tick() -- 没有通知，只靠定时检查
check(#order == 1, "定时检查发现可以发了就发")
runTimers()
ev:Fire("AUCTION_HOUSE_CLOSED")

-- 一批没回应：跳过，最后重试一次
clock = clock + 7 * 3600
ns.current = {}
order = {}
local silent = true
C_AuctionHouse.SearchForItemKeys = function(keys)
    for _, k in ipairs(keys) do order[#order + 1] = k.itemID end
    if not silent then realSearch3(keys) end
end
ns.cfg.maxAuto = 2
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start(true)
fireTimeouts()       -- 第 1 批没回应
silent = false
fireTimeouts()       -- 第 2 批也没回应（silent 在发送时已决定）
runTimers()
check(order[1] == order[3] and order[2] == order[4], "没回应的最后各重试一次：" .. table.concat(order, ","))
check(not ns.Query.IsBusy(), "重试完结束")
check(ns.Query.stats.timeouts >= 2, "记下没回应的批数")
ev:Fire("AUCTION_HOUSE_CLOSED")
C_AuctionHouse.SearchForItemKeys = realSearch3
ns.cfg.batchSize = 50
ns.cfg.maxAuto = 150

---------------------------------------------------------------------------
-- 其他
---------------------------------------------------------------------------
SlashCmdList.AHSCOUT("check")
check(table.concat(chat, "\n"):find("Auctionator：可用"), "/ahs check 报告 Auctionator 可用")
local dump = ""
for _, days in pairs(ns.Realm().items) do for _, s in pairs(days) do dump = dump .. s .. ";" end end
check(not dump:find("[^%d,;%-]"), "存档里只有数字（没有任何玩家信息）")
ev:Fire("SAVED_VARIABLES_TOO_LARGE", "AHScout")
check(lastChat():find("存档太大"), "存档过大时提醒")
ns.UI.Show()
ns.UI.Refresh()
check(true, "窗口构建无报错")
check(ns.Money(12345) == "1金23银" and ns.Money(250) == "2银50铜" and ns.Money(7) == "7铜", "金额格式")

print(string.format("passed %d, failed %d", passed, failed))
os.exit(failed == 0 and 0 or 1)
