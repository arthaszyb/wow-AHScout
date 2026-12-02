-- BagWorth: sell to a vendor, or list on the auction house?
-- For every bag slot:
--   vendor   the vendor pays at least about as much: auction net (going rate minus the 5% cut) <= vendor x ratio,
--            or the item can't be auctioned (bound) but a vendor buys it, or it is junk with no auction price
--   auction  the auction house pays clearly more (or vendors refuse it and someone is selling it)
--   unknown  no auction price yet, or nobody is selling it
--   none     nothing to do: vendors refuse it and it can't be auctioned or nobody sells it, or you hid it
-- The auction price is the going rate when known (see Prices.GoingRate), otherwise the lowest buyout;
-- r.isRate tells which.
local ADDON, ns = ...
local A = {}
ns.Advice = A

local AH_CUT = 0.05
A.bySlot = {}    -- ["bag:slot"] = record
A.byItem = {}    -- [itemID] = record with the bag total in .count
A.lists = { vendor = {}, auction = {}, unknown = {} }

function A.ForItem(itemID, count, bound, hasNoValue, quality)
    local status, vendorEach = ns.Vendor.Status(itemID, hasNoValue)
    local r = { itemID = itemID, count = count, status = status, vendorEach = vendorEach, bound = bound }
    if ns.cfg.ignore[itemID] then r.advice = "none"; return r end
    if bound then
        r.advice = vendorEach > 0 and "vendor" or "none"
        return r
    end
    local ah, qty, src, age, isRate, lowest, bait = ns.Prices.Get(itemID)
    r.ahEach, r.ahQty, r.src, r.age = ah, qty, src, age
    r.isRate, r.lowest, r.bait = isRate, lowest, bait
    if ah == nil or ah == 0 then
        if vendorEach > 0 and quality == 0 then
            r.advice = "vendor"            -- junk: always the vendor's
        elseif ah == 0 and vendorEach == 0 then
            r.advice = "none"              -- checked: nobody sells it, and vendors don't buy it
        else
            r.advice = "unknown"
        end
        return r
    end
    r.ahNet = ah * (1 - AH_CUT)
    if vendorEach > 0 and r.ahNet <= vendorEach * ns.cfg.ratio then
        r.advice = "vendor"
    else
        r.advice = "auction"
    end
    return r
end

local function byValue(a, b) return (a.total or 0) > (b.total or 0) end

function A.Compute()
    local bySlot, byItem = {}, {}
    for _, s in ipairs(ns.Bags.Slots()) do
        local r = A.ForItem(s.itemID, s.count, s.bound, s.hasNoValue, s.quality)
        bySlot[s.bag .. ":" .. s.slot] = r
        local t = byItem[s.itemID]
        if not t then
            t = {}
            for k, v in pairs(r) do t[k] = v end
            t.count = 0
            byItem[s.itemID] = t
        end
        t.count = t.count + s.count
    end
    local lists = { vendor = {}, auction = {}, unknown = {} }
    for _, t in pairs(byItem) do
        if t.advice == "vendor" then
            t.total = t.vendorEach * t.count
        elseif t.advice == "auction" then
            t.total = t.ahNet * t.count
        else
            t.total = (t.vendorEach or 0) * t.count
        end
        if lists[t.advice] then table.insert(lists[t.advice], t) end
    end
    for _, l in pairs(lists) do table.sort(l, byValue) end
    A.bySlot, A.byItem, A.lists = bySlot, byItem, lists
end

function A.Total(kind)
    local sum, n = 0, 0
    for _, t in ipairs(A.lists[kind]) do sum = sum + (t.total or 0); n = n + 1 end
    return sum, n
end
