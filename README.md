# AHScout

An auction house scout for **World of Warcraft: Infinite** (China client 1.60.1).

AHScout flags two kinds of auction listings and highlights bag items that are better sold to a vendor.
It only alerts. It never buys, sells, posts or cancels anything.

| Tab | Rule | Default |
|---|---|---|
| Below vendor | Lowest buyout < vendor sell price: buy and sell to a vendor | at least 50c profit each |
| Below fair price | Lowest buyout ≤ 65% of the fair price, and relisting at the fair price minus the 5% cut earns at least 10s each | gear excluded |
| Bag tint | Bag items whose auction price ≤ 110% of the vendor price get a green overlay | adjustable 100%–200% |

![Below vendor](media/gallery-1-below-vendor.png)

*Layout preview with sample data.*

The addon follows the game language: Simplified Chinese on zhCN/zhTW clients, English everywhere else.

## Installation

1. Download the latest release, or clone this repository.
2. Put the folder in `Interface\AddOns\` and name it **`AHScout`** (the folder name must match `AHScout.toc`).
3. Optional: install Auctionator. AHScout reads its prices and needs far fewer queries of its own.

The `Interface` number in the TOC (16001) is derived from the client version. If the game lists the addon
as out of date, tick "Load out of date AddOns", or run `/run print(select(4, GetBuildInfo()))` and put that
number in the first line of `AHScout.toc`.

## Usage

Open the auction house. AHScout first shows results from Auctionator's prices, then queries what is
missing. Results appear after every batch; a sound plays and the window opens when something new turns up.

- **Left-click** a row: prints the item link (Shift-click it into the search box).
- **Right-click** a row: on "Below vendor", marks the item as "vendor won't buy"; on "Below fair price", hides it.
- **Hover** a row: price source, how the fair price was computed, profit each.
- **Settings** tab: every threshold has `[-]` `[+]` buttons (Shift-click for steps of 10).

When a merchant opens, one chat line tells how many bag slots are tinted and roughly what a vendor pays.

Commands: `/ahs` toggles the window, `/ahs scan` queries now, `/ahs check` shows which price sources
work and how fast queries are, `/ahs reset` clears the price history for this realm and faction.

## Where prices come from

1. **Auctionator** (if installed), through `Auctionator.API.v1`, the API it offers to other addons.
   Today's prices are used directly; older ones fill the price history. AHScout recalculates whenever
   Auctionator updates. Its saved data is never read or changed.
2. **Own queries** of sellable bag items plus 617 candidate items bundled in `Data.lua`, picked from a
   [wuxianwow.com](https://wuxianwow.com) snapshot of the PvP Alliance auction house (2026-11-26): items listed
   below vendor price that day, items listed far below market, items with an unusually low guide price,
   the most-listed trade goods and consumables, and common Leatherworking materials.

Queries never scan the whole auction house. They use `C_AuctionHouse.SearchForItemKeys` in batches of
50 and are kept short:

- most important first: bag items, then items near vendor price or confirmed vendor-sellable, then the rest;
- an automatic query stops after 150 items (adjustable); the rest come up the next time;
- recently queried items are skipped (important ones for 30 minutes, others for 6 hours);
- while the server throttles, readiness is polled every 0.25 s; a batch without an answer for 8 s is skipped
  and retried once at the end.

The fastest way to get prices is one full scan in Auctionator; AHScout then barely queries anything itself.

## Fair price

- **Own history**: the median of the daily lowest prices over the last 14 days (today excluded), once
  there are at least 3 days.
- **Starter price**: until then, the lower-quartile price from the bundled snapshot (about 300 common items).
  Used only on Alliance characters, expires 14 days after the snapshot, and can be turned off.

## Vendor prices that vendors don't honor

The vendor price in the client data is not always honored by the server (Blinding Powder, for example,
shows 1s 25c but vendors refuse it). An item is listed under "Below vendor" only if wuxianwow.com confirmed
that vendors buy it, or its own fair price is not below the vendor price. Items you mark as "vendor won't
buy" are never listed. Bag tint skips items the game flags as having no vendor value.

## Safety and policy

- Free and fully open source (MIT). No ads, no donation requests.
- No automation: every purchase or sale is the player's own click.
- No player data: seller names are never read or stored; the history holds item IDs, dates and prices only.
  Nothing is uploaded; the addon has no network access.
- Blizzard's UI is never modified. The bag tint is the addon's own frame positioned over the slot;
  Blizzard's bag and auction house frames are only read. Changing Blizzard UI from addon code taints it,
  and the game then blocks later purchases or vendor sales and blames the addon.
- If the game ever does block an action, AHScout prints which function it was and keeps the last 20 in
  its saved data.

## Game API used

All of these are in the 1.60.1 client's API documentation (as indexed at wuxianwow.com/api, build 1.60.1.71037):

- Auction house: `C_AuctionHouse.SearchForItemKeys`, `MakeItemKey`, `GetBrowseResults`, `HasFullBrowseResults`,
  `RequestMoreBrowseResults`, `IsThrottledMessageSystemReady`; events `AUCTION_HOUSE_SHOW`, `AUCTION_HOUSE_CLOSED`,
  `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED`, `AUCTION_HOUSE_BROWSE_RESULTS_ADDED`, `AUCTION_HOUSE_BROWSE_FAILURE`,
  `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`
- Items and bags: `C_Item.GetItemInfo`, `GetItemInfoInstant`, `GetItemNameByID`, `RequestLoadItemDataByID`,
  `C_Container.GetContainerNumSlots`, `GetContainerItemInfo`; events `BAG_UPDATE_DELAYED`, `MERCHANT_SHOW`
- Other: `C_Timer.After`, `NewTimer`, `NewTicker`, `C_Sound.PlaySound`, `GetLocale`, `GetRealmName`,
  `UnitFactionGroup`, `GetTime`, `IsShiftKeyDown`, `date`, `time`, `wipe`; events `ADDON_LOADED`, `PLAYER_LOGIN`,
  `SAVED_VARIABLES_TOO_LARGE`, `ADDON_ACTION_BLOCKED`, `ADDON_ACTION_FORBIDDEN`

Not in the documentation, and wrapped so a failure falls back safely: Blizzard frame templates (used only for
AHScout's own window and buttons), `Enum.AuctionHouseSortOrder` (falls back to the documented value 0),
Auctionator's API, and the read-only `GetBagID` of bag slot buttons.

## Localization

`Locales.lua` holds the Chinese strings; English text is the key itself, so a missing translation falls
back to English. The test suite checks that every string in the code has a translation with the same
placeholders. Translations into other languages are welcome.

## Tests

```bash
lua5.1 tests/test_logic.lua
```

67 checks against a simulated game API and Auctionator: queries, both opportunity kinds, starter prices,
Auctionator reads, throttling, retries, hiding, bag tint, blocked-action logging and localization.
The tests do not replace in-game testing.

## Known limits

- Auctionator's API calls follow its public v1 API but could not be checked against its source here;
  `/ahs check` shows whether prices come through.
- While AHScout queries, the auction house browse list shows the queried items. Turn off "Query prices when
  the auction house opens" if that gets in the way, and use "Query now" instead.
- Bag tint supports Blizzard's own bags (separate and combined). With other bag addons the merchant chat
  summary still works.

## License

[MIT](LICENSE) © arthaszyb
