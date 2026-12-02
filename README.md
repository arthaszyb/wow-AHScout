# BagWorth

What is everything in your bags worth, and should it go to a vendor or to the auction house?
An addon for **World of Warcraft: Infinite** (China client 1.60.1).

![Bag marks and tooltip](media/gallery-1-bag-marks.png)

*Layout preview with sample data.*

- **Prices your bags at the auction house.** Every time you open the auction house, BagWorth checks each item
  type in your bags (only those): a quick lowest-price check first, then the individual listings for a
  **going rate** that a few cheap bait listings can't drag down.
- **Knows whether a vendor really buys it.** The client's vendor price is not always honored; BagWorth separates
  "vendor buys" (confirmed), "probably buys" and "won't buy", and learns from your own sales.
- **Marks your bag slots.** A small tag in the corner: green "V" = sell to a vendor, blue "AH" = worth
  listing (a colored border is optional). Works with Blizzard's bags and the common bag addons; see
  "Bag addons" below. Marks are BagWorth's own frames laid over the slots; nothing in the bag UI is changed.
- **Tooltip lines** on every item: the advice, what a vendor pays, the lowest auction price and what you'd
  get after the 5% cut, with totals for what's in your bags.
- **Merchant summary.** Opening a merchant prints one line: how many kinds to sell and for how much.
- Alerts only. It never buys, sells, posts or cancels anything.

The addon follows the game language: Simplified Chinese on zhCN/zhTW clients, English everywhere else.

## Installation

Put the folder in `Interface\AddOns\` and name it **`BagWorth`** (it must match `BagWorth.toc`).
Optional: Auctionator; BagWorth also reads the prices it already has.

The TOC `Interface` number (16001) is derived from the client version. If the addon shows as out of date,
tick "Load out of date AddOns", or run `/run print(select(4, GetBuildInfo()))` and put that number in
the first line of `BagWorth.toc`.

## Going rate instead of the lowest buyout

The lowest buyout is easy to fake: list two units far below the market and every price checker shows
the bait. BagWorth reads the individual listings (your own left out) and takes the price at a depth of
the largest of: your own count, 10% of everything on sale, or 3 units. That is the price you would
actually have to beat to sell your stack.

- Example: 2 units at 2s, 50 units at 20s. Lowest buyout says 2s; the going rate is 20s.
- A deep cheap tier is real supply and still counts: 50 units at 1s, 100 at 9s gives 1s.
- Items the lowest price would send to a vendor get their listings read first (bait can only make an
  item look cheaper), then the rest by value. At most 90 detailed searches a minute (documented limit: 100).
- Until the listings are read, the window marks the price with `*` and the tooltip says it is the
  lowest price only. Auctionator's prices are lowest-price too.

## Bag addons

Marks are placed by how a bag addon's slot buttons report their bag and slot:

| Convention | Addons |
|---|---|
| `GetBagID()` + `GetID()` | Blizzard bags, BetterBags, Baganator (live bags) |
| `GetBag()` + `GetID()` | Bagnon, Combuctor (Wildpants family) |
| `.bag` + `.slot` | AdiBags |
| `.bagID` + `.slotID` | ElvUI, cargBags layouts |

Before marking, the icon a button shows is compared with the item really in that slot, so offline or
other-character views, bank tabs and reused buttons are never marked wrongly. Addons with their own bag
numbering (ArkInventory) fail that check and get no marks; tooltips and the merchant summary still work.
The default corner tag stays clear of quality borders, stack counts, junk coins and item-level text.
These conventions come from the addons' usual code and are not yet confirmed in game on the 无限 client.

## How the advice works

For each item type in your bags:

| Advice | When |
|---|---|
| Sell to vendor (green, V) | what you'd get on the auction house (going rate minus the 5% cut) is not more than 10% above the vendor price; or the item is bound and a vendor buys it; or it is junk |
| List on AH (blue, AH) | the auction house pays clearly more, or vendors won't buy it and someone is selling it |
| No price yet | not checked yet, or nobody is selling it |

The 10% margin is adjustable (it covers the deposit and the wait). Auction prices are kept for 3 days
(adjustable). Freshest source wins: this session's check, your saved checks, Auctionator.

## Does a vendor really buy it?

- **Won't buy**: the game marks the item as having no sell price, BagWorth knows it is refused
  (e.g. Blinding Powder shows 1s 25c but vendors refuse it), or a vendor refused it for you.
- **Buys**: you sold it to a vendor, or wuxianwow.com confirmed it.
- **Probably buys**: the client shows a vendor price but nobody has confirmed it yet; the tooltip says so.

Learning uses events only: while a merchant is open, a stack that disappears while your money goes up was
sold; the game's "merchant doesn't buy that" error while you hover an item marks it as refused. You can also
right-click an item on the "Sell to vendor" tab to mark it as refused.

## Window and commands

`/bw` opens the window: Sell to vendor, List on AH, No price yet, Settings. Totals are at the bottom.
`/bw scan` checks prices now (auction house open), `/bw check` shows which price sources work,
`/bw reset` forgets the auction prices of this realm and faction.

## Safety and policy

- Free and open source (MIT). No ads, no donation requests.
- No automation: every sale and purchase is your own click.
- No player data: seller names are never read; saved prices are item IDs, prices and times only. Nothing is
  uploaded; the addon has no network access.
- No changes to anyone else's UI: no hooks on Blizzard or bag-addon functions or scripts, nothing written
  onto their frames. Changing Blizzard UI from addon code taints it, and the game then blocks vendor sales or
  purchases and blames the addon. If the game ever blocks something anyway, BagWorth prints which function.

## Game API used

In the 1.60.1 client's API documentation (wuxianwow.com/api, build 1.60.1.71037):
`C_Container.GetContainerNumSlots`, `GetContainerItemInfo` (`hasNoValue`, `isBound`, `quality`),
`C_AuctionHouse.SearchForItemKeys`, `MakeItemKey`, `GetBrowseResults`, `HasFullBrowseResults`,
`RequestMoreBrowseResults`, `IsThrottledMessageSystemReady`, `SendSearchQuery`, `GetNumCommoditySearchResults`,
`GetCommoditySearchResultInfo`, `GetNumItemSearchResults`, `GetItemSearchResultInfo`, `C_Item.GetItemInfo`, `GetItemNameByID`,
`RequestLoadItemDataByID`, `C_Timer`, `GetMoney`, `GetLocale`, `GetRealmName`, `UnitFactionGroup`, `GetTime`;
events `AUCTION_HOUSE_SHOW/CLOSED`, `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED/ADDED`, `AUCTION_HOUSE_BROWSE_FAILURE`,
`AUCTION_HOUSE_THROTTLED_SYSTEM_READY`, `COMMODITY_SEARCH_RESULTS_UPDATED`, `ITEM_SEARCH_RESULTS_UPDATED`, `BAG_UPDATE_DELAYED`, `MERCHANT_SHOW/CLOSED`, `PLAYER_MONEY`,
`UI_ERROR_MESSAGE`, `ADDON_LOADED`, `PLAYER_LOGIN`, `SAVED_VARIABLES_TOO_LARGE`, `ADDON_ACTION_BLOCKED/FORBIDDEN`.

In the client but not documented, used read-only and guarded: `EnumerateFrames` (finding slot buttons),
the slot buttons' `GetBagID`/`GetBag`/`GetID`, `TooltipDataProcessor.AddTooltipPostCall` (falls back to
`GameTooltip:HookScript("OnTooltipSetItem")`), `ERR_VENDOR_DOESNT_BUY`, Blizzard frame templates for
BagWorth's own window, and Auctionator's public API.

## Tests

```bash
lua5.1 tests/test_logic.lua
```

66 checks against a simulated game: advice rules, going rate against bait listings, commodity and item
listings, vendor learning, price ages, Auctionator, throttling, retries, slot discovery for Blizzard, Bagnon,
AdiBags and ElvUI conventions, the icon check, nothing written onto foreign frames, tooltips, merchant
summary and full translation coverage. Not a substitute for in-game testing.

## Known limits

- Bag addons not listed above, or whose buttons don't match the icon check, get no marks; tooltip lines
  and the merchant summary still work there.
- While BagWorth checks prices, the auction house browse list shows the checked items. Turn off
  "Check prices when the auction house opens" if that gets in the way and use "Check prices" instead.
- Auctionator's API calls follow its public v1 API but could not be checked against its source here;
  `/bw check` shows whether prices come through.

## License

[MIT](LICENSE) © arthaszyb
