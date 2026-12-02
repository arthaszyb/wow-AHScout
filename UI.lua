-- BagWorth: window
--   tabs: Sell to vendor / List on AH / No price yet / Settings
--   left-click a row prints the item link; right-click: on "Sell to vendor" marks "vendor won't buy",
--   elsewhere hides the item from BagWorth
-- Basic frame APIs only; Blizzard templates are wrapped in pcall with a plain fallback.
local ADDON, ns = ...
local L = ns.L
local UI = {}
ns.UI = UI

local ROWS, ROW_H, WIDTH, HEIGHT = 15, 20, 640, 470
local TABS = {
    { key = "vendor",   label = L["Sell to vendor"] },
    { key = "auction",  label = L["List on AH"] },
    { key = "unknown",  label = L["No price yet"] },
    { key = "settings", label = L["Settings"] },
}
local COLS = { { L["Item"], 200 }, { L["Count"], 50 }, { L["Vendor each"], 90 }, { L["AH rate"], 90 }, { L["Worth"], 90 }, { L["Price from"], 90 } }
local frame, rows, statusText, current, offset = nil, {}, nil, "vendor", 0
local settingRows = {}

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
-- Lists
---------------------------------------------------------------------------
local function showTooltip(row)
    local x = row.data
    if not x then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. x.itemID) -- BagWorth's own lines are added by the tooltip hook
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(current == "vendor" and L["Left-click: link    Right-click: vendor won't buy it"]
        or L["Left-click: link    Right-click: hide from BagWorth"], 0.5, 0.8, 1)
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
            local x = self.data
            if not x then return end
            if button == "RightButton" then
                GameTooltip:Hide()
                if current == "vendor" then
                    ns.Vendor.Mark(x.itemID, "refuses")
                else
                    ns.cfg.ignore[x.itemID] = true
                    ns.Print(string.format(L["Hidden from BagWorth: %s (Settings can bring it back)."], ns.ItemLink(x.itemID)))
                    ns.Refresh()
                end
            else
                ns.Print(ns.ItemLink(x.itemID))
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

local EMPTY = {
    vendor = L["Nothing in your bags is better sold to a vendor right now."],
    auction = L["Nothing in your bags is worth listing on the auction house right now."],
    unknown = L["Every sellable item in your bags has an auction price."],
}

local function refreshList()
    local list = ns.Advice.lists[current] or {}
    offset = math.min(offset, math.max(0, #list - ROWS))
    for i = 1, ROWS do
        local row, x = rows[i], list[offset + i]
        row.data = x
        if x then
            local c = row.cells
            c[1]:SetText(ns.ItemName(x.itemID))
            c[2]:SetText(x.count)
            c[3]:SetText(x.status == "refuses" and ("|cffff8040" .. L["won't buy"] .. "|r") or ns.Money(x.vendorEach))
            local ah = x.ahEach and x.ahEach > 0 and ns.Money(x.ahEach) or (x.ahEach == 0 and L["none listed"] or "?")
            if x.ahEach and x.ahEach > 0 and not x.isRate then ah = ah .. "*" end -- lowest price only
            c[4]:SetText(ah)
            c[5]:SetText("|cff40ff40" .. ns.Money(x.total) .. "|r")
            c[6]:SetText(x.age and ns.Age(x.age) or "")
            row:Show()
        else
            row:Hide()
        end
    end
    frame.empty:SetText(#list == 0 and EMPTY[current] or "")
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
local function pct(v) return string.format("%d%%", v * 100 + 0.5) end
local SETTINGS = {
    { label = L["Mark bag slots"], toggle = true, get = function(c) return c.tint end, set = function(c, v) c.tint = v end },
    { label = L["Colored border around marked slots"], toggle = true, get = function(c) return c.border end, set = function(c, v) c.border = v end },
    { label = L["Add BagWorth lines to item tooltips"], toggle = true, get = function(c) return c.tooltip end, set = function(c, v) c.tooltip = v end },
    { label = L["AH is worth it when its net beats vendor by"], get = function(c) return c.ratio end,
      set = function(c, v) c.ratio = v end, step = 0.05, min = 1.0, max = 2.0, fmt = function(v) return "+" .. pct(v - 1) end },
    { label = L["Check prices when the auction house opens"], toggle = true, get = function(c) return c.autoQuery end, set = function(c, v) c.autoQuery = v end },
    { label = L["Read Auctionator prices"], toggle = true, get = function(c) return c.useAuctionator end, set = function(c, v) c.useAuctionator = v end },
    { label = L["Forget auction prices older than"], get = function(c) return c.maxAgeDays end,
      set = function(c, v) c.maxAgeDays = v end, step = 1, min = 1, max = 14, fmt = function(v) return string.format(L["%d days"], v) end },
    { label = L["Learn what vendors buy from my sales"], toggle = true, get = function(c) return c.learnVendor end, set = function(c, v) c.learnVendor = v end },
    { label = L["Summary in chat when a merchant opens"], toggle = true, get = function(c) return c.merchantReport end, set = function(c, v) c.merchantReport = v end },
}

local function buildSettings()
    local y = -72
    for i, s in ipairs(SETTINGS) do
        local r = CreateFrame("Frame", nil, frame)
        r:SetSize(WIDTH - 40, 26)
        r:SetPoint("TOPLEFT", 20, y)
        local label = Text(r, "normal")
        label:SetPoint("LEFT", 0, 0)
        label:SetWidth(330)
        label:SetJustifyH("LEFT")
        label:SetWordWrap(false)
        label:SetText(s.label)
        local value = Text(r, "normal", 1, 1, 1)
        value:SetPoint("LEFT", 370, 0)
        value:SetWidth(100)
        value:SetJustifyH("CENTER")
        r.value = value
        local function apply(v) s.set(ns.cfg, v); ns.Refresh() end
        if s.toggle then
            local b = Button(r, L["Toggle"], 60)
            b:SetPoint("LEFT", 490, 0)
            b:SetScript("OnClick", function() apply(not s.get(ns.cfg)) end)
        else
            local minus, plus = Button(r, "-", 30), Button(r, "+", 30)
            minus:SetPoint("LEFT", 340, 0)
            plus:SetPoint("LEFT", 475, 0)
            local function step(dir)
                local v = s.get(ns.cfg) + dir * s.step
                v = math.max(s.min, math.min(s.max, math.floor(v / s.step + 0.5) * s.step))
                apply(v)
            end
            minus:SetScript("OnClick", function() step(-1) end)
            plus:SetScript("OnClick", function() step(1) end)
        end
        r.setting = s
        settingRows[i] = r
        y = y - 28
    end
    local function actionRow(yy, textFn, label, fn)
        local r = CreateFrame("Frame", nil, frame)
        r:SetSize(WIDTH - 40, 26)
        r:SetPoint("TOPLEFT", 20, yy)
        r.text = Text(r, "normal")
        r.text:SetPoint("LEFT", 0, 0)
        r.textFn = textFn
        local b = Button(r, label, 90)
        b:SetPoint("LEFT", 460, 0)
        b:SetScript("OnClick", function() fn(); ns.Refresh() end)
        settingRows[#settingRows + 1] = r
    end
    local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
    actionRow(y - 8, function() return string.format(L["Hidden items: %d"], count(ns.cfg.ignore)) end,
        L["Clear"], function() wipe(ns.cfg.ignore) end)
    actionRow(y - 36, function() return string.format(L["Learned vendor answers: %d"], count(BagWorthDB.vendor)) end,
        L["Forget"], function() wipe(BagWorthDB.vendor) end)
    actionRow(y - 64, function() return L["Price sources"] end, L["Check"], function() ns.Prices.Check() end)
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
        elseif r.textFn then
            r.text:SetText(r.textFn())
        end
    end
end

---------------------------------------------------------------------------
function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    local isList = current ~= "settings"
    for _, h in ipairs(frame.headers) do h:SetShown(isList) end
    for _, r in ipairs(rows) do if not isList then r:Hide() end end
    for _, r in ipairs(settingRows) do r:SetShown(not isList) end
    frame.empty:SetShown(isList)
    if isList then refreshList() else refreshSettings() end
    for _, tab in ipairs(frame.tabs) do
        local l = ns.Advice.lists[tab.key]
        tab:SetText(l and (tab.label .. " (" .. #l .. ")") or tab.label)
        if tab.key == current then tab:LockHighlight() else tab:UnlockHighlight() end
    end
    local vSum = ns.Advice.Total("vendor")
    local aSum = ns.Advice.Total("auction")
    frame.totals:SetText(string.format(L["Vendor %s  |  AH %s"], ns.Money(vSum), ns.Money(aSum)))
    frame.scan:SetEnabled(ns.ahOpen and true or false)
end

function UI.SetStatus(text)
    if statusText then statusText:SetText(text or "") end
end

local function build()
    local ok
    ok, frame = pcall(CreateFrame, "Frame", "BagWorthFrame", UIParent, "BasicFrameTemplateWithInset")
    if not ok or not frame then
        frame = CreateFrame("Frame", "BagWorthFrame", UIParent)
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
    frame:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local point, _, relPoint, x, y = frame:GetPoint()
        ns.cfg.framePos = { point, relPoint, x, y }
    end)
    frame:SetFrameStrata("HIGH")
    local title = Text(frame, "normal")
    title:SetPoint("TOP", 0, -5)
    title:SetText(L["BagWorth"])
    if frame.TitleText then frame.TitleText:SetText("") end

    frame.tabs = {}
    for i, t in ipairs(TABS) do
        local b = Button(frame, t.label, 148, 24)
        b:SetPoint("TOPLEFT", 14 + (i - 1) * 152, -30)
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
    frame.scan = Button(frame, L["Check prices"], 110, 24)
    frame.scan:SetPoint("BOTTOMLEFT", 14, 12)
    frame.scan:SetScript("OnClick", function() ns.Query.Start() end)
    statusText = Text(frame)
    statusText:SetPoint("LEFT", frame.scan, "RIGHT", 10, 0)
    statusText:SetWidth(300)
    statusText:SetJustifyH("LEFT")
    statusText:SetWordWrap(false)
    frame.totals = Text(frame, nil, 0.85, 0.85, 0.85)
    frame.totals:SetPoint("BOTTOMRIGHT", -18, 18)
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
