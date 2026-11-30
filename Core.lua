-- AHScout: 核心（存档、设置、工具函数、命令、事件）
-- 只读拍卖行公开挂单价格；不保存卖家名字，不上传任何数据，不自动购买。
local ADDON, ns = ...
ns.VERSION = "0.5.0"

local DEFAULTS = {
    keepDays = 14,            -- 每件物品保留几天的日最低价
    autoQuery = true,         -- 打开拍卖行时自动查询候选物品
    maxAuto = 150,            -- 打开拍卖行时自动查询最多几件（按要紧程度排，其余下次再查）
    batchSize = 50,           -- 每次向服务器查询多少件物品
    autoOpen = true,          -- 有结果时自动打开结果窗口
    sound = true,             -- 有结果时播放提示音
    useAuctionator = true,    -- 读取 Auctionator 已有的价格
    useSeed = true,           -- 自己的历史不足时，用图鉴的价格起步
    vendor = {
        minProfit = 50,       -- 低于商店价：每个至少赚多少铜（默认 50 铜）
    },
    dip = {
        refDays = 14,         -- 合理价：最近多少天的日最低价取中位
        minDays = 3,          -- 至少几天历史才用自己的合理价
        maxRatio = 0.65,      -- 最低价 ≤ 合理价 × 这个比例才算「明显低于」
        minProfit = 1000,     -- 按合理价挂回去（扣 5% 手续费）每个至少赚多少铜（默认 10 银）
        includeGear = false,  -- 装备有随机属性，同一物品价差很大，默认不判断
    },
    bags = {
        enabled = true,       -- 包里拍卖价不高于卖店价 × ratio 的物品染绿
        ratio = 1.10,
    },
    ignore = {},
    noVendor = { [5530] = true }, -- 商人实际不收的物品（致盲粉：客户端写 1银25铜，商人不收）
    framePos = nil,
}

local function merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            merge(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

---------------------------------------------------------------------------
-- 工具
---------------------------------------------------------------------------
function ns.Print(...)
    local msg = "|cff33ccff[AHScout]|r"
    for i = 1, select("#", ...) do msg = msg .. " " .. tostring(select(i, ...)) end
    DEFAULT_CHAT_FRAME:AddMessage(msg)
end

-- 铜 → "1金2银"
function ns.Money(c)
    if not c then return "-" end
    local neg = c < 0
    c = math.floor(math.abs(c) + 0.5)
    local g, s, b = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local out
    if g > 0 then
        out = string.format("%d金%d银", g, s)
    elseif s > 0 then
        out = string.format("%d银%d铜", s, b)
    else
        out = string.format("%d铜", b)
    end
    return (neg and "-" or "") .. out
end

function ns.Today()
    return tonumber(date("%Y%m%d"))
end

local dayCache = {}
function ns.DayNumber(day)
    local n = dayCache[day]
    if n then return n end
    local y, m, d = math.floor(day / 10000), math.floor(day / 100) % 100, day % 100
    n = math.floor(time({ year = y, month = m, day = d, hour = 12 }) / 86400)
    dayCache[day] = n
    return n
end

function ns.ItemName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if not name then C_Item.RequestLoadItemDataByID(itemID) end
    return name or ("#" .. itemID)
end

-- 商店收购价：物品数据是静态的，取到一次就存进存档
function ns.GetSellPrice(itemID)
    local cache = AHScoutDB.sellPrice
    if cache[itemID] then return cache[itemID] end
    local sell = select(11, C_Item.GetItemInfo(itemID))
    if sell then
        cache[itemID] = sell
        return sell
    end
    C_Item.RequestLoadItemDataByID(itemID)
    return nil
end

function ns.IsGear(itemID)
    local classID = select(6, C_Item.GetItemInfoInstant(itemID))
    return classID == 2 or classID == 4 -- 武器、护甲
end

function ns.IsIgnored(itemID)
    return ns.cfg.ignore[itemID] == true
end

function ns.PlayAlert()
    if not ns.cfg.sound then return end
    pcall(C_Sound.PlaySound, 8959) -- 8959 = 团队警告音
end

-- 候选物品：图鉴里挑出来的子集（Data.lua）
function ns.Candidates()
    if not ns.candidateList then
        local list = {}
        for id in pairs(ns.SEED.items) do list[#list + 1] = id end
        table.sort(list)
        ns.candidateList = list
    end
    return ns.candidateList
end

-- 当前拍卖行的存档（服务器 + 阵营，各拍卖行互不相通）
function ns.Realm()
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local realms = AHScoutDB.realms
    realms[key] = realms[key] or { items = {}, days = {} }
    realms[key].days = realms[key].days or {}
    realms[key].queried = realms[key].queried or {} -- 每件物品上次查询的时间
    return realms[key], key
end

-- 最近 refDays 天里有几天有价格数据
function ns.DataDays()
    local realm = ns.Realm()
    local cutoff = ns.DayNumber(ns.Today()) - ns.cfg.dip.refDays
    local n = 0
    for day in pairs(realm.days) do
        if ns.DayNumber(day) >= cutoff then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------------------
-- 命令（日常用窗口就够了）
---------------------------------------------------------------------------
local HELP = {
    "/ahs  —— 打开或关闭结果窗口（拍卖行上方也有按钮）",
    "/ahs scan  —— 立即查询候选物品（需打开拍卖行）",
    "/ahs check  —— 检查数据来源是否可用（Auctionator、拍卖行查询）",
    "/ahs reset  —— 清空当前服务器阵营的价格历史",
}

SLASH_AHSCOUT1 = "/ahs"
SLASH_AHSCOUT2 = "/ahscout"
SlashCmdList.AHSCOUT = function(msg)
    local cmd = ((msg or ""):match("^%s*(%S*)") or ""):lower()
    if cmd == "" or cmd == "show" then
        ns.UI.Toggle()
    elseif cmd == "scan" then
        ns.Query.Start()
    elseif cmd == "check" then
        ns.Sources.Check()
    elseif cmd == "reset" then
        local _, key = ns.Realm()
        AHScoutDB.realms[key] = nil
        ns.Print("已清空", key, "的价格历史")
    else
        for _, line in ipairs(HELP) do ns.Print(line) end
    end
end

---------------------------------------------------------------------------
-- 事件
---------------------------------------------------------------------------
local handlers = {}
local f = CreateFrame("Frame")
ns.eventFrame = f
f:SetScript("OnEvent", function(_, event, ...)
    local h = handlers[event]
    if h then h(...) end
end)
function ns.On(event, fn)
    handlers[event] = fn
    f:RegisterEvent(event)
end
function ns.Off(event)
    handlers[event] = nil
    f:UnregisterEvent(event)
end

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    AHScoutDB = AHScoutDB or {}
    AHScoutDB.realms = AHScoutDB.realms or {}
    AHScoutDB.sellPrice = AHScoutDB.sellPrice or {}
    AHScoutDB.settings = AHScoutDB.settings or {}
    merge(AHScoutDB.settings, DEFAULTS)
    ns.cfg = AHScoutDB.settings
    ns.current = {} -- 本次登录里每件物品的最新价格：{ min, qty, src, t }
end)

ns.On("PLAYER_LOGIN", function()
    ns.Stats.Prune(ns.Realm(), ns.Today(), ns.cfg.keepDays)
    ns.Sources.Init()
    ns.Bags.Init()
end)

-- 万一游戏又拦下了「被本插件污染」的受保护操作，记下是哪个函数，方便查原因
local function onBlocked(addon, func)
    if addon ~= ADDON then return end
    AHScoutDB.blocked = AHScoutDB.blocked or {}
    table.insert(AHScoutDB.blocked, { func = tostring(func), t = time() })
    while #AHScoutDB.blocked > 20 do table.remove(AHScoutDB.blocked, 1) end
    ns.Print("|cffff4040游戏拦下了一次操作：" .. tostring(func) .. "。|r请把这行发给插件作者。")
end
ns.On("ADDON_ACTION_BLOCKED", onBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", onBlocked)

ns.On("SAVED_VARIABLES_TOO_LARGE", function(name)
    if name ~= ADDON then return end
    ns.Print("|cffff4040存档太大，游戏没能保存价格历史。|r请在设置里把「保留天数」调小，或用 /ahs reset 清空。")
end)

ns.On("AUCTION_HOUSE_SHOW", function()
    ns.ahOpen = true
    if ns.UI.OnAuctionHouseShow then ns.UI.OnAuctionHouseShow() end
    -- 先用 Auctionator 已有的价格出结果，再查缺的
    ns.Sources.PullAuctionator()
    ns.Deals.Run(true)
    if ns.cfg.autoQuery then
        C_Timer.After(3, function() if ns.ahOpen then ns.Query.Start(true) end end)
    end
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
    ns.ahOpen = false
    ns.Query.Stop()
    if ns.UI.OnAuctionHouseClosed then ns.UI.OnAuctionHouseClosed() end
end)
