-- AHScout: 包里染色
-- 拍卖价 ≤ 卖店价 × 110%（可调）的物品在背包格子上盖一层绿色：挂拍卖行扣完手续费、押金、还得等，
-- 不如直接卖给商人。打开商人时在聊天框报一句有几格、卖店能得多少。
-- 只染色，不自动卖：卖不卖由玩家自己右键。
--
-- 安全写法（避免「插件被暴雪禁用」）：
--   · 不调用暴雪背包界面的函数、不 Hook 它的脚本、不往它的按钮上写字段或建贴图；
--   · 绿色是本插件自己的框（父框 UIParent），只是位置对齐到背包格子上，不接收鼠标；
--   · 对暴雪的格子按钮只做读取（是否显示、位置、所属包和格子号）。
-- 这样玩家右键卖店时，暴雪的代码不会碰到本插件改过的东西。
local ADDON, ns = ...
local B = {}
ns.Bags = B
B.marked = {}  -- ["bag:slot"] = { itemID, count, sell, ah, src }

local BAGS = { 0, 1, 2, 3, 4, 5 } -- 背包、四个包、材料包（没有的格数为 0）

function B.AHPrice(itemID) return ns.Sources.LastPrice(itemID) end

-- 包里能卖店的物品（给查询用：打开拍卖行时把它们也查一遍）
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

-- 算出哪些格子要染色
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
-- 绿色覆盖层：本插件自己的框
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

-- 找出正在显示的背包格子按钮（只读）：分开的包 ContainerFrame1..13，合并背包 ContainerFrameCombinedBags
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

-- 打开商人时报一句
function B.Report()
    local items, total = 0, 0
    for _, m in pairs(B.marked) do
        items = items + 1
        total = total + m.sell * m.count
    end
    if items > 0 then
        ns.Print(string.format("包里有 %d 格物品拍卖价不高于卖店价的 %d%%（已标绿），全部卖店约得 %s。",
            items, ns.cfg.bags.ratio * 100 + 0.5, ns.Money(total)))
    end
    if (B.unpriced or 0) > 0 then
        ns.Print(string.format("另有 %d 格物品还不知道拍卖价，打开拍卖行后插件会查。", B.unpriced))
    end
end

function B.Init()
    ns.On("BAG_UPDATE_DELAYED", B.Update)
    ns.On("MERCHANT_SHOW", function() B.Update(); B.Report() end)
    B.Update()
    -- 背包开关、翻页、换位置时格子会挪动：每 0.3 秒对一下位置（背包没打开时几乎不花时间）
    C_Timer.NewTicker(0.3, B.Paint)
end
