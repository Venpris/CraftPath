# CraftPath

Finds the cheapest way to level a crafting profession in WoW Forever by crafting items and
selling them, priced from your Auctionator scan data.

## Installing

Copy this folder into `World of Warcraft\_forever_\Interface\AddOns` so that the path ends in
`AddOns\CraftPath\CraftPath.toc`, then restart the game. It needs the
[Auctionator](https://www.curseforge.com/wow/addons/auctionator) addon for auction prices.
QuestieDB is optional and adds vendor names and coordinates to tooltips.

## Using it

1. Run an Auctionator scan at the auction house so prices are fresh.
2. Open the window with `/craftpath` (or `/cpath`), the **CraftPath** button above the
   profession window, or the addon list on the minimap.
3. Pick a profession and a skill range. The window shows three lists:
   - **Route** - what to craft at each skill range, the recipes to learn first and where they
     come from (hover a row for materials, prices, vendors and reputation requirements).
   - **Shopping list** - every material to buy, how many you already own, and whether the
     auction house or a vendor is cheaper. *Auctionator list* saves it as an Auctionator
     shopping list; *Search AH* searches for it while the auction house is open.
   - **What to sell** - the crafted items you end up with and whether each goes to the
     auction house or a vendor.

### Choosing a different recipe for a skill range

Click any craft row in the route to see every recipe that could cover that skill range, ranked
the same way the route ranks them: lowest expected net cost per skill point first, counting
the price of a recipe you would still have to buy. Recipes that only cover part of the range
are listed after the ones that cover all of it, and ones with a poor skill-up chance last.

Each option also shows what its **materials** cost on their own, as if nothing you make
sells. Click the "Ranked by..." line at the top of the list to rank by that instead, which is
the list to use when an item has no buyers on the auction house. To plan the whole route that
way, set the sell mode to **Ignore sales: cheapest to craft**.

Under the options the list continues with **recipes that would fit the range but are not
available**, each with the reason: a recipe source you have switched off, a reputation you
have not reached, a material with no price, a cooldown, or one you excluded. Where it can be
worked out, the line also says what the recipe would cost per point, so you can tell whether
it is worth unlocking. Hover a line for where the recipe comes from; click one you excluded to
bring it back.

Click an option to use it for that range. The route is rebuilt around your pick and marks it
"your pick"; click that row again to hand the choice back. Right-click any recipe to exclude it
everywhere. **Reset my choices** undoes all picks and exclusions. Shift-click a craft row to
open the recipe in the profession window.

`/craftpath help` lists the slash commands.

## How the numbers are worked out

- **Materials** cost the lower of the last scanned auction price and the vendor price. A
  material you can craft more cheaply from parts (bolts, bars, powders) is priced that way.
- **Crafted items** are worth their auction price minus the 5% cut, or their vendor price if
  that is higher. Only the first *Max AH sales per item* (default 10) count at auction price;
  the rest are valued at vendor price, because the market will not absorb fifty of one item.
- **Skill-ups**: a recipe always gives a point while orange, then the chance falls in a
  straight line to zero at grey. The route uses the expected number of crafts, so real runs
  vary a little either way.
- **Recipes you do not know** are added only when what they save is more than what they cost
  (trainer fee, vendor price, or auction price of the recipe).
- **Cooldown recipes** (Mooncloth, transmutes) are never used, neither for skill points nor to
  make materials. Anything that needs their product is priced at what it costs to buy.

## What it learns while you play

The bundled data is a snapshot. The addon corrects it from the game itself:

- opening a **profession window** records which recipes you know and any recipe whose
  thresholds or materials differ from the bundled data;
- opening a **vendor** records what materials and recipes really cost there;
- opening a **profession trainer** records real training costs and skill requirements.

`/craftpath status` shows what has been learned; `/craftpath forget` discards it.

## Limits worth knowing

- Auction prices are a snapshot. Buying hundreds of one material will push its price up, and
  crafted gear can be slow to sell.
- Vendor prices for materials and for 737 recipe items come from Wowhead. Individual vendors
  charge up to about 10% more or less than the listed price; the addon switches to the real
  price once you have opened that vendor. Recipes Wowhead lists no price for are estimated.
- Recipes that need Merchant's Favor are off by default. When enabled, their gold price is
  counted but the favor itself is not.
- A handful of rare materials (Arcane Crystal, Black Lotus, the new Forever reagents) are also
  sold by one vendor at a high fixed price. That price is used only as a ceiling when the
  auction house is dearer or has none.
- A few dozen recipes list a skill requirement that the two data sources disagree on; they
  are marked "approximate" in the tooltip.
- Mining only covers smelting, which cannot carry you to 300 on its own.
- Vendor names and coordinates in tooltips need the QuestieDB addon; without it you get the
  zone only.

## Data and credits

- Recipe thresholds, materials and outputs: [Wowhead's WoW Forever database](https://www.wowhead.com/forever).
- Recipe sources (trainers, vendors, quests, reputation): the WhatsTraining addon by Sveng,
  MIT License (see `Data/WhatsTraining-LICENSE.txt`).
- Prices: the public API of the Auctionator addon.

`dev/` holds the generator for `Data/*.lua` and the offline tests; the game ignores it.

## License

CraftPath is released under the MIT License (see `LICENSE`). The recipe source data taken from
WhatsTraining keeps its own MIT notice in `Data/WhatsTraining-LICENSE.txt`.
