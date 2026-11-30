-- AHScout: 窗口
--   结果页：左键在拍卖行里搜这件物品，右键忽略它；鼠标悬停看详情
--   设置页：所有阈值点 [-] [+] 调，不用记命令
-- 只用基础的框体接口；暴雪模板和拍卖行界面的内部字段都包在 pcall 里，取不到就退回朴素的样式。
local ADDON, ns = ...
local UI = {}
ns.UI = UI

local ROWS, ROW_H, WIDTH, HEIGHT = 15, 20, 700, 500
local TABS = {
    { key = "vendor",   label = "低于商店价" },
    { key = "dip",      label = "低于合理价" },
    { key = "settings", label = "设置" },
}
local COLS = {
    { "物品", 200 }, { "最低价", 90 }, { "参考价", 90 }, { "每个赚", 90 }, { "在售", 60 }, { "价格来源", 120 },
}
local frame, rows, statusText, dataText, current, offset = nil, {}, nil, nil, "vendor", 0
local settingRows = {}

---------------------------------------------------------------------------
-- 小部件
---------------------------------------------------------------------------
local function Text(parent, size, r, g, b)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    local obj = size == "normal" and _G.GameFontNormal or _G.GameFontHighlightSmall
    if obj then fs:SetFontObject(obj) else fs:SetFont(STANDARD_TEXT_FONT or "Fonts\\ARKai_T.ttf", size == "normal" and 13 or 12) end
    if r then fs:SetTextColor(r, g, b) end
    return fs
end

local function Button(parent, label, w, h)
    local ok, b = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
    if not ok or not b then
        b = CreateFrame("Button", nil, parent)
        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.25, 0.2, 0.1, 0.9)
        b:SetFontString(Text(b))
    end
    b:SetSize(w, h or 22)
    b:SetText(label)
    return b
end

---------------------------------------------------------------------------
-- 拍卖行联动
---------------------------------------------------------------------------
local function itemLink(itemID)
    return select(2, C_Item.GetItemInfo(itemID)) or ns.ItemName(itemID)
end

-- 不去操作暴雪拍卖行界面的搜索框：从插件代码改暴雪界面会「污染」它，
-- 之后在拍卖行购买或右键卖店时，游戏会把受保护操作被拦下记到本插件头上并弹窗禁用。
-- 这里只在聊天框给出物品链接，按住 Shift 点链接即可放进搜索框。
local function searchInAH(itemID)
    ns.Print("在拍卖行搜索（Shift+点链接放进搜索框）：", itemLink(itemID))
end

-- 拍卖行上方放一个按钮：按钮属于本插件（父框是 UIParent），只是位置贴着拍卖行，不往暴雪界面里加东西
function UI.OnAuctionHouseShow()
    local ah = _G.AuctionHouseFrame
    if not ah then return end
    if not UI.ahButton then
        local b = Button(UIParent, "AHScout", 90, 22)
        b:SetScript("OnClick", function() UI.Toggle() end)
        UI.ahButton = b
    end
    UI.ahButton:ClearAllPoints()
    UI.ahButton:SetPoint("BOTTOMRIGHT", ah, "TOPRIGHT", 0, 2)
    UI.ahButton:Show()
end

function UI.OnAuctionHouseClosed()
    if UI.ahButton then UI.ahButton:Hide() end
end

---------------------------------------------------------------------------
-- 结果页
---------------------------------------------------------------------------
local function showTooltip(row)
    local x = row.data
    if not x then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. x.itemID)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("最低一口价：" .. ns.Money(x.unit) .. "（来自 " .. x.src .. "）", 1, 1, 1)
    if current == "vendor" then
        GameTooltip:AddLine("商店收购价：" .. ns.Money(x.ref) .. "，买下卖店每个赚 " .. ns.Money(x.profit), 1, 1, 1)
        GameTooltip:AddLine("先买 1 个卖给商人试一下，确认收了再多买", 1, 0.5, 0, true)
    else
        GameTooltip:AddLine(string.format("合理价：%s（%s）", ns.Money(x.ref), x.refNote), 1, 1, 1)
        GameTooltip:AddLine("按合理价挂回去、扣 5% 手续费后每个约赚 " .. ns.Money(x.profit), 1, 1, 1)
        GameTooltip:AddLine("要等有人买，不是马上到手", 0.8, 0.8, 0.8)
    end
    GameTooltip:AddLine("最低价那一档有几个，点进拍卖行看", 0.8, 0.8, 0.8)
    GameTooltip:AddLine(current == "vendor" and "左键：在拍卖行搜索    右键：标记「商人不收」"
        or "左键：在拍卖行搜索    右键：以后不再显示", 0.5, 0.8, 1)
    GameTooltip:Show()
end

local function buildList()
    local x = 18
    frame.headers = {}
    for i, col in ipairs(COLS) do
        local h = Text(frame, "normal")
        h:SetPoint("TOPLEFT", x, -64)
        h:SetText(col[1])
        frame.headers[i] = h
        x = x + col[2]
    end
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, frame)
        row:SetSize(WIDTH - 28, ROW_H)
        row:SetPoint("TOPLEFT", 14, -82 - (i - 1) * ROW_H)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.12)
        if i % 2 == 0 then
            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(1, 1, 1, 0.04)
        end
        row.cells = {}
        local cx = 4
        for c, col in ipairs(COLS) do
            local fs = Text(row)
            fs:SetPoint("LEFT", cx, 0)
            fs:SetWidth(col[2] - 6)
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            row.cells[c] = fs
            cx = cx + col[2]
        end
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            if not self.data then return end
            if button == "RightButton" and current == "vendor" then
                ns.cfg.noVendor[self.data.itemID] = true
                ns.Print("已记下：商人不收", itemLink(self.data.itemID), "，以后不再列进「低于商店价」")
                GameTooltip:Hide()
                ns.Deals.Recalc()
            elseif button == "RightButton" then
                ns.cfg.ignore[self.data.itemID] = true
                ns.Print("以后不再显示", itemLink(self.data.itemID), "（设置页可以清空忽略列表）")
                GameTooltip:Hide()
                ns.Deals.Recalc()
            else
                searchInAH(self.data.itemID)
            end
        end)
        row:SetScript("OnEnter", showTooltip)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = row
    end
    frame.empty = Text(frame, "normal", 0.7, 0.7, 0.7)
    frame.empty:SetPoint("TOP", 0, -140)
    frame.empty:SetWidth(WIDTH - 80)
end

local function refreshList()
    local list = ns.Deals.results[current] or {}
    local maxOffset = math.max(0, #list - ROWS)
    if offset > maxOffset then offset = maxOffset end
    for i = 1, ROWS do
        local row, x = rows[i], list[offset + i]
        row.data = x
        if x then
            local c = row.cells
            c[1]:SetText(ns.ItemName(x.itemID))
            c[2]:SetText(ns.Money(x.unit))
            c[3]:SetText(ns.Money(x.ref))
            c[4]:SetText("|cff40ff40" .. ns.Money(x.profit) .. "|r")
            c[5]:SetText(x.qty and tostring(x.qty) or "?")
            c[6]:SetText(x.src == "查询" and "刚查询" or x.src)
            row:Show()
        else
            row:Hide()
        end
    end
    local emptyText = ""
    if #list == 0 then
        if not next(ns.current) then
            emptyText = string.format("还没有价格。打开拍卖行会自动查询图鉴挑出的 %d 件物品，\n或点下面的「立即查询」。", #ns.Candidates())
        else
            emptyText = "现在没有符合条件的物品。"
            if current == "dip" and ns.DataDays() < ns.cfg.dip.minDays then
                emptyText = emptyText .. string.format("\n自己的价格历史 %d 天，满 %d 天前合理价用图鉴的起步价（只有部分物品有）。",
                    ns.DataDays(), ns.cfg.dip.minDays)
            end
        end
    end
    frame.empty:SetText(emptyText)
    frame.pageText:SetText(#list > ROWS and string.format("%d–%d / %d（滚轮翻页）", offset + 1,
        math.min(offset + ROWS, #list), #list) or "")
end

---------------------------------------------------------------------------
-- 设置页
---------------------------------------------------------------------------
local SETTINGS = {
    { label = "低于商店价：每个至少赚", get = function(c) return c.vendor.minProfit end,
      set = function(c, v) c.vendor.minProfit = v end, step = 10, min = 0, max = 1000000, fmt = ns.Money },
    { label = "低于合理价：单价不高于合理价的", get = function(c) return c.dip.maxRatio end,
      set = function(c, v) c.dip.maxRatio = v end, step = 0.05, min = 0.3, max = 0.9,
      fmt = function(v) return string.format("%d%%", v * 100 + 0.5) end },
    { label = "低于合理价：每个至少赚", get = function(c) return c.dip.minProfit end,
      set = function(c, v) c.dip.minProfit = v end, step = 100, min = 0, max = 10000000, fmt = ns.Money },
    { label = "低于合理价：也判断装备（随机属性会混在一起）", toggle = true,
      get = function(c) return c.dip.includeGear end, set = function(c, v) c.dip.includeGear = v end },
    { label = "打开拍卖行时自动查询候选物品", toggle = true,
      get = function(c) return c.autoQuery end, set = function(c, v) c.autoQuery = v end },
    { label = "自动查询每次最多几件（其余下次再查）", get = function(c) return c.maxAuto end,
      set = function(c, v) c.maxAuto = v end, step = 50, min = 50, max = 1000, fmt = function(v) return v .. " 件" end },
    { label = "读取 Auctionator 已有的价格", toggle = true,
      get = function(c) return c.useAuctionator end, set = function(c, v) c.useAuctionator = v end },
    { label = "自己的历史不足 3 天时，用图鉴的起步价", toggle = true,
      get = function(c) return c.useSeed end, set = function(c, v) c.useSeed = v end },
    { label = "有新结果时自动打开本窗口", toggle = true,
      get = function(c) return c.autoOpen end, set = function(c, v) c.autoOpen = v end },
    { label = "有新结果时播放提示音", toggle = true,
      get = function(c) return c.sound end, set = function(c, v) c.sound = v end },
    { label = "包里把不值得挂拍卖行的物品标绿（直接卖店）", toggle = true,
      get = function(c) return c.bags.enabled end, set = function(c, v) c.bags.enabled = v end },
    { label = "包里标绿的比例（拍卖价 ÷ 卖店价）", get = function(c) return c.bags.ratio end,
      set = function(c, v) c.bags.ratio = v end, step = 0.05, min = 1.0, max = 2.0,
      fmt = function(v) return string.format("≤ %d%%", v * 100 + 0.5) end },
}

local function buildSettings()
    local y = -72
    for i, s in ipairs(SETTINGS) do
        local r = CreateFrame("Frame", nil, frame)
        r:SetSize(WIDTH - 40, 26)
        r:SetPoint("TOPLEFT", 20, y)
        local label = Text(r, "normal")
        label:SetPoint("LEFT", 0, 0)
        label:SetText(s.label)
        local value = Text(r, "normal", 1, 1, 1)
        value:SetPoint("LEFT", 400, 0)
        value:SetWidth(110)
        value:SetJustifyH("CENTER")
        r.value = value
        local function apply(v)
            s.set(ns.cfg, v)
            if ns.cfg.useAuctionator then ns.Sources.PullAuctionator() end
            ns.Deals.Recalc()
        end
        if s.toggle then
            local b = Button(r, "切换", 60)
            b:SetPoint("LEFT", 520, 0)
            b:SetScript("OnClick", function() apply(not s.get(ns.cfg)) end)
        else
            local minus, plus = Button(r, "-", 30), Button(r, "+", 30)
            minus:SetPoint("LEFT", 370, 0)
            plus:SetPoint("LEFT", 515, 0)
            local function step(dir)
                local v = s.get(ns.cfg) + dir * s.step * (IsShiftKeyDown() and 10 or 1)
                v = math.max(s.min, math.min(s.max, math.floor(v / s.step + 0.5) * s.step))
                apply(v)
            end
            minus:SetScript("OnClick", function() step(-1) end)
            plus:SetScript("OnClick", function() step(1) end)
        end
        r.setting = s
        settingRows[i] = r
        y = y - 26
    end
    local ignoreRow = CreateFrame("Frame", nil, frame)
    ignoreRow:SetSize(WIDTH - 40, 26)
    ignoreRow:SetPoint("TOPLEFT", 20, y - 8)
    frame.ignoreText = Text(ignoreRow, "normal")
    frame.ignoreText:SetPoint("LEFT", 0, 0)
    local clear = Button(ignoreRow, "清空", 60)
    clear:SetPoint("LEFT", 520, 0)
    clear:SetScript("OnClick", function()
        wipe(ns.cfg.ignore)
        ns.Deals.Recalc()
    end)
    local check = Button(ignoreRow, "检查数据来源", 110)
    check:SetPoint("LEFT", 380, 0)
    check:SetScript("OnClick", function() ns.Sources.Check() end)
    settingRows[#settingRows + 1] = ignoreRow
    local tip = Text(frame, nil, 0.7, 0.7, 0.7)
    tip:SetPoint("TOPLEFT", 20, y - 44)
    tip:SetText("按住 Shift 点 [-] [+] 一次调 10 格。改完立即用已有价格重算，不用重新查询。")
    settingRows[#settingRows + 1] = tip
end

local function refreshSettings()
    for _, r in ipairs(settingRows) do
        local s = r.setting
        if s then
            local v = s.get(ns.cfg)
            if s.toggle then
                r.value:SetText(v and "|cff40ff40开|r" or "|cff999999关|r")
            else
                r.value:SetText(s.fmt(v))
            end
        end
    end
    local n = 0
    for _ in pairs(ns.cfg.ignore) do n = n + 1 end
    frame.ignoreText:SetText("已忽略的物品：" .. n .. " 件")
end

---------------------------------------------------------------------------
-- 主窗口
---------------------------------------------------------------------------
function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    local isList = current ~= "settings"
    for _, h in ipairs(frame.headers) do h:SetShown(isList) end
    for _, r in ipairs(rows) do if not isList then r:Hide() end end
    for _, r in ipairs(settingRows) do r:SetShown(not isList) end
    frame.empty:SetShown(isList)
    frame.pageText:SetShown(isList)
    if isList then refreshList() else refreshSettings() end
    for _, tab in ipairs(frame.tabs) do
        local n = ns.Deals.results[tab.key]
        tab:SetText(n and (tab.label .. " (" .. #n .. ")") or tab.label)
        if tab.key == current then tab:LockHighlight() else tab:UnlockHighlight() end
    end
    local days = ns.DataDays()
    dataText:SetText(string.format("已有 %d 天价格数据", days))
end

function UI.SetStatus(text)
    if statusText then statusText:SetText(text or "") end
end

local function savePosition()
    local point, _, relPoint, x, y = frame:GetPoint()
    ns.cfg.framePos = { point, relPoint, x, y }
end

local function build()
    local ok
    ok, frame = pcall(CreateFrame, "Frame", "AHScoutFrame", UIParent, "BasicFrameTemplateWithInset")
    if not ok or not frame then
        frame = CreateFrame("Frame", "AHScoutFrame", UIParent)
        local bg = frame:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.05, 0.08, 0.95)
        local close = Button(frame, "X", 24)
        close:SetPoint("TOPRIGHT", -4, -4)
        close:SetScript("OnClick", function() frame:Hide() end)
    end
    frame:SetSize(WIDTH, HEIGHT)
    local pos = ns.cfg.framePos
    if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("CENTER") end
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function() frame:StopMovingOrSizing(); savePosition() end)
    frame:SetFrameStrata("HIGH")

    local title = Text(frame, "normal")
    title:SetPoint("TOP", 0, -5)
    title:SetText("AHScout 拍卖行侦察")
    if frame.TitleText then frame.TitleText:SetText(""); end

    frame.tabs = {}
    for i, t in ipairs(TABS) do
        local b = Button(frame, t.label, 150, 24)
        b:SetPoint("TOPLEFT", 14 + (i - 1) * 156, -30)
        b.key, b.label = t.key, t.label
        b:SetScript("OnClick", function() current = t.key; offset = 0; UI.Refresh() end)
        frame.tabs[i] = b
    end

    buildList()
    buildSettings()

    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        if current == "settings" then return end
        offset = math.max(0, offset - delta * 5)
        UI.Refresh()
    end)

    local scan = Button(frame, "立即查询", 100, 24)
    scan:SetPoint("BOTTOMLEFT", 14, 12)
    scan:SetScript("OnClick", function() ns.Query.Start() end)

    statusText = Text(frame)
    statusText:SetPoint("LEFT", scan, "RIGHT", 10, 0)
    statusText:SetWidth(300)
    statusText:SetJustifyH("LEFT")

    dataText = Text(frame, nil, 0.7, 0.7, 0.7)
    dataText:SetPoint("BOTTOMRIGHT", -18, 18)

    frame.pageText = Text(frame, nil, 0.7, 0.7, 0.7)
    frame.pageText:SetPoint("BOTTOM", 0, 40)

    frame:SetScript("OnShow", UI.Refresh)
end

function UI.Show()
    if not frame then build() end
    frame:Show()
    UI.Refresh()
end

function UI.Toggle()
    if frame and frame:IsShown() then frame:Hide() else UI.Show() end
end
