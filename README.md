# AHScout 拍卖行侦察（《魔兽世界：无限》）0.4.1

找出两类挂单，只提示，不自动购买：

| 页签 | 规则 | 默认阈值 |
|---|---|---|
| 低于商店价 | 最低一口价 < 商店收购价，买下直接卖给商人 | 每个至少赚 50 铜 |
| 低于合理价 | 最低一口价 ≤ 合理价 × 65%，按合理价挂回去、扣 5% 手续费后每个至少赚 10 银 | 装备默认不判断 |

## 价格从哪来

不再扫描整个拍卖行。价格按下面的顺序取：

1. **Auctionator（装了的话）**：通过它公开给其他插件用的 `Auctionator.API.v1` 读它已有的价格。它今天扫到过的物品直接用；以前几天的价格补进历史。它每次更新价格，本插件自动重算。
2. **自己查询候选物品**：只查 `Data.lua` 里从无限图鉴挑出的 617 件物品——图鉴 PvP·联盟拍卖行 11-26 当天低于商店收购价的前 180 种、远低于市价的、指导价反常偏低的、挂单最多的商品与消耗品，再加制皮常用材料。每批 50 件，用 `C_AuctionHouse.SearchForItemKeys` 查最低价和在售数量；发送前等服务器的节流许可。Auctionator 今天有价的、15 分钟内查过的跳过。

## 合理价

- **自己的历史**：最近 14 天（不含今天）每天的最低价，取中位数。至少 3 天才用。
- **起步价**：自己不足 3 天时，用图鉴 PvP·联盟 11-26 那天的下四分位价（只有 300 件常见商品有）。只给联盟角色，11-26 之后 14 天过期，可在设置里关掉。

## 用法

打开拍卖行：先用 Auctionator 已有的价格出结果，3 秒后自动查询缺的物品。有新结果时弹出窗口并响一声。

- 左键一行：在拍卖行里搜这件物品（看最低价那一档有几个，自己决定买不买）
- 右键一行：以后不再显示
- 鼠标悬停：价格来源、合理价怎么来的、每个赚多少
- 设置页：调阈值和开关；「检查数据来源」告诉你 Auctionator 能不能读到、有几件今天的价格

命令：`/ahs` 打开窗口，`/ahs scan` 立即查询，`/ahs check` 检查数据来源，`/ahs reset` 清空价格历史。

## 包里染色

背包里拍卖价 ≤ 卖店价 × 110% 的物品，格子上盖一层绿色。打开商人时聊天框报一句：几格标绿、全部卖店约得多少，另有几格还不知道拍卖价。只染色，不自动卖。

- 打开拍卖行时，包里能卖店（有卖店价值、没绑定）的物品会和候选物品一起查价格，包里的先查。
- 拍卖价按这个顺序取：本次登录查到的 → 自己最近 3 天的记录 → Auctionator 最近 3 天的价格。都没有的不染。
- 物品信息里标着「没有卖店价值」的、你标记过「商人不收」的，不染。
- 支持暴雪自带的背包（分开的包和合并背包）。用了其他背包插件时染不上色，但打开商人时的提示照样有。

## 不碰暴雪界面（0.4.1）

0.4.0 在暴雪背包和拍卖行界面上动了手脚（调用背包界面的函数、在格子按钮上建贴图、Hook 背包的显示脚本、改拍卖行搜索框、把窗口加进 Esc 关闭列表），会「污染」这些界面。之后你右键卖店或在拍卖行购买时，游戏会把受保护操作被拦下算到本插件头上，弹窗让你禁用。0.4.1 全部去掉：

- 绿色是本插件自己的框，只是位置对齐到背包格子，不接收鼠标；对暴雪的格子按钮只读不写。
- 结果窗口左键不再操作拍卖行搜索框，改为在聊天框给出物品链接（Shift+点链接放进搜索框）。
- 拍卖行上方的按钮属于本插件，只是位置贴着拍卖行。
- 结果窗口不再加进 Esc 关闭列表，用右上角的关闭按钮或 `/ahs`。
- 万一游戏还是拦下了操作，聊天框会提示是哪个函数，并记进存档，方便查原因。

## 合规设计

- 免费，源代码全部公开、没有混淆；没有广告，不索取捐赠。
- 不自动购买、出售、上架或取消，所有交易由你自己点。
- 不读取、不保存卖家名字或任何玩家信息；存档里只有物品编号、日期和价格数字；不上传、不联网。
- 读 Auctionator 只用它公开的接口，不碰它的存档。
- 只查几百件候选物品，每批等服务器节流许可再发，不扫整个拍卖行。

## 用到的游戏接口

均在无限 1.60.1 客户端接口文档中（无限图鉴 wuxianwow.com/api 收录的 1.60.1.71037 文档）：

- 拍卖行：`C_AuctionHouse.SearchForItemKeys`、`MakeItemKey`、`GetBrowseResults`（`BrowseResultInfo`：itemKey、totalQuantity、minPrice）、`HasFullBrowseResults`、`RequestMoreBrowseResults`、`IsThrottledMessageSystemReady`；事件 `AUCTION_HOUSE_SHOW`、`AUCTION_HOUSE_CLOSED`、`AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`、`AUCTION_HOUSE_BROWSE_RESULTS_ADDED`、`AUCTION_HOUSE_BROWSE_FAILURE`、`AUCTION_HOUSE_THROTTLED_SYSTEM_READY`
- 物品：`C_Item.GetItemInfo`（第 11 个返回值是商店收购价）、`GetItemInfoInstant`、`GetItemNameByID`、`RequestLoadItemDataByID`
- 其他：`C_Timer.After`、`C_Timer.NewTimer`、`C_Sound.PlaySound`、`GetRealmName`、`UnitFactionGroup`、`GetTime`、`IsShiftKeyDown`、`date`、`time`、`wipe`、`tinsert`；事件 `ADDON_LOADED`、`PLAYER_LOGIN`、`SAVED_VARIABLES_TOO_LARGE`

文档里查不到、都包在保护里取不到就退回的：暴雪窗口模板（只用来建本插件自己的窗口和按钮）、`Enum.AuctionHouseSortOrder`（取不到用文档里的值 0）、Auctionator 的接口、背包格子按钮的 `GetBagID`（只读）。

## 还不确定的地方

- **没有在游戏里跑过。** 离线测试 `lua5.1 tests/test_logic.lua` 用模拟的游戏接口和 Auctionator 跑了 52 项，全部通过。
- **Auctionator 的接口写法没能核对原文**（这个环境打不开它的源代码）。用的是 `GetAuctionPriceByItemID(调用者, 物品ID)`、`GetAuctionAgeByItemID`、`RegisterForDBUpdate`，全部包在保护里、检查返回值类型。在游戏里点设置页的「检查数据来源」或输入 `/ahs check`，能看到读没读到。
- **查询会占用拍卖行的浏览结果**：插件查询那几秒，拍卖行浏览列表里显示的是它查的物品。正在自己搜东西时，可以在设置里关掉「打开拍卖行时自动查询」，需要时再点「立即查询」。
- **TOC 版本号 16001 是推算值**，提示过期就勾选「加载过期插件」。
