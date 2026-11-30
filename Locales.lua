-- AHScout: localization
-- Keys are the English text. A missing key falls back to the key itself, so English needs no table.
-- Simplified Chinese is used when the game client language is zhCN (also zhTW, which has no table of its own).
local ADDON, ns = ...
local L = setmetatable({}, { __index = function(_, key) return key end })
ns.L = L

local locale = GetLocale()
if locale ~= "zhCN" and locale ~= "zhTW" then return end

L["%dg %ds"] = "%d金%d银"
L["%ds %dc"] = "%d银%d铜"
L["%dc"] = "%d铜"

-- Core
L["Cleared price history for %s."] = "已清空 %s 的价格历史。"
L["/ahs - open or close the results window (there is also a button above the auction house)"] = "/ahs —— 打开或关闭结果窗口（拍卖行上方也有按钮）"
L["/ahs scan - query prices now (auction house must be open)"] = "/ahs scan —— 立即查询价格（需打开拍卖行）"
L["/ahs check - check which price sources work (Auctionator, auction house queries)"] = "/ahs check —— 检查数据来源是否可用（Auctionator、拍卖行查询）"
L["/ahs reset - clear price history for this realm and faction"] = "/ahs reset —— 清空当前服务器阵营的价格历史"
L["|cffff4040The game blocked an action: %s.|r Please send this line to the addon author."] = "|cffff4040游戏拦下了一次操作：%s。|r请把这行发给插件作者。"
L["|cffff4040Saved data is too large and the game could not save the price history.|r Lower \"days of history\" or run /ahs reset."] = "|cffff4040存档太大，游戏没能保存价格历史。|r请把「保留天数」调小，或用 /ahs reset 清空。"

-- Stats
L["own data, %d days"] = "自己 %d 天"
L["wuxianwow.com %s"] = "图鉴 %s"

-- Sources
L["Just queried"] = "刚查询"
L["History"] = "记录"
L["wuxianwow.com (PvP Alliance, 2026-11-26)"] = "无限图鉴（PvP·联盟，2026-11-26）"
L["Auctionator: available. Of %d candidate items it has prices for %d, %d of them from today."] = "Auctionator：可用。候选 %d 件里，它有价格的 %d 件，其中今天的 %d 件。"
L["(\"Read Auctionator prices\" is turned off in settings)"] = "（设置里关掉了「读取 Auctionator 价格」）"
L["Auctionator: not detected (not installed, or its version has no Auctionator.API.v1). Using own queries only."] = "Auctionator：没检测到（没装，或它的版本没有 Auctionator.API.v1 接口）。只用自己的查询。"
L["Auction house queries: "] = "拍卖行查询接口："
L["available"] = "可用"
L["unavailable"] = "不可用"
L["Query speed: "] = "查询速度："
L["Fastest: run one full scan in Auctionator; AHScout reads its prices and barely needs its own queries."] = "最快的办法：在 Auctionator 里点一次全量扫描，本插件直接读它的价格，基本不用自己逐批查。"
L["Price history: %d days. Fair prices need %d days; until then the starter prices from %s are used."] = "价格历史：%d 天。合理价要 %d 天，不够时用%s的起步价。"

-- Query
L["Auction house closed; query stopped (prices found so far are kept)."] = "拍卖行已关闭，查询停止（已查到的价格都保留了）"
L["Querying... %d / %d"] = "查询中… %d / %d"
L[", about %d s left"] = "，约还要 %d 秒"
L["Query done: %d items, %d on sale, %.0f s."] = "查询完成：%d 件，%d 件在售，用时 %.0f 秒。"
L["%d more next time the auction house opens."] = "还有 %d 件下次打开拍卖行再查。"
L["Waiting for the server to allow the next query..."] = "等待服务器允许下一次查询…"
L["A query is already running."] = "正在查询，请稍候。"
L["Open the auction house first."] = "请先打开拍卖行。"
L["All items were queried moments ago; prices are fresh."] = "这些物品刚查过，价格都是新的，不用再查。"
L["Querying %d items..."] = "查询 %d 件物品…"
L["no queries yet this session."] = "本次登录还没查询过。"
L["%d batches, %d items this session; %.1f s per batch on average, %d batches unanswered, %.0f s waiting for the server."] = "本次登录查询了 %d 批 %d 件；每批平均 %.1f 秒，没回应 %d 批，等服务器允许共 %.0f 秒。"

-- Deals
L["Below vendor price: %d. Below fair price: %d."] = "低于商店价 %d 件，低于合理价 %d 件。"

-- Bags
L["%d bag slots have an auction price within %d%% of the vendor price (tinted green); a vendor pays about %s for all of them."] = "包里有 %d 格物品拍卖价不高于卖店价的 %d%%（已标绿），全部卖店约得 %s。"
L["%d more bag slots have no auction price yet; AHScout queries them when the auction house opens."] = "另有 %d 格物品还不知道拍卖价，打开拍卖行后插件会查。"

-- UI
L["Below vendor"] = "低于商店价"
L["Below fair price"] = "低于合理价"
L["Settings"] = "设置"
L["Item"] = "物品"
L["Lowest"] = "最低价"
L["Reference"] = "参考价"
L["Profit each"] = "每个赚"
L["On sale"] = "在售"
L["Source"] = "价格来源"
L["Search the auction house (Shift-click the link into the search box):"] = "在拍卖行搜索（Shift+点链接放进搜索框）："
L["Lowest buyout: %s (from %s)"] = "最低一口价：%s（来自 %s）"
L["Vendor price: %s; buy and sell to a vendor for %s each"] = "商店收购价：%s，买下卖店每个赚 %s"
L["Buy one and sell it to a vendor first; buy more only once the vendor takes it."] = "先买 1 个卖给商人试一下，确认收了再多买"
L["Fair price: %s (%s)"] = "合理价：%s（%s）"
L["Relisted at fair price, after the 5%% cut: about %s each"] = "按合理价挂回去、扣 5%% 手续费后每个约赚 %s"
L["You have to wait for a buyer; not instant money."] = "要等有人买，不是马上到手"
L["How many sit at the lowest price: check in the auction house."] = "最低价那一档有几个，点进拍卖行看"
L["Left-click: search link    Right-click: mark \"vendor won't buy\""] = "左键：在拍卖行搜索    右键：标记「商人不收」"
L["Left-click: search link    Right-click: hide this item"] = "左键：在拍卖行搜索    右键：以后不再显示"
L["Noted: vendors won't buy %s. It won't be listed under \"Below vendor\" again."] = "已记下：商人不收 %s，以后不再列进「低于商店价」。"
L["Hidden: %s (clear the hidden list in Settings)."] = "以后不再显示 %s（设置页可以清空忽略列表）。"
L["No prices yet. Opening the auction house queries %d candidate items automatically,\nor click \"Query now\" below."] = "还没有价格。打开拍卖行会自动查询图鉴挑出的 %d 件物品，\n或点下面的「立即查询」。"
L["Nothing matches right now."] = "现在没有符合条件的物品。"
L["Own price history: %d days. Until it reaches %d days, fair prices come from the bundled starter prices (some items only)."] = "自己的价格历史 %d 天，满 %d 天前合理价用图鉴的起步价（只有部分物品有）。"
L["%d-%d of %d (scroll for more)"] = "%d–%d / %d（滚轮翻页）"
L["Below vendor: minimum profit each"] = "低于商店价：每个至少赚"
L["Below fair price: lowest price at most this share of fair price"] = "低于合理价：单价不高于合理价的"
L["Below fair price: minimum profit each"] = "低于合理价：每个至少赚"
L["Below fair price: include gear (random suffixes get mixed)"] = "低于合理价：也判断装备（随机属性会混在一起）"
L["Query prices when the auction house opens"] = "打开拍卖行时自动查询价格"
L["Max items per automatic query (the rest next time)"] = "自动查询每次最多几件（其余下次再查）"
L["Read Auctionator prices"] = "读取 Auctionator 已有的价格"
L["Use starter prices until own history has 3 days"] = "自己的历史不足 3 天时，用图鉴的起步价"
L["Open this window when something new is found"] = "有新结果时自动打开本窗口"
L["Play a sound when something new is found"] = "有新结果时播放提示音"
L["Tint bag items better sold to a vendor"] = "包里把不值得挂拍卖行的物品标绿（直接卖店）"
L["Tint when auction price / vendor price is at most"] = "包里标绿的比例（拍卖价 ÷ 卖店价）不高于"
L["Toggle"] = "切换"
L["Clear"] = "清空"
L["Check sources"] = "检查数据来源"
L["Shift-click [-] [+] for steps of 10. Changes apply at once to known prices; no new query needed."] = "按住 Shift 点 [-] [+] 一次调 10 格。改完立即用已有价格重算，不用重新查询。"
L["On"] = "开"
L["Off"] = "关"
L["Hidden items: %d"] = "已忽略的物品：%d 件"
L["%d days of price data"] = "已有 %d 天价格数据"
L["AHScout Auction Scout"] = "AHScout 拍卖行侦察"
L["Query now"] = "立即查询"
