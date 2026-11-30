-- AHScout: bag tint
-- Bag items whose auction price <= vendor price x 110% (adjustable) get a green overlay: after the 5% cut,
-- the deposit and the wait, the auction house is not worth it -- just sell them to a vendor.
-- When a merchant opens, one chat line says how many slots and roughly how much the vendor pays.
-- Tint only; never sells anything. Selling is the player's own right-click.
--
-- Written so the game never blames this addon for a blocked action:
--   * no calls into Blizzard's bag UI functions, no hooks on its scripts, no fields or textures added to its buttons;
--   * the green overlay is this addon's own frame (parent UIParent), only positioned over the slot, mouse disabled;
--   * Blizzard's slot buttons are only read (visibility, position, bag and slot number).
-- So when the player right-clicks to sell, Blizzard's code touches nothing this addon changed.
local ADDON, ns = ...
local L = ns.L
local B = {}
ns.Bags = B
B.marked = {}  -- ["bag:slot"] = { itemID, count, sell, ah, src }

local BAGS = { 0, 1, 2, 3, 4, 5 } -- backpack, four bags, reagent bag (missing bags have 0 slots)

function B.AHPrice(itemID) return ns.Sources.LastPrice(itemID) end

-- Item IDs in the bags that can be sold to a vendor (queried along with the candidates)
function B.SellableItemIDs()
    local ids, seen = {}, {}
    for _, bag in ipairs(BAGS) do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID and not info.hasNoValue and not info.isBound and not seen[info.itemID] then
                seen[info.itemID] = true
                ids[#ids + 1] = info.itemID
            end
        end
    end
    return ids
end

-- Work out which slots to tint
function B.Compute()
    local marked = {}
    B.unpriced = 0
    if ns.cfg.bags.enabled then
        local ratio = ns.cfg.bags.ratio
        for _, bag in ipairs(BAGS) do
            for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
                local info = C_Container.GetContainerItemInfo(bag, slot)
                if info and info.itemID and not info.hasNoValue and not ns.cfg.noVendor[info.itemID] then
                    local sell = ns.GetSellPrice(info.itemID)
                    if sell and sell > 0 then
                        local ah, src = B.AHPrice(info.itemID)
                        if ah and ah <= sell * ratio then
                            marked[bag .. ":" .. slot] = { itemID = info.itemID, count = info.stackCount or 1,
                                                           sell = sell, ah = ah, src = src }
                        elseif not ah and not info.isBound then
                            B.unpriced = B.unpriced + 1
                        end
                    end
                end
            end
        end
    end
    B.marked = marked
    return marked
end

---------------------------------------------------------------------------
-- Green overlay: this addon's own frames
---------------------------------------------------------------------------
local pool, used = {}, 0

local function acquire()
    used = used + 1
    local f = pool[used]
    if not f then
        f = CreateFrame("Frame", nil, UIParent)
        f:EnableMouse(false)
        local t = f:CreateTexture(nil, "OVERLAY")
        t:SetAllPoints()
        t:SetColorTexture(0.1, 0.95, 0.25, 0.4)
        pool[used] = f
    end
    return f
end

-- Visible bag slot buttons (read only): separate bags ContainerFrame1..13, combined bag ContainerFrameCombinedBags
local PARENTS = { "ContainerFrameCombinedBags" }
for i = 1, 13 do PARENTS[#PARENTS + 1] = "ContainerFrame" .. i end

local function eachVisibleSlot(fn)
    for _, name in ipairs(PARENTS) do
        local parent = _G[name]
        if parent and parent:IsVisible() then
            for _, child in ipairs({ parent:GetChildren() }) do
                if child:IsVisible() and type(child.GetBagID) == "function" then
                    local ok, bag = pcall(child.GetBagID, child)
                    if ok and type(bag) == "number" then fn(child, bag, child:GetID()) end
                end
            end
        end
    end
end

function B.Paint()
    used = 0
    if ns.cfg.bags.enabled and next(B.marked) then
        eachVisibleSlot(function(button, bag, slot)
            if B.marked[bag .. ":" .. slot] then
                local f = acquire()
                f:ClearAllPoints()
                f:SetAllPoints(button)
                f:SetFrameStrata(button:GetFrameStrata())
                f:SetFrameLevel(button:GetFrameLevel() + 5)
                f:Show()
            end
        end)
    end
    for i = used + 1, #pool do pool[i]:Hide() end
    B.painted = used
end

function B.Update()
    B.Compute()
    B.Paint()
end

-- One chat line when a merchant opens
function B.Report()
    local items, total = 0, 0
    for _, m in pairs(B.marked) do
        items = items + 1
        total = total + m.sell * m.count
    end
    if items > 0 then
        ns.Print(string.format(L["%d bag slots have an auction price within %d%% of the vendor price (tinted green); a vendor pays about %s for all of them."],
            items, ns.cfg.bags.ratio * 100 + 0.5, ns.Money(total)))
    end
    if (B.unpriced or 0) > 0 then
        ns.Print(string.format(L["%d more bag slots have no auction price yet; AHScout queries them when the auction house opens."], B.unpriced))
    end
end

function B.Init()
    ns.On("BAG_UPDATE_DELAYED", B.Update)
    ns.On("MERCHANT_SHOW", function() B.Update(); B.Report() end)
    B.Update()
    -- slots move when bags open, close or change layout: realign every 0.3 s (nearly free while bags are closed)
    C_Timer.NewTicker(0.3, B.Paint)
end
