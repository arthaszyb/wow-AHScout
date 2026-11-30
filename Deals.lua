-- AHScout: 两类机会（只提示，不购买）
--   vendor 最低价低于商店收购价：买下直接卖店，无风险
--   dip    最低价明显低于合理价：买下按合理价挂回去（扣 5% 手续费）
-- 价格是每件物品「最低一口价那一档」，那一档有几个要点进拍卖行看。
local ADDON, ns = ...
local D = {}
ns.Deals = D
D.results = { vendor = {}, dip = {} }

local AH_CUT = 0.05
local function byProfit(a, b) return a.profit > b.profit end

-- 客户端写的商店收购价不一定作数：有的物品服务器的商人实际不收（例如致盲粉，客户端写 1银25铜）。
-- 只有两种情况才相信它：
--   1. 图鉴按游戏规则确认商人收购、并且有人挂得比收购价低的物品（Data.lua 的 vendorOK）；
--   2. 自己记录的常见价（合理价）不低于收购价——如果大家平时都挂得比收购价低，说明卖店卖不掉。
-- 玩家标记过「商人不收」的一律不信。
function D.VendorTrusted(id, sell, realm, today)
    if ns.cfg.noVendor[id] then return false end
    if ns.SEED.vendorOK and ns.SEED.vendorOK[id] then return true end
    local ref, note = ns.Stats.Reference(realm, id, today, ns.cfg)
    return ref ~= nil and note:find("^自己") ~= nil and ref >= sell
end

function D.Compute()
    local cfg, realm, today = ns.cfg, ns.Realm(), ns.Today()
    local vendor, dip = {}, {}
    for id, cur in pairs(ns.current) do
        if cur.min and not ns.IsIgnored(id) then
            local sell = ns.GetSellPrice(id)
            if sell and sell - cur.min >= cfg.vendor.minProfit and D.VendorTrusted(id, sell, realm, today) then
                vendor[#vendor + 1] = { itemID = id, unit = cur.min, ref = sell, profit = sell - cur.min,
                                        qty = cur.qty, src = cur.src, refNote = "商店收购价" }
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

-- quiet = true：只更新窗口，不弹窗不响（打开拍卖行时、Auctionator 更新时）
function D.Run(quiet)
    local before = #D.results.vendor + #D.results.dip
    D.Compute()
    local r = D.results
    local n = #r.vendor + #r.dip
    if not quiet then
        ns.Print(string.format("低于商店价 %d 件，低于合理价 %d 件。", #r.vendor, #r.dip))
    end
    if n > before then -- 有新结果才响、才弹窗（查询中途每批都会调用）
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
