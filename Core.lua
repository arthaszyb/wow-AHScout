-- AHScout: core (saved data, settings, helpers, slash commands, events)
-- Reads public auction prices only. Never stores seller names, never uploads anything, never buys.
local ADDON, ns = ...
local L = ns.L
ns.VERSION = "0.6.1"

local DEFAULTS = {
    keepDays = 14,            -- days of daily low prices kept per item
    autoQuery = true,         -- query prices automatically when the auction house opens
    maxAuto = 150,            -- max items per automatic query (most important first; the rest next time)
    batchSize = 50,           -- items per server request
    autoOpen = true,          -- open the results window when something new is found
    sound = true,             -- play a sound when something new is found
    useAuctionator = true,    -- read prices Auctionator already has
    useSeed = true,           -- use the bundled starter prices until own history is long enough
    vendor = {
        minProfit = 50,       -- below vendor price: minimum profit per item, in copper
    },
    dip = {
        refDays = 14,         -- fair price: median of the daily lows over this many days
        minDays = 3,          -- days of own history needed before using it
        maxRatio = 0.65,      -- flag when the lowest price <= fair price x this ratio
        minProfit = 1000,     -- minimum profit per item after relisting at fair price minus the 5% cut
        includeGear = false,  -- gear has random suffixes, so prices of one item ID vary a lot
    },
    bags = {
        enabled = true,       -- tint bag items whose auction price <= vendor price x ratio
        ratio = 1.10,
    },
    ignore = {},
    noVendor = { [5530] = true }, -- vendors don't actually buy these (Blinding Powder: client says 1s 25c)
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
-- Helpers
---------------------------------------------------------------------------
function ns.Print(...)
    local msg = "|cff33ccff[AHScout]|r"
    for i = 1, select("#", ...) do msg = msg .. " " .. tostring(select(i, ...)) end
    DEFAULT_CHAT_FRAME:AddMessage(msg)
end

-- copper -> "1g 23s" (localized)
function ns.Money(c)
    if not c then return "-" end
    local neg = c < 0
    c = math.floor(math.abs(c) + 0.5)
    local g, s, b = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local out
    if g > 0 then
        out = string.format(L["%dg %ds"], g, s)
    elseif s > 0 then
        out = string.format(L["%ds %dc"], s, b)
    else
        out = string.format(L["%dc"], b)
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

-- Vendor sell price: static item data, cached in saved variables once known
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
    return classID == 2 or classID == 4 -- weapon, armor
end

function ns.IsIgnored(itemID)
    return ns.cfg.ignore[itemID] == true
end

function ns.PlayAlert()
    if not ns.cfg.sound then return end
    pcall(C_Sound.PlaySound, 8959) -- 8959 = raid warning sound
end

-- Candidate items picked from wuxianwow.com (Data.lua)
function ns.Candidates()
    if not ns.candidateList then
        local list = {}
        for id in pairs(ns.SEED.items) do list[#list + 1] = id end
        table.sort(list)
        ns.candidateList = list
    end
    return ns.candidateList
end

-- Saved data for the current auction house (realm + faction; each is a separate market)
function ns.Realm()
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local realms = AHScoutDB.realms
    realms[key] = realms[key] or { items = {}, days = {} }
    realms[key].days = realms[key].days or {}
    realms[key].queried = realms[key].queried or {} -- last query time per item
    return realms[key], key
end

-- Number of days with price data within the last refDays days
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
-- Slash commands (the window covers everyday use)
---------------------------------------------------------------------------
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
        ns.Print(string.format(L["Cleared price history for %s."], key))
    else
        ns.Print(L["/ahs - open or close the results window (there is also a button above the auction house)"])
        ns.Print(L["/ahs scan - query prices now (auction house must be open)"])
        ns.Print(L["/ahs check - check which price sources work (Auctionator, auction house queries)"])
        ns.Print(L["/ahs reset - clear price history for this realm and faction"])
    end
end

---------------------------------------------------------------------------
-- Events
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
    ns.current = {} -- latest price per item this session: { min, qty, src, t }
end)

ns.On("PLAYER_LOGIN", function()
    ns.Stats.Prune(ns.Realm(), ns.Today(), ns.cfg.keepDays)
    ns.Sources.Init()
    ns.Bags.Init()
end)

-- If the game ever blocks a protected action and blames this addon, record which function it was
local function onBlocked(addon, func)
    if addon ~= ADDON then return end
    AHScoutDB.blocked = AHScoutDB.blocked or {}
    table.insert(AHScoutDB.blocked, { func = tostring(func), t = time() })
    while #AHScoutDB.blocked > 20 do table.remove(AHScoutDB.blocked, 1) end
    ns.Print(string.format(L["|cffff4040The game blocked an action: %s.|r Please send this line to the addon author."], tostring(func)))
end
ns.On("ADDON_ACTION_BLOCKED", onBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", onBlocked)

ns.On("SAVED_VARIABLES_TOO_LARGE", function(name)
    if name ~= ADDON then return end
    ns.Print(L["|cffff4040Saved data is too large and the game could not save the price history.|r Lower \"days of history\" or run /ahs reset."])
end)

ns.On("AUCTION_HOUSE_SHOW", function()
    ns.ahOpen = true
    if ns.UI.OnAuctionHouseShow then ns.UI.OnAuctionHouseShow() end
    -- Show results from Auctionator's prices first, then query what is missing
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
