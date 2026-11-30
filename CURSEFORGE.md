# CurseForge listing

Text to paste into the CurseForge project pages. Everything here is in English.

## Project name

AHScout

## Summary (short description)

Flags auction listings below vendor price or well below their recent fair price, and tints bag items better sold to a vendor. Alerts only; never buys or sells.

## Categories

- Auction & Economy (primary)
- Bags & Inventory

## Description

**AHScout** is an auction house scout for World of Warcraft: Infinite.

**What it finds**

- **Below vendor**: listings whose lowest buyout is under the vendor sell price. Buy them and sell to a vendor.
- **Below fair price**: listings at 65% or less of the item's fair price, where relisting at the fair price (minus the 5% auction cut) still earns at least 10 silver each.
- **Bag tint**: bag items whose auction price is within 110% of the vendor price get a green overlay, so you can sell them to a vendor quickly. A chat line on opening a merchant says how many and roughly how much the vendor pays.

**How it gets prices**

- Reads prices from **Auctionator** if it is installed (through Auctionator's public API for other addons).
- Queries only your sellable bag items and a bundled list of a few hundred candidate items, in small batches, with the most important items first. It never scans the whole auction house.
- Fair price is the median of the daily lowest prices over the last 14 days. Until you have 3 days of data, bundled starter prices are used for common items.

**Safe by design**

- Alerts only: every purchase and sale is your own click.
- Never modifies Blizzard's UI, so it cannot get your purchases or vendor sales blocked.
- Stores no player data (no seller names); nothing is uploaded.
- Free and open source under the MIT license.

**Languages**

English and Simplified Chinese; follows the game language automatically.

**Commands**

- `/ahs`: open or close the window
- `/ahs scan`: query prices now
- `/ahs check`: show which price sources work and query speed
- `/ahs reset`: clear the price history for this realm and faction

Source code, issues and tests: https://github.com/arthaszyb/wow-AHScout

## Game version

World of Warcraft: Infinite (client 1.60.1). If CurseForge has no matching game version, list the closest
Classic Era version and state the client version in the description.

## License

MIT
