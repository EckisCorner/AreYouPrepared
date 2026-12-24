# Changelog

## 1.6.0
- New: **Post to chat**. Right-click a list > Raid, Party, Guild or Whisper posts it as readable chat lines with item links and amounts (e.g. "10x [Major Healing Potion]"). Nobody needs the addon to read it. Long lists are split into several messages with a short pause between them. Also `/ayp post raid|party|guild|target|w <name> [list]`.
- New: **Send list** to another player who has Are You Prepared? too. Right-click a list > Send to <target> or Send to...; the other player gets a prompt and the list is added as a copy when they accept. You see in chat whether they accepted or declined. Also `/ayp send [player] [list]` (no name = your target).
- New: **reagent lists from recipes**. Shift-click a recipe in the profession window into the add field, enter in Qty how many you want to craft and click Add: you get a new list named after the recipe (in the folder "Recipes") with the reagents for one craft, and the craft count as the list's factor. Adding the same recipe again raises that list's factor. Reagent variants become alternatives, optional reagents are skipped. Restock then buys what's missing.
- New: **recipe profit**. Recipe lists show "Profit" in the Total row: what the crafted items sell for (TSM min buyout or market value, else Auctionator) minus the 5% auction house cut and the cost of all reagents, for the whole craft count. Hover it for the breakdown; "?" means a price is missing.
- New: **list factor**. Enter a factor in the Total row (under Need) to multiply every Need of the list, e.g. ×2 to stock up for two raid nights. The values you entered stay as they are, so factor 1 restores them. Missing, the tracker, Restock, Withdraw, Collect and Post to chat all use the multiplied amounts; each row shows the multiplied amount small next to its Need (e.g. "=10"), and the list name shows the factor (e.g. "Raid ×2"). With several lists shown, set it per list via right-click > Factor.
- New: **Need 0**. An item with Need 0 stays on the list but never counts as missing, so nothing restocks it and it isn't posted to chat. Buff items with Need 0 still show on the buff bar.
- Faster **Withdraw** and **Deposit** at the bank: all whole stacks move at once instead of one every quarter second. Afterwards AYP checks what is really left and moves the rest, so nothing is skipped.
- Faster **Collect** and **Attach** at the mailbox: the next stack follows as soon as the previous one has arrived, instead of after a fixed pause.
- Less CPU: item counts come from a single pass over your bags for all items, instead of one pass per item.
- Changed: the buff bar only shows a missing buff when you carry the item (or one of its alternatives) in your bags.

## 1.5.0
- New: **Collect** button at the mailbox. Takes the list items you're missing out of your mail (whole stacks, cash-on-delivery mails are skipped) and stops when your bags are full.
- New: settings page (Options > AddOns > Are You Prepared?, or `/ayp settings`): choose whether Collect counts bank items as owned (default: only your bags), and turn the tracker, buff bar and minimap icon on or off. Right-click Collect for the bank setting too.

## 1.4.0
- New: preset library (sidebar > Presets...). Ready-made leveling and raid lists for all nine classes: 21 presets with 79 lists. Pick a class, then a preset; loading adds a copy in its own folder. Nothing is added until you load a preset, and updates never change lists you already loaded.

## 1.3.1
- Buff bar: with several of an item with charges in your bags (e.g. Wizard Oil), a click uses the one with the fewest charges left.

## 1.3.0
- New: **Restock** button at the auction house (also with TSM's window). It buys what's missing (bank stock counts as covered), item by item: it searches the auction house, picks the cheapest offer (also among an item's alternatives) and shows a confirmation with amount, price and a comparison to the usual price (TSM market value, else Auctionator, else what you paid last time). Gear and other non-stackables need one click per piece. If the price rose meanwhile, you confirm again.
- Bought items arrive by mail; Restock doesn't buy them again while they are on the way.
- Restock skips bind-on-pickup and quest items, Soul Shards and Healthstones.
- The Restock window also shows the vendor price when a vendor sells the item (TSM, or prices remembered from vendors you opened).
- Changed: which lists are ticked is now saved per character. Every character starts with the selection you had so far.
## 1.2.0
- New: list sidebar inside the window, like browser bookmarks. Toggle it with the icon in the title bar or a click on the list name; drag its edge to change the width. The window grows with it, so the item columns keep their width.
- New: folders for lists (one level). Drag lists onto a folder or drag lists and folders to reorder them. Click a folder to fold it, right-click it to rename or delete it (its lists are kept).
- New: an empty list you fill with "Add equipment set..." moves into a "Gear" folder.
- Changed: Rename and Delete moved from the top right into a list's right-click menu.
- The sidebar scrolls with the mouse wheel when it holds more lists than fit.
- New: traffic-light status. A yellow check means your bags are short, but bank and alts have the rest; red means you are still short. The total row turns yellow when every gap is covered.
## 1.1.0
- New: "Add equipment set..." in the list dropdown adds every piece of an Equipment Manager set to the current list (two identical rings or trinkets count as 2).
- Fix: buff food (and potions) could be learned as a weapon buff when eaten while a weapon oil was active, which hid the food icon on the buff bar. Wrongly learned entries are cleared once.

## 1.0.1
- Attach, Deposit and the item name search now include the Reagent Bag.
- Withdraw, Deposit, Attach and Buy are always clickable and tell you in chat when there is nothing to do.

## 1.0.0
- First public release.
