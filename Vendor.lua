-- BagWorth: does a vendor really buy it?
-- The client's vendor price is not always honored by the server. Status per item:
--   "buys"     confirmed: you sold it to a vendor, or wuxianwow.com confirmed it (Data.lua)
--   "refuses"  a vendor refused it, it is known to be refused (Data.lua), or the game marks it "no sell price"
--   "likely"   the client shows a vendor price but nobody has confirmed it yet
-- Learning uses events only (no hooks on Blizzard functions, nothing that could taint the merchant frame):
--   * a sale: while a merchant is open, an item stack shrinks and your money goes up -> "buys"
--   * a refusal: the game's "merchant doesn't buy that" error while you hover an item in your bags -> "refuses"
local ADDON, ns = ...
local L = ns.L
local V = {}
ns.Vendor = V

-- Returns status, price the vendor pays per unit (0 when refused)
function V.Status(itemID, hasNoValue)
    local learned = BagWorthDB.vendor[itemID]
    local sell = ns.SellPrice(itemID) or 0
    if hasNoValue or sell == 0 then return "refuses", 0 end
    if learned == "refuses" then return "refuses", 0 end
    if learned == "buys" or ns.DATA.vendorBuys[itemID] then return "buys", sell end
    if ns.DATA.vendorRefuses[itemID] then return "refuses", 0 end
    return "likely", sell
end

function V.Mark(itemID, status, quiet)
    if BagWorthDB.vendor[itemID] == status then return end
    BagWorthDB.vendor[itemID] = status
    if not quiet then
        if status == "refuses" then
            ns.Print(string.format(L["Noted: vendors don't buy %s."], ns.ItemLink(itemID)))
        end
    end
    ns.Refresh()
end

---------------------------------------------------------------------------
-- Learning from your own sales
---------------------------------------------------------------------------
local merchantOpen, snapshot, money = false, nil, 0

local function bagCounts()
    local counts = {}
    for _, slot in ipairs(ns.Bags.Slots()) do
        counts[slot.itemID] = (counts[slot.itemID] or 0) + slot.count
    end
    return counts
end

local function onBagsChanged()
    if not merchantOpen or not ns.cfg.learnVendor then return end
    local now, newMoney = bagCounts(), GetMoney()
    if newMoney > money and snapshot then
        for id, n in pairs(snapshot) do
            if (now[id] or 0) < n and (ns.SellPrice(id) or 0) > 0 then V.Mark(id, "buys", true) end
        end
    end
    snapshot, money = now, newMoney
end

-- The last bag item under the mouse (set by the tooltip hook in Bags.lua)
V.hover = nil -- { itemID, t }

local function onError(_, message)
    if not merchantOpen or not ns.cfg.learnVendor then return end
    local refusal = _G.ERR_VENDOR_DOESNT_BUY
    if not refusal or message ~= refusal then return end
    local h = V.hover
    if h and GetTime() - h.t < 3 then V.Mark(h.itemID, "refuses") end
end

function V.Init()
    ns.On("MERCHANT_SHOW", function()
        merchantOpen = true
        snapshot, money = bagCounts(), GetMoney()
    end)
    ns.On("MERCHANT_CLOSED", function() merchantOpen = false; snapshot = nil end)
    ns.On("BAG_UPDATE_DELAYED", onBagsChanged)
    ns.On("UI_ERROR_MESSAGE", onError)
end
