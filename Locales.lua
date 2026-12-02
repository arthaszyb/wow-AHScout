-- BagWorth: localization
-- Keys are the English text; a missing key falls back to the key itself, so English needs no table.
-- Simplified Chinese is used when the game client language is zhCN or zhTW.
local ADDON, ns = ...
local L = setmetatable({}, { __index = function(_, key) return key end })
ns.L = L

local locale = GetLocale()
if locale ~= "zhCN" and locale ~= "zhTW" then return end

L["BagWorth"] = "包里值多少"
L["%dg %ds"] = "%d金%d银"
L["%ds %dc"] = "%d银%d铜"
L["%dc"] = "%d铜"
L["%d min ago"] = "%d 分钟前"
L["%d h ago"] = "%d 小时前"
L["%d d ago"] = "%d 天前"
L["%d days"] = "%d 天"

-- Core
L["Cleared prices for %s."] = "已清空 %s 的拍卖价格。"
L["/bw - open or close the BagWorth window"] = "/bw —— 打开或关闭窗口"
L["/bw scan - price your bags now (auction house must be open)"] = "/bw scan —— 立即给包里的物品询价（需打开拍卖行）"
L["/bw check - show which price sources work"] = "/bw check —— 检查价格来源是否可用"
L["/bw reset - forget auction prices for this realm and faction"] = "/bw reset —— 清空当前服务器阵营的拍卖价格"
L["|cffff4040The game blocked an action: %s.|r Please report this line to the addon author."] = "|cffff4040游戏拦下了一次操作：%s。|r请把这行发给插件作者。"
L["|cffff4040Saved data is too large and could not be saved.|r Run /bw reset."] = "|cffff4040存档太大，没能保存。|r请用 /bw reset 清空。"

-- Prices
L["just checked"] = "刚询价"
L["saved"] = "记录"
L["Auctionator: available, has prices for %d of %d item types in your bags."] = "Auctionator：可用。它有包里 %d 种物品的价格（共 %d 种）。"
L["(reading Auctionator prices is turned off in settings)"] = "（设置里关掉了读取 Auctionator 价格）"
L["Auctionator: not detected. BagWorth uses its own auction house queries."] = "Auctionator：没检测到，只用自己的拍卖行询价。"
L["Auction house queries: "] = "拍卖行询价接口："
L["available"] = "可用"
L["unavailable"] = "不可用"
L["Query speed: "] = "询价速度："

-- Vendor
L["Noted: vendors don't buy %s."] = "已记下：商人不收 %s。"

-- Bags
L["V"] = "店"
L["AH"] = "拍"
L["BagWorth: sell to a vendor"] = "包里值多少：直接卖店"
L["BagWorth: list on the auction house"] = "包里值多少：值得上拍卖行"
L["BagWorth: no auction price yet"] = "包里值多少：还没有拍卖价"
L["Vendor: won't buy it"] = "商人：不收"
L["Vendor: %s each"] = "商人：每个 %s"
L[" (%d in bags: %s)"] = "（包里 %d 个：%s）"
L[", not confirmed yet"] = "，还没确认商人收"
L["Auction: bound, can't be listed"] = "拍卖行：已绑定，不能上架"
L["Auction: no price yet (checked when you open the auction house)"] = "拍卖行：还没有价格（打开拍卖行时会询价）"
L["Auction: nobody is selling it (%s)"] = "拍卖行：没人在卖（%s）"
L["Auction: lowest %s each, you'd get %s after the cut"] = "拍卖行：最低每个 %s，扣手续费到手 %s"
L["(%s, %s)"] = "（%s，%s）"
L["%d in bags: %s "] = "包里 %d 个：%s "
L["Sell to vendor: %d kinds, %s. Worth listing on the auction house: %d kinds, about %s."] = "直接卖店：%d 种，%s。值得上拍卖行：%d 种，约 %s。"
L["%d kinds have no auction price yet; open the auction house to check them."] = "还有 %d 种没有拍卖价，打开拍卖行就会询价。"

-- Query
L["Auction house closed; price check stopped."] = "拍卖行已关闭，询价停止。"
L["Prices checked: %d item types, %d on sale (%.0f s)."] = "询价完成：%d 种物品，%d 种有人在卖（%.0f 秒）。"
L["Checking prices... %d / %d"] = "询价中… %d / %d"
L["Waiting for the server..."] = "等待服务器…"
L["A price check is already running."] = "正在询价，请稍候。"
L["Open the auction house first."] = "请先打开拍卖行。"
L["Every item in your bags was checked a moment ago."] = "包里的物品刚询过价。"
L["Checking prices of %d item types..."] = "给 %d 种物品询价…"
L["no checks yet this session."] = "本次登录还没询过价。"
L["%d batches, %d items; %.1f s per batch, %d unanswered, %.0f s waiting for the server."] = "%d 批 %d 件；每批 %.1f 秒，没回应 %d 批，等服务器 %.0f 秒。"

-- UI
L["Sell to vendor"] = "直接卖店"
L["List on AH"] = "上拍卖行"
L["No price yet"] = "还没价格"
L["Settings"] = "设置"
L["Item"] = "物品"
L["Count"] = "数量"
L["Vendor each"] = "商店单价"
L["AH rate"] = "拍卖行情价"
L["Worth"] = "共值"
L["Price from"] = "价格时间"
L["Left-click: link    Right-click: vendor won't buy it"] = "左键：发链接    右键：标记商人不收"
L["Left-click: link    Right-click: hide from BagWorth"] = "左键：发链接    右键：不再显示"
L["Hidden from BagWorth: %s (Settings can bring it back)."] = "不再显示 %s（可在设置里恢复）。"
L["Nothing in your bags is better sold to a vendor right now."] = "包里现在没有该直接卖店的物品。"
L["Nothing in your bags is worth listing on the auction house right now."] = "包里现在没有值得上拍卖行的物品。"
L["Every sellable item in your bags has an auction price."] = "包里能卖的物品都有拍卖价了。"
L["won't buy"] = "不收"
L["none listed"] = "没人卖"
L["Mark bag slots"] = "在背包格子上标记"
L["Add BagWorth lines to item tooltips"] = "物品提示里显示价值"
L["AH is worth it when its net beats vendor by"] = "拍卖行到手比卖店多出这个比例才算值得"
L["Check prices when the auction house opens"] = "打开拍卖行时自动询价"
L["Read Auctionator prices"] = "读取 Auctionator 的价格"
L["Forget auction prices older than"] = "拍卖价格超过多久不用"
L["Learn what vendors buy from my sales"] = "从我的卖店记录学习商人收不收"
L["Summary in chat when a merchant opens"] = "打开商人时在聊天框汇总"
L["Toggle"] = "切换"
L["Hidden items: %d"] = "不再显示的物品：%d 种"
L["Clear"] = "清空"
L["Learned vendor answers: %d"] = "已学到的商人收购情况：%d 种"
L["Forget"] = "忘掉"
L["Price sources"] = "价格来源"
L["Check"] = "检查"
L["On"] = "开"
L["Off"] = "关"
L["Vendor %s  |  AH %s"] = "卖店 %s  |  拍卖 %s"
L["Check prices"] = "立即询价"

-- Going rate
L["Auction: going rate %s each, you'd get %s after the cut"] = "拍卖行：行情价每个 %s，扣手续费到手 %s"
L["(lowest %s, but only %d cheap units; ignored)"] = "（最低价 %s 只有 %d 个，已忽略）"
L["(lowest price only; listings are read at the auction house)"] = "（这只是最低价；在拍卖行会逐条看挂单算行情价）"
L["Listings read for %d items; prices use the going rate."] = "已看完 %d 种物品的挂单，价格改用行情价。"
L["Reading listings... %d / %d"] = "逐条看挂单… %d / %d"
L["Colored border around marked slots"] = "标记的格子加彩色边框"
