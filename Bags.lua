-- BagWorth: reading the bags, marking slots, tooltip lines
--
-- Marks work with Blizzard's bags and with the common bag addons, found by how their slot buttons tell
-- their bag and slot:
--   GetBagID() + GetID()     Blizzard bags, BetterBags, Baganator (live bags)
--   GetBag() + GetID()       Bagnon, Combuctor, Bagnonium (Wildpants family)
--   .bag + .slot             AdiBags
--   .bagID + .slotID         ElvUI, cargBags layouts
--   .BagID + .SlotID         other layouts that use that spelling
-- Before marking, the icon a button shows is compared with the item really in that bag slot, so offline
-- or other-character views, bank tabs and reused buttons are never marked wrongly. Bag addons that use
-- their own bag numbering (ArkInventory) fail that check and simply get no marks; tooltips still work.
--
-- No conflict with anyone else's UI:
--   * each mark is BagWorth's own frame (parent UIParent), placed over the slot, mouse disabled;
--   * other frames are only read; no hooks on their scripts or functions, no fields or textures added;
--   * the default mark is a small tag in the top-right corner, clear of quality borders, item counts,
--     junk coins and item-level text that Blizzard and bag addons draw; a full colored border is optional.
-- Tooltip lines use the game's tooltip post-call hook, which exists for addons to add lines.
local ADDON, ns = ...
local L = ns.L
local B = {}
ns.Bags = B

local BAGS = { 0, 1, 2, 3, 4, 5 } -- backpack, four bags, reagent bag (missing bags have 0 slots)

-- Every occupied bag slot
function B.Slots()
    local out = {}
    for _, bag in ipairs(BAGS) do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID then
                out[#out + 1] = { bag = bag, slot = slot, itemID = info.itemID, count = info.stackCount or 1,
                                  bound = info.isBound, hasNoValue = info.hasNoValue, quality = info.quality }
            end
        end
    end
    return out
end

-- Item types worth an auction price check (anything that can be auctioned)
function B.ItemIDs()
    local ids, seen = {}, {}
    for _, s in ipairs(B.Slots()) do
        if not s.bound and not seen[s.itemID] and not ns.cfg.ignore[s.itemID] then
            seen[s.itemID] = true
            ids[#ids + 1] = s.itemID
        end
    end
    return ids
end

---------------------------------------------------------------------------
-- Finding slot buttons (read only)
---------------------------------------------------------------------------
local function num(v) return type(v) == "number" and v or nil end

local function bagAndSlot(f)
    local bag, slot
    if type(f.GetBagID) == "function" then
        local ok, v = pcall(f.GetBagID, f); if ok then bag = num(v) end
    elseif type(f.GetBag) == "function" then
        local ok, v = pcall(f.GetBag, f); if ok then bag = num(v) end
    end
    if bag then
        local ok, v = pcall(f.GetID, f); if ok then slot = num(v) end
    else
        -- field conventions; rawget so nothing is triggered on frames with metatables
        bag = num(rawget(f, "bag")) or num(rawget(f, "bagID")) or num(rawget(f, "BagID"))
        slot = num(rawget(f, "slot")) or num(rawget(f, "slotID")) or num(rawget(f, "SlotID"))
    end
    if not bag or bag < 0 or bag > 5 or not slot or slot < 1 then return nil end
    return bag, slot
end

-- The icon a slot button shows, when it can be read
local ICON_KEYS = { "icon", "Icon", "IconTexture", "iconTexture" }
local function shownIcon(f)
    local tex
    for _, k in ipairs(ICON_KEYS) do
        local t = rawget(f, k)
        if type(t) == "table" and type(t.GetTexture) == "function" then tex = t; break end
    end
    if not tex and type(f.GetName) == "function" then
        local ok, name = pcall(f.GetName, f)
        local t = ok and name and _G[name .. "IconTexture"]
        if type(t) == "table" and type(t.GetTexture) == "function" then tex = t end
    end
    if not tex then return nil end
    local ok, v = pcall(tex.GetTexture, tex)
    return ok and v or nil
end

-- Does the button really show what is in that bag slot? (unknown icon -> trust the bag/slot)
local function showsSlot(f, bag, slot)
    local icon = shownIcon(f)
    if icon == nil then return true end
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if not info then return false end
    if type(icon) == "number" and type(info.iconFileID) == "number" then return icon == info.iconFileID end
    return true -- a texture path can't be compared with a file ID; trust the bag/slot
end
B.ShowsSlot = showsSlot

local buttons, lastScan = {}, -100

-- Walk all frames once and keep the visible bag slot buttons. Throttled by the caller.
function B.Discover()
    lastScan = GetTime()
    local found = {}
    local f = EnumerateFrames()
    while f do
        local ok, usable = pcall(function()
            if f.IsForbidden and f:IsForbidden() then return false end
            return f:IsVisible() and f:IsObjectType("Button")
        end)
        if ok and usable then
            local bag, slot = bagAndSlot(f)
            if bag then found[#found + 1] = { frame = f, bag = bag, slot = slot } end
        end
        f = EnumerateFrames(f)
    end
    buttons = found
    return #found
end

local function cacheStillValid()
    if #buttons == 0 then return false end
    for _, b in ipairs(buttons) do
        if not b.frame:IsVisible() then return false end
        local bag, slot = bagAndSlot(b.frame)
        if bag ~= b.bag or slot ~= b.slot then return false end -- slot buttons get reused by some bag addons
    end
    return true
end

---------------------------------------------------------------------------
-- Marks: BagWorth's own frames
---------------------------------------------------------------------------
local COLORS = {
    vendor  = { 0.15, 0.95, 0.3 },
    auction = { 0.25, 0.65, 1.0 },
}
local pool, used = {}, 0

local function edge(f, p1, p2, horizontal)
    local t = f:CreateTexture(nil, "OVERLAY")
    t:SetPoint(p1); t:SetPoint(p2)
    if horizontal then t:SetHeight(2) else t:SetWidth(2) end
    return t
end

local function acquire()
    used = used + 1
    local f = pool[used]
    if not f then
        f = CreateFrame("Frame", nil, UIParent)
        f:EnableMouse(false)
        f.edges = {
            edge(f, "TOPLEFT", "TOPRIGHT", true), edge(f, "BOTTOMLEFT", "BOTTOMRIGHT", true),
            edge(f, "TOPLEFT", "BOTTOMLEFT", false), edge(f, "TOPRIGHT", "BOTTOMRIGHT", false),
        }
        f.badgeBg = f:CreateTexture(nil, "OVERLAY")
        f.badgeBg:SetPoint("TOPRIGHT", -1, -1)
        f.badgeBg:SetSize(18, 11)
        f.badge = f:CreateFontString(nil, "OVERLAY")
        local font = _G.NumberFontNormalSmall or _G.GameFontHighlightSmall
        if font then f.badge:SetFontObject(font) else f.badge:SetFont(STANDARD_TEXT_FONT or "Fonts\\ARKai_T.ttf", 9) end
        f.badge:SetPoint("CENTER", f.badgeBg, "CENTER", 0, 0)
        pool[used] = f
    end
    return f
end

function B.Paint()
    used = 0
    if ns.cfg.tint then
        for _, b in ipairs(buttons) do
            local r = ns.Advice.bySlot[b.bag .. ":" .. b.slot]
            local c = r and COLORS[r.advice]
            if c and b.frame:IsVisible() and showsSlot(b.frame, b.bag, b.slot) then
                local f = acquire()
                f:ClearAllPoints()
                f:SetAllPoints(b.frame)
                f:SetFrameStrata(b.frame:GetFrameStrata())
                f:SetFrameLevel(b.frame:GetFrameLevel() + 5)
                local border = ns.cfg.border
                for _, e in ipairs(f.edges) do e:SetColorTexture(c[1], c[2], c[3], 0.9); e:SetShown(border) end
                f.badgeBg:SetColorTexture(0, 0, 0, 0.6)
                f.badge:SetText(r.advice == "vendor" and L["V"] or L["AH"])
                f.badge:SetTextColor(c[1], c[2], c[3])
                f:Show()
            end
        end
    end
    for i = used + 1, #pool do pool[i]:Hide() end
    B.painted = used
end

-- Bags open, close, page and get rearranged by bag addons: check twice a second (cheap), and look
-- for slot buttons again at most every 2 seconds when the known ones are gone or moved.
local function tick()
    if not ns.cfg.tint then return end
    if not cacheStillValid() then
        if GetTime() - lastScan < 2 then
            if used > 0 then B.Paint() end
            return
        end
        B.Discover()
    end
    B.Paint()
end
B.Tick = tick

---------------------------------------------------------------------------
-- Tooltip lines
---------------------------------------------------------------------------
local function bagCount(itemID)
    local r = ns.Advice.byItem[itemID]
    return r and r.count or 0
end

function B.TooltipLines(itemID)
    local lines = {}
    local count = bagCount(itemID)
    local r = ns.Advice.byItem[itemID] or ns.Advice.ForItem(itemID, 1, false, false, nil)
    local function add(text, cr, cg, cb) lines[#lines + 1] = { text, cr or 1, cg or 1, cb or 1 } end
    if r.advice == "vendor" then
        add(L["BagWorth: sell to a vendor"], 0.15, 0.95, 0.3)
    elseif r.advice == "auction" then
        add(L["BagWorth: list on the auction house"], 0.25, 0.65, 1.0)
    elseif r.advice == "unknown" then
        add(L["BagWorth: no auction price yet"], 0.8, 0.8, 0.8)
    end
    -- vendor line
    if r.status == "refuses" then
        add(L["Vendor: won't buy it"], 1, 0.5, 0.25)
    else
        local each = r.vendorEach or 0
        local text = string.format(L["Vendor: %s each"], ns.Money(each))
        if count > 1 then text = text .. string.format(L[" (%d in bags: %s)"], count, ns.Money(each * count)) end
        if r.status == "likely" then text = text .. L[", not confirmed yet"] end
        add(text)
    end
    -- auction line
    if r.bound then
        add(L["Auction: bound, can't be listed"], 0.7, 0.7, 0.7)
    elseif r.ahEach == nil then
        add(L["Auction: no price yet (checked when you open the auction house)"], 0.7, 0.7, 0.7)
    elseif r.ahEach == 0 then
        add(string.format(L["Auction: nobody is selling it (%s)"], ns.Age(r.age)), 0.7, 0.7, 0.7)
    elseif r.isRate then
        add(string.format(L["Auction: going rate %s each, you'd get %s after the cut"], ns.Money(r.ahEach), ns.Money(r.ahNet)))
        if r.lowest and r.lowest < r.ahEach and (r.bait or 0) > 0 then
            add(string.format(L["(lowest %s, but only %d cheap units; ignored)"], ns.Money(r.lowest), r.bait), 0.7, 0.7, 0.7)
        end
    else
        local text = string.format(L["Auction: lowest %s each, you'd get %s after the cut"], ns.Money(r.ahEach), ns.Money(r.ahNet))
        add(text)
        add(L["(lowest price only; listings are read at the auction house)"], 0.7, 0.7, 0.7)
        local src = string.format(L["(%s, %s)"], ns.Prices.SourceLabel(r.src), ns.Age(r.age))
        if count > 1 then src = string.format(L["%d in bags: %s "], count, ns.Money(r.ahNet * count)) .. src end
        add(src, 0.7, 0.7, 0.7)
    end
    return lines
end

local function onTooltip(tooltip, itemID)
    if not ns.cfg.tooltip or not itemID then return end
    -- remember which bag item is under the mouse (to learn vendor refusals)
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    if owner and bagAndSlot(owner) then ns.Vendor.hover = { itemID = itemID, t = GetTime() } end
    for _, l in ipairs(B.TooltipLines(itemID)) do tooltip:AddLine(l[1], l[2], l[3], l[4]) end
end

local function hookTooltips()
    local TDP = _G.TooltipDataProcessor
    if TDP and type(TDP.AddTooltipPostCall) == "function" and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TDP.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if tooltip == GameTooltip or tooltip == _G.ItemRefTooltip then onTooltip(tooltip, data and data.id) end
        end)
        return "postcall"
    end
    if GameTooltip.HasScript and GameTooltip:HasScript("OnTooltipSetItem") then
        GameTooltip:HookScript("OnTooltipSetItem", function(tooltip)
            local _, link = tooltip:GetItem()
            local id = link and tonumber(link:match("item:(%d+)"))
            onTooltip(tooltip, id)
        end)
        return "hookscript"
    end
    return nil
end

---------------------------------------------------------------------------
function B.Report()
    if not ns.cfg.merchantReport then return end
    local vSum, vN = ns.Advice.Total("vendor")
    local aSum, aN = ns.Advice.Total("auction")
    local _, uN = ns.Advice.Total("unknown")
    if vN + aN + uN == 0 then return end
    ns.Print(string.format(L["Sell to vendor: %d kinds, %s. Worth listing on the auction house: %d kinds, about %s."],
        vN, ns.Money(vSum), aN, ns.Money(aSum)))
    if uN > 0 then
        ns.Print(string.format(L["%d kinds have no auction price yet; open the auction house to check them."], uN))
    end
end

function B.Init()
    B.tooltipHook = hookTooltips()
    ns.On("MERCHANT_SHOW", function() ns.Refresh(); B.Discover(); B.Paint(); B.Report() end)
    C_Timer.NewTicker(0.5, tick)
end
