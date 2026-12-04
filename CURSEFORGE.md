# CurseForge listing

Text to paste into the CurseForge project pages. Everything here is in English.

## Project name

BagWorth

## Summary (short description)

Shows what everything in your bags is worth and marks what to sell to a vendor and what to list on the auction house. Never buys or sells.

## Categories

- Bags & Inventory (primary)
- Auction & Economy
- Tooltip

## Description

**BagWorth** answers one question for every item in your bags: vendor or auction house?

**What it does**

- **Keeps every price it learns**, per realm and faction: still there after you leave the auction house, log out or reload.
- **Prices your bags at the auction house, fast.** A quick check of your bag items when the auction house opens, plus every result that passes through the client: your searches, other addons' searches, other addons' full scans. Listings are read for a **going rate** where a few cheap bait listings could have sent something valuable to the vendor.
- **Knows whether a vendor really buys it.** Some items show a vendor price that vendors refuse. BagWorth tells "vendor buys" from "probably" and "won't buy", and learns from your own sales.
- **Colors your bag slots.** Green "NPC" = sell to a vendor, blue "AH" = list it. Readable at a glance. Works with Blizzard's bags, Bagnon, AdiBags, ElvUI, BetterBags and Baganator, without changing their UI, and checks each slot's icon so offline or bank views are never marked wrongly.
- **Three tooltip lines**: vendor price (or "won't buy"), auction price, where to sell.
- **Merchant summary**: opening a merchant prints how many kinds to sell and for how much.

**Smart about the auction house**

- Recommends the auction house only when it pays at least 10% more than the vendor after the cut (adjustable).
- Reads Auctionator's prices too, if installed.
- Never scans the whole auction house.

**Safe by design**

- Alerts only: every sale and purchase is your own click.
- No hooks on Blizzard or bag-addon code, so it can't get your vendor sales blocked.
- Stores no player data; nothing is uploaded.
- Free and open source (MIT).

**Languages**: English and Simplified Chinese, following the game language.

**Commands**: `/bw` (window), `/bw scan` (check prices now), `/bw check` (price sources), `/bw reset` (forget prices).

Source code and tests: https://github.com/arthaszyb/wow-BagWorth

## Gallery

Upload from `media/`:

| File | Title | Description |
|---|---|---|
| `gallery-1-bag-marks.png` | Bag marks and tooltip | Green "V" = sell to a vendor, blue "AH" = list on the auction house. Layout preview with sample data. |
| `gallery-2-window.png` | Sell to vendor | Everything in your bags a vendor pays about as much for, with totals. Layout preview with sample data. |
| `gallery-3-settings.png` | Settings | Margin, price age, marks, tooltips and learning. Layout preview with sample data. |

Replace these with in-game screenshots when available (crop out chat and other players' names).

Project avatar: `media/logo-400.png` (400x400).

## Changelog for 1.2.0

- Price cache: prices stay after leaving the auction house and are only replaced by newer ones; an empty or incomplete answer no longer wipes a known price.
- Reads every auction result the client receives (your searches, other addons' searches and full scans) for your bag items.
- Listings read only where bait could flip the advice, so the check finishes much sooner.
- Bag slots are tinted and labeled ("NPC" / "AH") instead of a small corner tag.
- Tooltip cut to three lines: vendor price, auction price, where to sell.

## Changelog for 1.1.0

- Going rate instead of the lowest buyout: reads the listings and ignores a few cheap bait units.
- Bag addon support: Bagnon, AdiBags, ElvUI, BetterBags, Baganator; icon check before marking.
- Default mark is a corner tag (border optional), clear of quality borders and counts.

## Changelog for 1.0.0

- New focus: the value of what's in your bags. Prices bag items when the auction house opens, marks slots
  (vendor / auction house), adds tooltip lines and a merchant summary, and learns which items vendors buy.
- Replaces AHScout's market scanning.

## Game version

World of Warcraft: Infinite (client 1.60.1). If CurseForge has no matching game version, list the closest
Classic Era version and state the client version in the description.

## License

MIT
