-- BagWorth: core (saved data, settings, helpers, slash commands, event dispatch)
-- Looks only at your own bags. Reads public auction prices; never stores seller names, never uploads
-- anything, never buys, sells or posts.
local ADDON, ns = ...
local L = ns.L
ns.VERSION = "1.1.1"

local DEFAULTS = {
    autoQuery = true,       -- query bag item prices when the auction house opens
    useAuctionator = true,  -- also read prices Auctionator already has
    maxAgeDays = 3,         -- auction prices older than this are treated as unknown
    ratio = 1.10,           -- recommend the auction house only if its net (after the 5% cut) beats vendor x ratio
    tint = true,            -- mark bag slots
    border = false,         -- also draw a colored border (off: just a corner tag, clear of quality borders)
    tooltip = true,         -- add a BagWorth line to item tooltips
    merchantReport = true,  -- one chat line when a merchant opens
    learnVendor = true,     -- learn which items vendors buy or refuse from your own sales
    batchSize = 50,
    ignore = {},            -- items the player never wants marked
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
    local msg = "|cff33ccff[BagWorth]|r"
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

-- "5 min ago", "3 h ago", "2 d ago"
function ns.Age(seconds)
    if seconds < 3600 then return string.format(L["%d min ago"], math.max(1, math.floor(seconds / 60))) end
    if seconds < 86400 then return string.format(L["%d h ago"], math.floor(seconds / 3600)) end
    return string.format(L["%d d ago"], math.floor(seconds / 86400))
end

function ns.ItemName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if not name then C_Item.RequestLoadItemDataByID(itemID) end
    return name or ("#" .. itemID)
end

function ns.ItemLink(itemID)
    return select(2, C_Item.GetItemInfo(itemID)) or ns.ItemName(itemID)
end

-- Vendor sell price from the client data (static, cached once known)
function ns.SellPrice(itemID)
    local cache = BagWorthDB.sellPrice
    if cache[itemID] then return cache[itemID] end
    local sell = select(11, C_Item.GetItemInfo(itemID))
    if sell then
        cache[itemID] = sell
        return sell
    end
    C_Item.RequestLoadItemDataByID(itemID)
    return nil
end

-- Saved data of the current auction house (realm + faction: each is a separate market)
function ns.Realm()
    local key = (GetRealmName() or "?") .. "-" .. (UnitFactionGroup("player") or "?")
    local realms = BagWorthDB.realms
    realms[key] = realms[key] or { prices = {} }
    return realms[key], key
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_BAGWORTH1 = "/bagworth"
SLASH_BAGWORTH2 = "/bw"
SlashCmdList.BAGWORTH = function(msg)
    local cmd = ((msg or ""):match("^%s*(%S*)") or ""):lower()
    if cmd == "" or cmd == "show" then
        ns.UI.Toggle()
    elseif cmd == "scan" then
        ns.Query.Start()
    elseif cmd == "check" then
        ns.Prices.Check()
    elseif cmd == "reset" then
        local _, key = ns.Realm()
        BagWorthDB.realms[key] = nil
        ns.Print(string.format(L["Cleared prices for %s."], key))
        ns.Refresh()
    else
        ns.Print(L["/bw - open or close the BagWorth window"])
        ns.Print(L["/bw scan - price your bags now (auction house must be open)"])
        ns.Print(L["/bw check - show which price sources work"])
        ns.Print(L["/bw reset - forget auction prices for this realm and faction"])
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local handlers = {}
local f = CreateFrame("Frame")
ns.eventFrame = f
f:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if list then for _, h in ipairs(list) do h(...) end end
end)
-- Several modules may listen to the same event
function ns.On(event, fn)
    local list = handlers[event]
    if not list then list = {}; handlers[event] = list; f:RegisterEvent(event) end
    list[#list + 1] = fn
end
function ns.Off(event, fn)
    local list = handlers[event]
    if not list then return end
    for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end
    if #list == 0 then handlers[event] = nil; f:UnregisterEvent(event) end
end

-- Recompute advice and redraw everything that shows it
function ns.Refresh()
    ns.Advice.Compute()
    ns.Bags.Paint()
    ns.UI.Refresh()
end

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    BagWorthDB = BagWorthDB or {}
    BagWorthDB.realms = BagWorthDB.realms or {}
    BagWorthDB.sellPrice = BagWorthDB.sellPrice or {}
    BagWorthDB.vendor = BagWorthDB.vendor or {} -- learned: [itemID] = "buys" / "refuses"
    BagWorthDB.settings = BagWorthDB.settings or {}
    merge(BagWorthDB.settings, DEFAULTS)
    ns.cfg = BagWorthDB.settings
    ns.current = {} -- prices queried this session: [itemID] = { min, qty, t } or { none = true, t }
end)

ns.On("PLAYER_LOGIN", function()
    ns.Prices.Init()
    ns.Vendor.Init()
    ns.Bags.Init()
    ns.Refresh()
end)

ns.On("BAG_UPDATE_DELAYED", function() ns.Refresh() end)

-- If the game ever blocks an action and blames this addon, record which function it was
local function onBlocked(addon, func)
    if addon ~= ADDON then return end
    BagWorthDB.blocked = BagWorthDB.blocked or {}
    table.insert(BagWorthDB.blocked, { func = tostring(func), t = time() })
    while #BagWorthDB.blocked > 20 do table.remove(BagWorthDB.blocked, 1) end
    ns.Print(string.format(L["|cffff4040The game blocked an action: %s.|r Please report this line to the addon author."], tostring(func)))
end
ns.On("ADDON_ACTION_BLOCKED", onBlocked)
ns.On("ADDON_ACTION_FORBIDDEN", onBlocked)

ns.On("SAVED_VARIABLES_TOO_LARGE", function(name)
    if name ~= ADDON then return end
    ns.Print(L["|cffff4040Saved data is too large and could not be saved.|r Run /bw reset."])
end)

ns.On("AUCTION_HOUSE_SHOW", function()
    ns.ahOpen = true
    ns.Prices.PullAuctionator()
    ns.Refresh()
    if ns.cfg.autoQuery then
        C_Timer.After(2, function() if ns.ahOpen then ns.Query.Start(true) end end)
    end
end)

ns.On("AUCTION_HOUSE_CLOSED", function()
    ns.ahOpen = false
    ns.Query.Stop()
end)
