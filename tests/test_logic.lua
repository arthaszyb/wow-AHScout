-- Offline tests: simulated game API and Auctionator. Covers queries, both opportunity kinds, starter prices,
-- Auctionator reads, throttling, hiding, bag tint and localization.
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
UIParent, GameTooltip = newStub(), newStub()
tinsert, wipe = table.insert, function(t) for k in pairs(t) do t[k] = nil end return t end
IsShiftKeyDown = function() return false end
local gameLocale = "enUS"
GetLocale = function() return gameLocale end
local chat = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) chat[#chat + 1] = m; if os.getenv("VERBOSE") then print(m) end end }
local function lastChat() return chat[#chat] or "" end
SlashCmdList = {}
GetRealmName = function() return "TestRealm" end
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
    -- NewTimer / NewTicker fire only when the test calls fireTimeouts() / tick()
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
    [1] = { name = "Test Cloth", sell = 100, class = 7 },
    [2] = { name = "Test Leather", sell = 500, class = 7 },
    [3] = { name = "Test Junk", sell = 5000, class = 15 },
    [4] = { name = "Test Cloak", sell = 100, class = 4 },
    [5] = { name = "Uncached Item", sell = 9000, class = 15, uncached = true },
    [6] = { name = "Fake Vendor Price (like Blinding Powder)", sell = 125, class = 15 },
    [7] = { name = "Usual Price Above Vendor", sell = 300, class = 15 },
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

-- Auction house: market[itemID] = { min, qty }; results are delivered on the next runTimers()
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

-- Auctionator public API (simulated)
local atr = {}
local atrCallback
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id) assert(caller == "AHScout") return atr[id] and atr[id].price end,
    GetAuctionAgeByItemID = function(caller, id) return atr[id] and atr[id].age end,
    RegisterForDBUpdate = function(caller, cb) atrCallback = cb end,
} } }


-- Bags: bag 0 has 4 slots
local bagItems = {
    [1] = { itemID = 3, stackCount = 5 },                   -- auction 20s <= vendor 50s -> tint
    [2] = { itemID = 2, stackCount = 10 },                  -- auction 40s far above vendor 5s -> no tint
    [3] = { itemID = 3, stackCount = 1, hasNoValue = true },-- no vendor value -> no tint
    [4] = { itemID = 99, stackCount = 1 },                  -- auction price unknown -> no tint
}
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end,
    GetContainerItemInfo = function(bag, slot) return bag == 0 and bagItems[slot] or nil end,
}
ITEMS[99] = { name = "Unpriced Item", sell = 100, class = 15 }
local buttons = {}
for slot = 1, 4 do
    -- plain tables, like in game: missing fields are nil; the addon must not write anything onto them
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
-- Blizzard bag UI function: the addon must not call it
ContainerFrameUtil_EnumerateContainerFrames = function() error("addon must not call Blizzard bag UI functions") end
---------------------------------------------------------------------------
-- Load the addon
---------------------------------------------------------------------------
local ns = {}
for _, file in ipairs({ "Locales.lua", "Core.lua", "Data.lua", "Stats.lua", "Sources.lua", "Query.lua", "Deals.lua", "Bags.lua", "UI.lua" }) do
    assert(loadfile(file))("AHScout", ns)
end
check(#(function() local t = {} for k in pairs(ns.SEED.items) do t[#t + 1] = k end return t end)() > 500, "bundled candidate list has more than 500 items")
-- small list for the tests
ns.SEED = { source = "test", day = 20261126, faction = "Alliance", items = { [1] = 3000, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0, [7] = 0 },
    vendorOK = { [3] = true, [5] = true } }

local ev = eventFrame
ev:Fire("ADDON_LOADED", "AHScout")
ev:Fire("PLAYER_LOGIN")
check(atrCallback ~= nil, "registers for Auctionator price updates at login")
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
-- 10 days of history: item 1 about 30s, item 2 about 1g
---------------------------------------------------------------------------
market = { [1] = { min = 3000, qty = 200 }, [2] = { min = 10000, qty = 50 }, [4] = { min = 50000, qty = 6 },
           [6] = { min = 60, qty = 7000 }, [7] = { min = 500, qty = 40 } }
for day = 20261117, 20261126 do openAndQuery(day) end
check(ns.DataDays() == 10, "10 days of history collected, got " .. ns.DataDays())

-- day 11: item 2 lowest 40s; item 3 lowest 20s (vendor pays 50s); item 5 not cached locally; item 4 (gear) 1g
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
check(has(r.vendor, 3) and has(r.vendor, 3).profit == 3000, "item 3: vendor 50s - lowest 20s = 30s profit each")
local d2 = has(r.dip, 2)
check(d2 and d2.ref == 10000 and d2.refNote == "own data, 10 days", "item 2 fair price 1g (own data, 10 days)")
check(d2 and math.abs(d2.profit - (10000 * 0.95 - 4000)) < 0.01, "item 2 profit = fair price minus 5% cut minus lowest")
check(not has(r.dip, 4), "gear excluded from below-fair-price by default")
check(not has(r.dip, 1), "item 1 priced normally, not listed")
check(sounds >= 1, "sound plays when results appear")
-- item 5: no vendor price at first, available on recalculation
ns.Deals.Recalc()
check(has(r.vendor, 5), "item 5 listed below vendor once its data loads")
check(lastChat():find("Below vendor price"), "one chat summary line after the query")

-- Trusting the vendor price
check(not has(r.vendor, 6), "item usually listed below vendor price (like Blinding Powder) is not listed")
check(has(r.vendor, 7), "item whose own usual price is above vendor price can be listed")
ns.cfg.noVendor[7] = true
ns.Deals.Recalc()
check(not has(r.vendor, 7), "not listed once marked vendor-won't-buy")
ns.cfg.noVendor[7] = nil
check(ns.cfg.noVendor[5530] == true, "Blinding Powder is marked vendor-won't-buy by default")

-- Hiding
ns.cfg.ignore[3] = true
ns.Deals.Recalc()
check(not has(r.vendor, 3), "item 3 gone once hidden")
wipe(ns.cfg.ignore)

-- automatic query skips items queried moments ago
local before = #sent
ns.Query.Start(true)
runTimers()
check(#sent == before, "no request for items queried moments ago")
ev:Fire("AUCTION_HOUSE_CLOSED")

---------------------------------------------------------------------------
-- Starter prices: a new realm without history
---------------------------------------------------------------------------
GetRealmName = function() return "NewRealm" end
market = { [1] = { min = 1000, qty = 10 } }
openAndQuery(20261127)
local d1 = has(ns.Deals.results.dip, 1)
check(d1 and d1.ref == 3000 and d1.refNote == "wuxianwow.com 11-26", "starter price used without history")
faction = "Horde"
ns.Deals.Recalc()
check(not has(ns.Deals.results.dip, 1), "Horde does not use the Alliance starter prices")
faction = "Alliance"
ns.cfg.useSeed = false
ns.Deals.Recalc()
check(not has(ns.Deals.results.dip, 1), "starter prices off -> not used")
ns.cfg.useSeed = true

---------------------------------------------------------------------------
-- Auctionator: today's prices used directly; older prices fill history; automatic query skips them
---------------------------------------------------------------------------
GetRealmName = function() return "TestRealm" end
fakeDay = 20261128
ns.current = {}
atr = { [2] = { price = 4500, age = 0 }, [3] = { price = 1500, age = 0 }, [1] = { price = 2900, age = 3 } }
market = {}
sent = {}
ns.cfg.autoQuery = true
ev:Fire("AUCTION_HOUSE_SHOW")
check(ns.current[2] and ns.current[2].src == "Auctionator" and ns.current[2].min == 4500, "Auctionator's prices read first when the auction house opens")
check(has(ns.Deals.results.vendor, 3) and has(ns.Deals.results.dip, 2), "results from Auctionator prices alone")
local realm = ns.Realm()
check(realm.items[1][20261125] ~= nil, "Auctionator price from 3 days ago fills history")
runTimers()
local total = 0
for _, n in ipairs(sent) do total = total + n end
check(total == 6, "automatic query covers 5 candidates without an Auctionator price today + 1 bag item, got " .. total)
ev:Fire("AUCTION_HOUSE_CLOSED")

-- Auctionator update callback triggers a recalculation
atr[3] = { price = 1000, age = 0 }
atrCallback()
runTimers()
check(ns.current[3].min == 1000, "re-read after Auctionator updates")

---------------------------------------------------------------------------
-- Throttle: nothing sent until the server is ready
---------------------------------------------------------------------------
ns.cfg.autoQuery = false
ns.current = {}
sent = {}
clock = clock + 7 * 3600 -- 7 hours later: everything is due again
throttleReady = false
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
check(#sent == 0, "nothing sent while throttled")
throttleReady = true
ev:Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
check(#sent == 1, "sent once the server allows")
runTimers()
check(not ns.Query.IsBusy(), "idle after the query")

-- Someone else's search results are not taken as ours
clock = clock + 7 * 3600
sent = {}
ns.current = {}
local realSearch = C_AuctionHouse.SearchForItemKeys
C_AuctionHouse.SearchForItemKeys = function(keys) sent[#sent + 1] = #keys end
ns.Query.Start()
browse = { { itemKey = { itemID = 999 }, minPrice = 1, totalQuantity = 1 } }
ev:Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
check(ns.Query.IsBusy() and ns.current[1] == nil, "foreign search results ignored")
-- auction house closed mid-query
ev:Fire("AUCTION_HOUSE_CLOSED")
check(not ns.Query.IsBusy(), "query stops when the auction house closes")
C_AuctionHouse.SearchForItemKeys = realSearch


---------------------------------------------------------------------------
-- Bag tint
---------------------------------------------------------------------------
ns.current[3] = { min = 2000, qty = 3, src = "query", t = time() }
ns.current[2] = { min = 4000, qty = 3, src = "query", t = time() }
ns.Bags.Update()
local function tinted(slot) return ns.Bags.marked["0:" .. slot] ~= nil end
check(tinted(1), "item with auction price below vendor price tinted")
check(not tinted(2), "item with auction price far above vendor price not tinted")
check(not tinted(3), "item without vendor value not tinted")
check(not tinted(4), "item without known auction price not tinted")
ns.current[3] = { min = 5400, qty = 3, src = "query", t = time() }
ns.Bags.Update()
check(tinted(1), "auction 54s <= vendor 50s x 110% also tinted")
ns.current[3] = { min = 5600, qty = 3, src = "query", t = time() }
ns.Bags.Update()
check(not tinted(1), "auction 56s > 55s not tinted, old tint cleared")
ns.cfg.bags.ratio = 1.2
ns.Bags.Update()
check(tinted(1), "tinted again at 120%")
ns.cfg.noVendor[3] = true
ns.Bags.Update()
check(not tinted(1), "vendor-won't-buy item not tinted")
ns.cfg.noVendor[3] = nil
ns.cfg.bags.enabled = false
ns.Bags.Update()
check(not tinted(1), "all cleared when the feature is off")
ns.cfg.bags.enabled = true
ns.Bags.Update()
check(ns.Bags.painted == 1, "overlay only on the 1 tinted slot, got " .. tostring(ns.Bags.painted))
local keys = 0
for _, btn in ipairs(buttons) do for _ in pairs(btn) do keys = keys + 1 end end
check(keys == 4 * 5, "nothing written onto Blizzard's slot buttons")
ev:Fire("MERCHANT_SHOW")
local report = chat[#chat - 1] or ""
check(report:find("tinted green") and report:find("2g 50s"), "merchant report: slots and vendor total (5 x 50s)")
check(lastChat():find("no auction price yet"), "also reports slots without an auction price")

-- bag items are queried too, before the candidates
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
check(queried[1] == 3 and queried[2] == 2 and queried[3] == 99, "bag items first, got " .. table.concat(queried, ","))
local n99 = 0
for _, id in ipairs(queried) do if id == 3 then n99 = n99 + 1 end end
check(n99 == 1, "each item queried once")

-- blocked actions are recorded
ev:Fire("ADDON_ACTION_FORBIDDEN", "AHScout", "UseContainerItem()")
check(AHScoutDB.blocked and AHScoutDB.blocked[1].func == "UseContainerItem()" and lastChat():find("blocked"), "recorded and reported when blocked")
ev:Fire("ADDON_ACTION_FORBIDDEN", "OtherAddon", "X()")
check(#AHScoutDB.blocked == 1, "other addons' blocks not recorded")


---------------------------------------------------------------------------
-- Query speed
---------------------------------------------------------------------------
local realSearch3 = C_AuctionHouse.SearchForItemKeys
local order = {}
C_AuctionHouse.SearchForItemKeys = function(keys)
    for _, k in ipairs(keys) do order[#order + 1] = k.itemID end
    realSearch3(keys)
end
ns.cfg.batchSize = 1
atr = {} -- no Auctionator prices in this section
-- priority: bag (3, 2, 99) -> important (5 confirmed vendor-sellable; 6, 7 near vendor price) -> rest (1, 4); capped at maxAuto
clock = clock + 7 * 3600
ns.current = {}
ns.cfg.maxAuto = 4
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start(true)
runTimers()
check(#order == 4, "automatic query stops at maxAuto=4, got " .. #order)
check(order[1] == 3 and order[2] == 2 and order[3] == 99 and (order[4] == 5 or order[4] == 6 or order[4] == 7),
    "bag items first, then important ones, got " .. table.concat(order, ","))
-- next automatic query skips those and moves on
order = {}
ns.Query.Start(true)
runTimers()
local again = false
for _, id in ipairs(order) do if id == 3 or id == 2 or id == 99 or id == 5 then again = true end end
check(#order > 0 and not again, "recently queried skipped, others get their turn")
ev:Fire("AUCTION_HOUSE_CLOSED")

-- throttle: polling sends even when the event never comes
clock = clock + 7 * 3600
ns.current = {}
order = {}
throttleReady = false
ev:Fire("AUCTION_HOUSE_SHOW")
ns.Query.Start()
check(#order == 0, "nothing sent while throttled")
throttleReady = true
tick() -- no event, polling only
check(#order == 1, "polling sends once the server allows")
runTimers()
ev:Fire("AUCTION_HOUSE_CLOSED")

-- unanswered batch: skipped, retried once at the end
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
fireTimeouts()       -- batch 1 unanswered
silent = false
fireTimeouts()       -- batch 2 unanswered too (silent was decided when it was sent)
runTimers()
check(order[1] == order[3] and order[2] == order[4], "each unanswered item retried once: " .. table.concat(order, ","))
check(not ns.Query.IsBusy(), "done after the retries")
check(ns.Query.stats.timeouts >= 2, "unanswered batches counted")
ev:Fire("AUCTION_HOUSE_CLOSED")
C_AuctionHouse.SearchForItemKeys = realSearch3
ns.cfg.batchSize = 50
ns.cfg.maxAuto = 150

---------------------------------------------------------------------------
-- Misc
---------------------------------------------------------------------------
SlashCmdList.AHSCOUT("check")
check(table.concat(chat, "\n"):find("Auctionator: available"), "/ahs check reports Auctionator available")
local dump = ""
for _, days in pairs(ns.Realm().items) do for _, s in pairs(days) do dump = dump .. s .. ";" end end
check(not dump:find("[^%d,;%-]"), "saved history holds numbers only (no player data)")
ev:Fire("SAVED_VARIABLES_TOO_LARGE", "AHScout")
check(lastChat():find("too large"), "warns when saved data is too large")
ns.UI.Show()
ns.UI.Refresh()
check(true, "window builds without errors")
check(ns.Money(12345) == "1g 23s" and ns.Money(250) == "2s 50c" and ns.Money(7) == "7c", "money format (English)")


---------------------------------------------------------------------------
-- Localization: zhCN client gets Chinese, anything else English
---------------------------------------------------------------------------
local function loadLocale(locale)
    gameLocale = locale
    local t = {}
    assert(loadfile("Locales.lua"))("AHScout", t)
    return t.L
end
local en = loadLocale("enUS")
check(en["Query now"] == "Query now" and en["%dg %ds"] == "%dg %ds", "enUS: keys are the English text")
local zh = loadLocale("zhCN")
check(zh["Query now"] == "立即查询" and zh["%dg %ds"] == "%d金%d银", "zhCN: Chinese text")
check(zh["Some new untranslated line"] == "Some new untranslated line", "zhCN: untranslated key falls back to English")
local tw = loadLocale("zhTW")
check(tw["Settings"] == "设置", "zhTW uses the Chinese table too")
local de = loadLocale("deDE")
check(de["Settings"] == "Settings", "other languages get English")
-- every key used in the code has a Chinese translation, and every format has the same placeholders
local keys, missing, badFormat = {}, {}, {}
for _, file in ipairs({ "Core.lua", "Stats.lua", "Sources.lua", "Query.lua", "Deals.lua", "Bags.lua", "UI.lua" }) do
    local src = assert(io.open(file)):read("*a")
    for k in src:gmatch('L%["(.-[^\\])"%]') do keys[k:gsub('\\"', '"'):gsub("\\n", "\n")] = true end
end
local function placeholders(str) local p = {} for f in str:gmatch("%%[%d%.]*[dfs%%]") do p[#p + 1] = f end return table.concat(p, " ") end
for k in pairs(keys) do
    if rawget(zh, k) == nil then missing[#missing + 1] = k
    elseif placeholders(k) ~= placeholders(zh[k]) then badFormat[#badFormat + 1] = k end
end
check(#missing == 0, "every key has a Chinese translation; missing: " .. table.concat(missing, " | "))
check(#badFormat == 0, "translations keep the same placeholders; wrong: " .. table.concat(badFormat, " | "))
gameLocale = "enUS"

print(string.format("passed %d, failed %d", passed, failed))
os.exit(failed == 0 and 0 or 1)
