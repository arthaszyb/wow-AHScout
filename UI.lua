-- AHScout: window
--   result tabs: left-click prints the item link (Shift-click it into the search box), right-click hides
--   the item; hover for details
--   settings tab: every threshold has [-] [+] buttons, no commands to remember
-- Uses basic frame APIs only. Blizzard templates are wrapped in pcall with a plain fallback.
local ADDON, ns = ...
local L = ns.L
local UI = {}
ns.UI = UI

local ROWS, ROW_H, WIDTH, HEIGHT = 15, 20, 700, 500
local TABS = {
    { key = "vendor",   label = L["Below vendor"] },
    { key = "dip",      label = L["Below fair price"] },
    { key = "settings", label = L["Settings"] },
}
local COLS = {
    { L["Item"], 200 }, { L["Lowest"], 90 }, { L["Reference"], 90 }, { L["Profit each"], 90 },
    { L["On sale"], 60 }, { L["Source"], 120 },
}
local frame, rows, statusText, dataText, current, offset = nil, {}, nil, nil, "vendor", 0
local settingRows = {}

---------------------------------------------------------------------------
-- Widgets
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
-- Auction house
---------------------------------------------------------------------------
local function itemLink(itemID)
    return select(2, C_Item.GetItemInfo(itemID)) or ns.ItemName(itemID)
end

-- Never touch Blizzard's auction house search box: changing Blizzard UI from addon code taints it, and
-- later purchases or vendor sales get blocked with this addon blamed. Print the link instead;
-- Shift-click it to put it in the search box.
local function searchInAH(itemID)
    ns.Print(L["Search the auction house (Shift-click the link into the search box):"], itemLink(itemID))
end

-- A button above the auction house. It belongs to this addon (parent UIParent) and is only positioned there.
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
-- Result tabs
---------------------------------------------------------------------------
local function showTooltip(row)
    local x = row.data
    if not x then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. x.itemID)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format(L["Lowest buyout: %s (from %s)"], ns.Money(x.unit), ns.Sources.Label(x.src)), 1, 1, 1)
    if current == "vendor" then
        GameTooltip:AddLine(string.format(L["Vendor price: %s; buy and sell to a vendor for %s each"], ns.Money(x.ref), ns.Money(x.profit)), 1, 1, 1)
        GameTooltip:AddLine(L["Buy one and sell it to a vendor first; buy more only once the vendor takes it."], 1, 0.5, 0, true)
    else
        GameTooltip:AddLine(string.format(L["Fair price: %s (%s)"], ns.Money(x.ref), x.refNote), 1, 1, 1)
        GameTooltip:AddLine(string.format(L["Relisted at fair price, after the 5%% cut: about %s each"], ns.Money(x.profit)), 1, 1, 1)
        GameTooltip:AddLine(L["You have to wait for a buyer; not instant money."], 0.8, 0.8, 0.8)
    end
    GameTooltip:AddLine(L["How many sit at the lowest price: check in the auction house."], 0.8, 0.8, 0.8)
    GameTooltip:AddLine(current == "vendor" and L["Left-click: search link    Right-click: mark \"vendor won't buy\""]
        or L["Left-click: search link    Right-click: hide this item"], 0.5, 0.8, 1)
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
                ns.Print(string.format(L["Noted: vendors won't buy %s. It won't be listed under \"Below vendor\" again."], itemLink(self.data.itemID)))
                GameTooltip:Hide()
                ns.Deals.Recalc()
            elseif button == "RightButton" then
                ns.cfg.ignore[self.data.itemID] = true
                ns.Print(string.format(L["Hidden: %s (clear the hidden list in Settings)."], itemLink(self.data.itemID)))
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
            c[6]:SetText(ns.Sources.Label(x.src))
            row:Show()
        else
            row:Hide()
        end
    end
    local emptyText = ""
    if #list == 0 then
        if not next(ns.current) then
            emptyText = string.format(L["No prices yet. Opening the auction house queries %d candidate items automatically,\nor click \"Query now\" below."], #ns.Candidates())
        else
            emptyText = L["Nothing matches right now."]
            if current == "dip" and ns.DataDays() < ns.cfg.dip.minDays then
                emptyText = emptyText .. "\n" .. string.format(L["Own price history: %d days. Until it reaches %d days, fair prices come from the bundled starter prices (some items only)."],
                    ns.DataDays(), ns.cfg.dip.minDays)
            end
        end
    end
    frame.empty:SetText(emptyText)
    frame.pageText:SetText(#list > ROWS and string.format(L["%d-%d of %d (scroll for more)"], offset + 1,
        math.min(offset + ROWS, #list), #list) or "")
end

---------------------------------------------------------------------------
-- Settings tab
---------------------------------------------------------------------------
local function pct(v) return string.format("%d%%", v * 100 + 0.5) end

local SETTINGS = {
    { label = L["Below vendor: minimum profit each"], get = function(c) return c.vendor.minProfit end,
      set = function(c, v) c.vendor.minProfit = v end, step = 10, min = 0, max = 1000000, fmt = ns.Money },
    { label = L["Below fair price: lowest price at most this share of fair price"], get = function(c) return c.dip.maxRatio end,
      set = function(c, v) c.dip.maxRatio = v end, step = 0.05, min = 0.3, max = 0.9, fmt = pct },
    { label = L["Below fair price: minimum profit each"], get = function(c) return c.dip.minProfit end,
      set = function(c, v) c.dip.minProfit = v end, step = 100, min = 0, max = 10000000, fmt = ns.Money },
    { label = L["Below fair price: include gear (random suffixes get mixed)"], toggle = true,
      get = function(c) return c.dip.includeGear end, set = function(c, v) c.dip.includeGear = v end },
    { label = L["Query prices when the auction house opens"], toggle = true,
      get = function(c) return c.autoQuery end, set = function(c, v) c.autoQuery = v end },
    { label = L["Max items per automatic query (the rest next time)"], get = function(c) return c.maxAuto end,
      set = function(c, v) c.maxAuto = v end, step = 50, min = 50, max = 1000, fmt = function(v) return tostring(v) end },
    { label = L["Read Auctionator prices"], toggle = true,
      get = function(c) return c.useAuctionator end, set = function(c, v) c.useAuctionator = v end },
    { label = L["Use starter prices until own history has 3 days"], toggle = true,
      get = function(c) return c.useSeed end, set = function(c, v) c.useSeed = v end },
    { label = L["Open this window when something new is found"], toggle = true,
      get = function(c) return c.autoOpen end, set = function(c, v) c.autoOpen = v end },
    { label = L["Play a sound when something new is found"], toggle = true,
      get = function(c) return c.sound end, set = function(c, v) c.sound = v end },
    { label = L["Tint bag items better sold to a vendor"], toggle = true,
      get = function(c) return c.bags.enabled end, set = function(c, v) c.bags.enabled = v end },
    { label = L["Tint when auction price / vendor price is at most"], get = function(c) return c.bags.ratio end,
      set = function(c, v) c.bags.ratio = v end, step = 0.05, min = 1.0, max = 2.0, fmt = pct },
}

local function buildSettings()
    local y = -72
    for i, s in ipairs(SETTINGS) do
        local r = CreateFrame("Frame", nil, frame)
        r:SetSize(WIDTH - 40, 26)
        r:SetPoint("TOPLEFT", 20, y)
        local label = Text(r, "normal")
        label:SetPoint("LEFT", 0, 0)
        label:SetWidth(360)
        label:SetJustifyH("LEFT")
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
            local b = Button(r, L["Toggle"], 60)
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
    local clear = Button(ignoreRow, L["Clear"], 60)
    clear:SetPoint("LEFT", 520, 0)
    clear:SetScript("OnClick", function()
        wipe(ns.cfg.ignore)
        ns.Deals.Recalc()
    end)
    local check = Button(ignoreRow, L["Check sources"], 110)
    check:SetPoint("LEFT", 380, 0)
    check:SetScript("OnClick", function() ns.Sources.Check() end)
    settingRows[#settingRows + 1] = ignoreRow
    local tip = Text(frame, nil, 0.7, 0.7, 0.7)
    tip:SetPoint("TOPLEFT", 20, y - 44)
    tip:SetText(L["Shift-click [-] [+] for steps of 10. Changes apply at once to known prices; no new query needed."])
    settingRows[#settingRows + 1] = tip
end

local function refreshSettings()
    for _, r in ipairs(settingRows) do
        local s = r.setting
        if s then
            local v = s.get(ns.cfg)
            if s.toggle then
                r.value:SetText(v and ("|cff40ff40" .. L["On"] .. "|r") or ("|cff999999" .. L["Off"] .. "|r"))
            else
                r.value:SetText(s.fmt(v))
            end
        end
    end
    local n = 0
    for _ in pairs(ns.cfg.ignore) do n = n + 1 end
    frame.ignoreText:SetText(string.format(L["Hidden items: %d"], n))
end

---------------------------------------------------------------------------
-- Main window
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
    dataText:SetText(string.format(L["%d days of price data"], ns.DataDays()))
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
    title:SetText(L["AHScout Auction Scout"])
    if frame.TitleText then frame.TitleText:SetText("") end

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

    local scan = Button(frame, L["Query now"], 100, 24)
    scan:SetPoint("BOTTOMLEFT", 14, 12)
    scan:SetScript("OnClick", function() ns.Query.Start() end)

    statusText = Text(frame)
    statusText:SetPoint("LEFT", scan, "RIGHT", 10, 0)
    statusText:SetWidth(380)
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
