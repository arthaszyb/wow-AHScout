-- BagWorth offline tests: simulated game API, bags, auction house, merchant and Auctionator.
-- Run from the addon folder: lua5.1 tests/test_logic.lua
local passed, failed = 0, 0
local function check(cond, name)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end

---------------------------------------------------------------------------
-- Game API stubs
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
UIParent = newStub()
tinsert, wipe = table.insert, function(t) for k in pairs(t) do t[k] = nil end return t end
local gameLocale = "enUS"
GetLocale = function() return gameLocale end
local chat = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) chat[#chat + 1] = m; if os.getenv("VERBOSE") then print(m) end end }
local function lastChat() return chat[#chat] or "" end
SlashCmdList = {}
GetRealmName = function() return "TestRealm" end
UnitFactionGroup = function() return "Alliance" end
local clock = 1000000
time = function(t) if t then return os.time(t) end return clock end
GetTime = function() return clock end
local money = 0
GetMoney = function() return money end
ERR_VENDOR_DOESNT_BUY = "That merchant doesn't buy that item."

local timers, delayed, tickers = {}, {}, {}
C_Timer = {
    After = function(_, fn) timers[#timers + 1] = fn end,
    NewTimer = function(_, fn) local h = { fn = fn }; h.Cancel = function() h.cancelled = true end; delayed[#delayed + 1] = h; return h end,
    NewTicker = function(_, fn) local h = { fn = fn }; h.Cancel = function() h.cancelled = true end; tickers[#tickers + 1] = h; return h end,
}
local function runTimers() local g = 0 while #timers > 0 and g < 10000 do table.remove(timers, 1)(); g = g + 1 end end
local function fireTimeouts() local l = delayed; delayed = {}; for _, h in ipairs(l) do if not h.cancelled then h.fn() end end end
local function tick() for _, h in ipairs(tickers) do if not h.cancelled then h.fn() end end end
C_Sound = { PlaySound = function() end }

-- Items: sell = client vendor price
local ITEMS = {
    [1]  = { name = "Linen Cloth", sell = 13 },
    [2]  = { name = "Silk Cloth", sell = 150 },
    [3]  = { name = "Broken Tooth", sell = 500, quality = 0 },
    [4]  = { name = "Soulbound Ring", sell = 2000 },
    [5]  = { name = "Quest Note", sell = 0 },
    [6]  = { name = "Blinding Powder", sell = 125 },
    [7]  = { name = "Rare Pattern", sell = 100 },
    [8]  = { name = "Mystery Gem", sell = 300 },
    [728] = { name = "Confirmed Vendor Item", sell = 1000 },
}
C_Item = {
    GetItemInfo = function(id) local it = ITEMS[id]; if not it then return nil end
        return it.name, "[" .. it.name .. "]", it.quality or 1, 1, 1, "", "", 20, "", 0, it.sell end,
    GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id].name end,
    RequestLoadItemDataByID = function() end,
}

-- Bags: bag 0, slots 1..9
local bag = {
    [1] = { itemID = 1, stackCount = 20 },                      -- AH 15c vs vendor 13c -> vendor
    [2] = { itemID = 2, stackCount = 10 },                      -- AH 80s vs vendor 1s50c -> auction
    [3] = { itemID = 3, stackCount = 2, quality = 0 },          -- junk, no AH price -> vendor
    [4] = { itemID = 4, stackCount = 1, isBound = true },       -- bound, vendor buys -> vendor
    [5] = { itemID = 5, stackCount = 1, hasNoValue = true },    -- no value -> none
    [6] = { itemID = 6, stackCount = 5 },                       -- vendors refuse (Data), AH 90c -> auction
    [7] = { itemID = 7, stackCount = 1 },                       -- not on sale -> unknown
    [8] = { itemID = 8, stackCount = 3 },                       -- not on sale -> unknown
    [9] = { itemID = 1, stackCount = 5 },                       -- second stack of linen
}
C_Container = {
    GetContainerNumSlots = function(b) return b == 0 and 9 or 0 end,
    GetContainerItemInfo = function(b, s) return b == 0 and bag[s] or nil end,
}

-- Auction house
local market, browse, sent, throttleReady = {}, {}, {}, true
C_AuctionHouse = {
    MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
    IsThrottledMessageSystemReady = function() return throttleReady end,
    SearchForItemKeys = function(keys)
        local ids = {}
        for _, k in ipairs(keys) do ids[#ids + 1] = k.itemID end
        sent[#sent + 1] = ids
        local res = {}
        for _, k in ipairs(keys) do
            local m = market[k.itemID]
            if m then res[#res + 1] = { itemKey = k, totalQuantity = m.qty, minPrice = m.min } end
        end
        timers[#timers + 1] = function() browse = res; eventFrame:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end
    end,
    HasFullBrowseResults = function() return true end,
    RequestMoreBrowseResults = function() end,
    GetBrowseResults = function() return browse end,
}

-- Auctionator public API (simulated)
local atr = {}
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id) assert(caller == "BagWorth") return atr[id] and atr[id].price end,
    GetAuctionAgeByItemID = function(_, id) return atr[id] and atr[id].age end,
    RegisterForDBUpdate = function() end,
} } }

-- Frames for slot-button discovery: Blizzard style (GetBagID), Bagnon style (GetBag), and unrelated ones.
-- Plain tables like in game: the addon must not write anything onto them.
local function slotButton(kind, b, s)
    local t = {}
    t.IsVisible = function() return not t.hidden end
    t.IsObjectType = function(_, ty) return ty == "Button" end
    t.GetID = function() return s end
    t.GetFrameStrata = function() return "MEDIUM" end
    t.GetFrameLevel = function() return 3 end
    if kind == "blizzard" then t.GetBagID = function() return b end else t.GetBag = function() return b end end
    return t
end
local allFrames = {}
for s = 1, 5 do allFrames[#allFrames + 1] = slotButton("blizzard", 0, s) end
for s = 6, 9 do allFrames[#allFrames + 1] = slotButton("bagnon", 0, s) end
allFrames[#allFrames + 1] = { IsVisible = function() return true end, IsObjectType = function() return true end, GetID = function() return 1 end }
allFrames[#allFrames + 1] = { IsForbidden = function() return true end, IsVisible = function() error("forbidden frame touched") end }
allFrames[#allFrames + 1] = slotButton("blizzard", -1, 1) -- bank slot: not a bag
local keyCount = {}
for i, f in ipairs(allFrames) do local n = 0 for _ in pairs(f) do n = n + 1 end keyCount[i] = n end
EnumerateFrames = function(prev)
    if not prev then return allFrames[1] end
    for i, f in ipairs(allFrames) do if f == prev then return allFrames[i + 1] end end
end

-- Tooltip
local tooltipLines, postCall, hoveredOwner = {}, nil, nil
GameTooltip = newStub()
rawset(GameTooltip, "AddLine", function(_, text) tooltipLines[#tooltipLines + 1] = text end)
rawset(GameTooltip, "GetOwner", function() return hoveredOwner end)
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) postCall = fn end }
Enum = { TooltipDataType = { Item = 0 }, AuctionHouseSortOrder = { Price = 0 } }

---------------------------------------------------------------------------
-- Load the addon
---------------------------------------------------------------------------
local ns = {}
for _, file in ipairs({ "Locales.lua", "Core.lua", "Data.lua", "Prices.lua", "Vendor.lua", "Advice.lua", "Bags.lua", "Query.lua", "UI.lua" }) do
    assert(loadfile(file))("BagWorth", ns)
end
local ev = eventFrame
ev:Fire("ADDON_LOADED", "BagWorth")
ns.cfg.autoQuery = false
ev:Fire("PLAYER_LOGIN")
check(postCall ~= nil and ns.Bags.tooltipHook == "postcall", "tooltip lines use the tooltip post-call hook")
ns.DATA.vendorRefuses[6] = true -- item 6 plays Blinding Powder in these tests

local function advice(slot) local r = ns.Advice.bySlot["0:" .. slot]; return r and r.advice end

---------------------------------------------------------------------------
-- Before any auction price
---------------------------------------------------------------------------
check(advice(3) == "vendor", "junk with a vendor price -> vendor without an auction price")
check(advice(4) == "vendor", "bound item a vendor buys -> vendor")
check(advice(5) == "unknown", "no sell price but tradeable -> unknown until checked")
check(advice(1) == "unknown" and advice(7) == "unknown", "tradeable items without an auction price -> unknown")

---------------------------------------------------------------------------
-- Opening the auction house prices the bags
---------------------------------------------------------------------------
market = { [1] = { min = 15, qty = 4000 }, [2] = { min = 8000, qty = 120 }, [6] = { min = 90, qty = 7000 } }
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
runTimers()
local q = {}
for _, batch in ipairs(sent) do for _, id in ipairs(batch) do q[#q + 1] = id end end
table.sort(q)
check(table.concat(q, ",") == "1,2,3,5,6,7,8", "checks only auctionable item types in the bags, once each: " .. table.concat(q, ","))
check(advice(1) == "vendor", "AH 15c, net 14.25c <= vendor 13c x 1.10 -> vendor")
check(advice(9) == "vendor", "second stack gets the same advice")
check(advice(2) == "auction", "AH 80s far above vendor 1s50c -> auction")
check(advice(6) == "auction", "vendors refuse Blinding Powder -> auction even at 90c")
check(advice(7) == "unknown" and advice(8) == "unknown", "nobody selling -> unknown")
check(advice(5) == "none", "no sell price and nobody selling it -> none")
local linen = ns.Advice.byItem[1]
check(linen.count == 25 and linen.total == 13 * 25, "linen total covers both stacks at vendor price")
check(math.abs(ns.Advice.byItem[2].total - 8000 * 0.95 * 10) < 0.01, "silk total = AH net x 10")
ns.cfg.ratio = 1.0; ns.Refresh()
check(advice(1) == "auction", "no margin required: 14.25c > 13c -> auction")
ns.cfg.ratio = 1.10; ns.Refresh()
ev:Fire("AUCTION_HOUSE_CLOSED")

---------------------------------------------------------------------------
-- Saved prices, age limit, Auctionator
---------------------------------------------------------------------------
ns.current = {}
clock = clock + 3600
ns.Refresh()
local _, _, src = ns.Prices.Get(2)
check(advice(2) == "auction" and src == "saved", "an hour-old saved price is still used")
clock = clock + 4 * 86400
ns.Refresh()
check(advice(2) == "unknown", "prices older than 3 days are dropped")
atr[2] = { price = 7000, age = 0 }
ns.Refresh()
local p, _, src2 = ns.Prices.Get(2)
check(p == 7000 and src2 == "Auctionator" and advice(2) == "auction", "Auctionator's price of today fills in")
atr[2] = { price = 7000, age = 5 }
ns.Refresh()
check(ns.Prices.Get(2) == nil, "Auctionator price older than 3 days ignored")

---------------------------------------------------------------------------
-- Automatic check, throttle, timeouts, foreign results
---------------------------------------------------------------------------
sent = {}
atr[2] = { price = 7000, age = 0 }
ns.cfg.autoQuery = true
ev:Fire("AUCTION_HOUSE_SHOW")
runTimers()
local auto = {}
for _, batch in ipairs(sent) do for _, id in ipairs(batch) do auto[id] = true end end
check(auto[1] and not auto[2], "automatic check skips what Auctionator priced today")
sent = {}
ns.Query.Start(true)
runTimers()
check(#sent == 0, "automatic check skips items checked minutes ago")
ev:Fire("AUCTION_HOUSE_CLOSED")
ns.cfg.autoQuery = false

clock = clock + 3600
sent = {}
throttleReady = false
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
check(#sent == 0, "nothing sent while throttled")
throttleReady = true
tick()
check(#sent == 1, "polling sends once the server allows, even without the event")
runTimers()
check(not ns.Query.IsBusy(), "done after the check")

clock = clock + 3600
local realSearch = C_AuctionHouse.SearchForItemKeys
C_AuctionHouse.SearchForItemKeys = function() end -- no answer
ns.Query.Start()
C_AuctionHouse.SearchForItemKeys = realSearch
fireTimeouts()
runTimers()
check(not ns.Query.IsBusy() and ns.Query.stats.timeouts >= 1, "unanswered batch retried once, then done")
C_AuctionHouse.SearchForItemKeys = function() end
clock = clock + 3600
ns.Query.Start()
browse = { { itemKey = { itemID = 999 }, minPrice = 1, totalQuantity = 1 } }
ev:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
check(ns.Query.IsBusy(), "someone else's search results are ignored")
ev:Fire("AUCTION_HOUSE_CLOSED")
check(not ns.Query.IsBusy(), "closing the auction house stops the check")
C_AuctionHouse.SearchForItemKeys = realSearch

---------------------------------------------------------------------------
-- Learning what vendors buy
---------------------------------------------------------------------------
check(ns.Vendor.Status(8) == "likely", "unconfirmed client vendor price is 'likely'")
check(ns.Vendor.Status(728) == "buys", "wuxianwow.com-confirmed item is 'buys'")
check(ns.Vendor.Status(6) == "refuses", "known refused item is 'refuses'")
ev:Fire("MERCHANT_SHOW")
local saved8 = bag[8]
bag[8] = nil
money = money + 900
ev:Fire("BAG_UPDATE_DELAYED")
check(ns.Vendor.Status(8) == "buys", "sold to a vendor -> learned 'buys'")
bag[8] = saved8
hoveredOwner = allFrames[7]
postCall(GameTooltip, { id = 7 })
ev:Fire("UI_ERROR_MESSAGE", 1, ERR_VENDOR_DOESNT_BUY)
check(ns.Vendor.Status(7) == "refuses", "merchant refused while hovering it -> learned 'refuses'")
check(lastChat():find("vendors don't buy"), "player told about the refusal")
hoveredOwner = allFrames[1]
postCall(GameTooltip, { id = 1 })
ev:Fire("UI_ERROR_MESSAGE", 1, "Inventory is full.")
check(ns.Vendor.Status(1) ~= "refuses", "other errors teach nothing")
ev:Fire("MERCHANT_CLOSED")
local saved1 = bag[1]
bag[1] = nil
money = money + 500
ev:Fire("BAG_UPDATE_DELAYED")
check(BagWorthDB.vendor[1] == nil, "no learning while no merchant is open")
bag[1] = saved1
hoveredOwner = nil

---------------------------------------------------------------------------
-- Marks on bag slots
---------------------------------------------------------------------------
clock = clock + 60
ns.current = {}
ns.Prices.Set(1, 15, 4000); ns.Prices.Set(2, 8000, 120); ns.Prices.Set(6, 90, 7000)
ns.Refresh()
check(ns.Bags.Discover() == 9, "finds the 9 bag slot buttons (Blizzard and Bagnon style), skips the rest")
ns.Bags.Paint()
local expected = 0
for s = 1, 9 do local a = advice(s); if a == "vendor" or a == "auction" then expected = expected + 1 end end
check(ns.Bags.painted == expected and expected > 0, "one mark per vendor/auction slot: " .. tostring(ns.Bags.painted) .. " vs " .. expected)
local changed = false
for i, f in ipairs(allFrames) do local n = 0 for _ in pairs(f) do n = n + 1 end if n ~= keyCount[i] then changed = true end end
check(not changed, "nothing written onto Blizzard's or other addons' buttons")
ns.cfg.tint = false; ns.Bags.Paint()
check(ns.Bags.painted == 0, "marks off -> none shown")
ns.cfg.tint = true
allFrames[1].hidden = true
clock = clock + 5
tick()
check(ns.Bags.painted < expected, "hidden slot buttons lose their mark")
allFrames[1].hidden = nil

---------------------------------------------------------------------------
-- Tooltip lines and merchant summary
---------------------------------------------------------------------------
tooltipLines = {}
postCall(GameTooltip, { id = 2 })
local tt = table.concat(tooltipLines, "\n")
check(tt:find("list on the auction house") and tt:find("80s 0c") and tt:find("10 in bags"), "tooltip: advice, AH price, bag total")
tooltipLines = {}
postCall(GameTooltip, { id = 6 })
check(table.concat(tooltipLines, "\n"):find("won't buy"), "tooltip: vendor won't buy")
ns.cfg.tooltip = false
tooltipLines = {}
postCall(GameTooltip, { id = 2 })
check(#tooltipLines == 0, "tooltip lines can be turned off")
ns.cfg.tooltip = true
local before = #chat
ev:Fire("MERCHANT_SHOW")
local report = table.concat(chat, "\n", before + 1)
check(report:find("Sell to vendor:") and report:find("Worth listing"), "merchant summary in chat")
ev:Fire("MERCHANT_CLOSED")

---------------------------------------------------------------------------
-- Misc
---------------------------------------------------------------------------
ev:Fire("ADDON_ACTION_FORBIDDEN", "BagWorth", "UseContainerItem()")
check(BagWorthDB.blocked and lastChat():find("blocked"), "blocked actions recorded and reported")
ns.UI.Show(); ns.UI.Refresh()
check(true, "window builds")
check(ns.Money(12345) == "1g 23s" and ns.Money(250) == "2s 50c" and ns.Money(7) == "7c", "money format")
local dump = ""
for _, s in pairs(ns.Realm().prices) do dump = dump .. s .. ";" end
check(not dump:find("[^%d,;%-]"), "saved prices hold numbers only")

---------------------------------------------------------------------------
-- Localization
---------------------------------------------------------------------------
local function loadLocale(locale) gameLocale = locale; local t = {}; assert(loadfile("Locales.lua"))("BagWorth", t); return t.L end
check(loadLocale("enUS")["Check prices"] == "Check prices", "enUS: English")
local zh = loadLocale("zhCN")
check(zh["Check prices"] == "立即询价" and zh["V"] == "店", "zhCN: Chinese")
check(loadLocale("zhTW")["Settings"] == "设置", "zhTW: Chinese")
check(loadLocale("deDE")["Settings"] == "Settings", "other languages: English")
local keys, missing, badFormat = {}, {}, {}
for _, file in ipairs({ "Core.lua", "Prices.lua", "Vendor.lua", "Advice.lua", "Bags.lua", "Query.lua", "UI.lua" }) do
    local src = assert(io.open(file)):read("*a")
    for k in src:gmatch('L%["(.-[^\\])"%]') do keys[(k:gsub('\\"', '"'):gsub("\\n", "\n"))] = true end
end
local function ph(str) local p = {} for f in str:gmatch("%%[%d%.]*[dfs%%]") do p[#p + 1] = f end return table.concat(p, " ") end
for k in pairs(keys) do
    if rawget(zh, k) == nil then missing[#missing + 1] = k
    elseif ph(k) ~= ph(zh[k]) then badFormat[#badFormat + 1] = k end
end
check(#missing == 0, "every key translated; missing: " .. table.concat(missing, " | "))
check(#badFormat == 0, "same placeholders in translations; wrong: " .. table.concat(badFormat, " | "))

print(string.format("passed %d, failed %d", passed, failed))
os.exit(failed == 0 and 0 or 1)
