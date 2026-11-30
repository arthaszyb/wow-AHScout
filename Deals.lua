-- AHScout: the two kinds of opportunity (alerts only, never buys)
--   vendor  lowest buyout below vendor sell price: buy and sell to a vendor, no risk
--   dip     lowest buyout well below the fair price: buy and relist at fair price (minus the 5% cut)
-- Prices are each item's cheapest buyout tier; how many sit at that tier is visible in the auction house.
local ADDON, ns = ...
local L = ns.L
local D = {}
ns.Deals = D
D.results = { vendor = {}, dip = {} }

local AH_CUT = 0.05
local function byProfit(a, b) return a.profit > b.profit end

-- The vendor price in the client data is not always honored: vendors refuse some items
-- (e.g. Blinding Powder, listed at 1s 25c in the client). It is trusted only when:
--   1. wuxianwow.com confirmed, by the game's rules, that vendors buy it (vendorOK in Data.lua); or
--   2. our own fair price is not below the vendor price -- if everyone normally lists it below the
--      vendor price, vendors clearly don't take it.
-- Items the player marked "vendor won't buy" are never trusted.
function D.VendorTrusted(id, sell, realm, today)
    if ns.cfg.noVendor[id] then return false end
    if ns.SEED.vendorOK and ns.SEED.vendorOK[id] then return true end
    local ref, _, isOwn = ns.Stats.Reference(realm, id, today, ns.cfg)
    return ref ~= nil and isOwn and ref >= sell
end

function D.Compute()
    local cfg, realm, today = ns.cfg, ns.Realm(), ns.Today()
    local vendor, dip = {}, {}
    for id, cur in pairs(ns.current) do
        if cur.min and not ns.IsIgnored(id) then
            local sell = ns.GetSellPrice(id)
            if sell and sell - cur.min >= cfg.vendor.minProfit and D.VendorTrusted(id, sell, realm, today) then
                vendor[#vendor + 1] = { itemID = id, unit = cur.min, ref = sell, profit = sell - cur.min,
                                        qty = cur.qty, src = cur.src }
            end
            if cfg.dip.includeGear or not ns.IsGear(id) then
                local ref, note = ns.Stats.Reference(realm, id, today, cfg)
                if ref and cur.min <= ref * cfg.dip.maxRatio then
                    local profit = ref * (1 - AH_CUT) - cur.min
                    if profit >= cfg.dip.minProfit then
                        dip[#dip + 1] = { itemID = id, unit = cur.min, ref = ref, profit = profit,
                                          qty = cur.qty, src = cur.src, refNote = note }
                    end
                end
            end
        end
    end
    table.sort(vendor, byProfit)
    table.sort(dip, byProfit)
    D.results.vendor, D.results.dip = vendor, dip
end

-- quiet = true: update the window only, no chat summary (on auction house open, Auctionator updates, each batch)
function D.Run(quiet)
    local before = #D.results.vendor + #D.results.dip
    D.Compute()
    local r = D.results
    local n = #r.vendor + #r.dip
    if not quiet then
        ns.Print(string.format(L["Below vendor price: %d. Below fair price: %d."], #r.vendor, #r.dip))
    end
    if n > before then -- alert and open the window only when something new turned up
        ns.PlayAlert()
        if ns.cfg.autoOpen then ns.UI.Show() end
    end
    ns.UI.Refresh()
    ns.Bags.Update()
end

function D.Recalc()
    D.Compute()
    ns.UI.Refresh()
    ns.Bags.Update()
end
