# Are You Prepared?

Never show up to a raid without your flasks again. Make checklists of everything you want to carry (flasks, food, potions, reagents, repair bots...), see at a glance what's missing, and restock quickly from your bank, vendors, the mailbox or the auction house.

Made for **WoW Forever**. Download it on [CurseForge](https://www.curseforge.com/projects/1891846) or from the [GitHub releases](https://github.com/EckisCorner/AreYouPrepared/releases).

## Features
- **Checklists** with the amount you need of each item. View several lists combined.
- **Sidebar and folders:** keep your lists in folders and sort them by drag and drop.
- **Clear status:** green check = enough in your bags, yellow check = your bank and alts have the rest, red cross = still short.
- **Quick restocking** at the bank, vendor, mailbox and auction house. **Restock** at the auction house buys what's missing at the cheapest price, with a confirmation per item that compares it to the usual and the vendor price.
- **Tracker:** a small, movable window that shows only what you still need.
- **Buff bar:** an icon for each missing flask, elixir, food, scroll or weapon oil buff you carry the item for. Click it to use the item.
- **Alternatives:** mark items as interchangeable, so their stock counts together.
- **Equipment sets:** add a whole gear set to a list.
- **Recipes:** shift-click a profession recipe into the add field to get a reagent list for it, multiplied by how many you want to craft.
- **Sharing:** post a list to raid, party, guild or whisper chat, send it straight to a friend who has the addon, or export it as a text string.
- **Presets:** a library of ready-made leveling and raid lists for every class. Load only what you want.
- **Per character:** each character keeps its own selection of lists; the lists themselves are shared.
- **Optional:** Alts Forever shows what your alts carry, TSM or Auctionator show the cost of what's missing.

## Install
1. Unzip and copy the `AreYouPrepared` folder to
   `World of Warcraft\_forever_\Interface\AddOns\`
2. Restart the game (a full restart the first time, so the icon loads).

## Open it
- Click the **backpack icon** on the minimap, or type `/ayp`.

## Lists
- Pick a list in the **sidebar** on the left of the window (starts with *Raid* and *Adventuring*). The icon at the top left of the title bar (or a click on the list name) shows or hides the sidebar; drag its right edge to change its width.
- **+ New list...** at the bottom of the sidebar creates one. Right-click a list to **rename** or **delete** it.
- Tick the checkbox next to several lists to view them combined. Which lists are ticked is saved per character; the lists themselves are shared by all your characters.
- **Folders:** drag a list onto a folder to put it in, drag lists and folders to reorder them. Right-click a list > *Move to folder* / *New folder...*. Right-click a folder to rename or delete it (its lists are kept). Click a folder to fold it. An empty list you fill with *Add equipment set...* moves into a *Gear* folder.
- **Post to chat:** right-click a list > *Raid*, *Party*, *Guild*, *Whisper <target>* or *Whisper...* posts it as readable lines with item links and amounts. Anyone can read it, no addon needed.
- **Send list:** right-click a list > *Send to <target>* / *Send to...* sends it to a player who has Are You Prepared? too. They get a prompt and the list is added as a copy when they accept.
- **Export / Import** (bottom of the sidebar) lets you share a list as a text string.
- **Recipes:** open your profession window, click into the add field and shift-click a recipe. Enter in *Qty* how many you want to craft and click *Add*: a new list named after the recipe (folder *Recipes*) holds the reagents for one craft, and the craft count is its factor. Adding the same recipe again raises the factor. The Total row then also shows the **profit**: sale value of the crafted items minus 5% auction house cut and all reagents (hover for details, needs TSM or Auctionator prices).
- **Need 0** keeps an item on the list without counting it as missing.
- **Factor:** the small *×* field in the Total row (under Need) multiplies every Need of the list (e.g. 2 for two raid nights). Your entered values stay and each row shows the multiplied amount next to it; 1 restores them. With several lists shown: right-click a list > *Factor*.
- **Presets...** (bottom of the sidebar) opens a library of ready-made lists for every class (leveling and raid). Pick a class, then a preset. Nothing is added until you load a preset; loading adds a copy in its own folder, and addon updates never change lists you loaded.

## Status
- Green check: you carry enough in your bags.
- Yellow check: not enough in your bags, but your bank and alts have the rest.
- Red cross: still short, even counting bank and alts.

## Add items
Use the add row under the list:
- **Drop** an item from your bags on the field, **shift-click** an item, or **type** its name or ID.
- Set the quantity and press **Add**.
- **Equipment sets:** sidebar > **Add equipment set...** adds every piece of a set (from the Equipment Manager) to the current list.
- Change the **Need** number in any row at any time. Hover a row and click **×** to remove it.

Columns: **Have** (bags), **Need**, **Bank**, **Alts** (if you use Alts Forever), **Cost** of what's missing (TSM or Auctionator). Click a header to sort, drag it to reorder, drag the divider to resize.

## Alternatives
Some items are interchangeable (e.g. two foods). **Right-click a row > Add alternative**. Their stock adds up towards the Need.

## Tracker
A small window that lists only what's still missing.
- Toggle: `/ayp tracker` or **Shift+click** the minimap icon.
- Drag the header to move it, use the corner grip to resize, scroll with the mouse wheel when the list is long, right-click the header to **Lock** or hide it.

## Buff bar
Under the tracker, an icon appears for each flask, elixir, buff food, scroll or weapon oil on your list whose buff is **missing**, as long as you carry it in your bags. **Click to use it.**
- Works in any client language. Common buff items are known; others are learned the first time you use them.
- Item missing or wrong? **Right-click its row > Show on / Hide from buff bar.**
- Items with charges (e.g. Wizard Oil): with several in your bags, a click uses the one with the fewest charges left.
- It doesn't update in combat. Right-click the tracker header > *Hide buffs* to turn the bar off.

## Helper buttons (bottom right of the window)
- **Bank open:** **Withdraw** takes what you're missing from the bank, **Deposit** puts list items into the bank.
- **Vendor open:** **Buy** buys what's missing (if the vendor sells it).
- **Mailbox open:** **Collect** takes what's missing from your bags out of the mail (whole stacks; cash-on-delivery mails are skipped). Whether bank items count as owned (default: only your bags) is set in the settings or with a right-click on Collect. **Attach** adds list items to a mail. Both also work with TSM's mail window.
- **Auction House open:** click a row to search for that item. **Restock** buys what's missing (bank stock counts as covered), one item after the other:
  - it searches the auction house and picks the cheapest offer, also among an item's alternatives;
  - a window shows amount, price and how it compares to the usual price (TSM market value, else Auctionator, else what you paid last time);
  - **Buy** buys it (gear and other non-stackables: one per click), **Skip** goes to the next item, **Stop** ends it. If the price went up in the meantime, you confirm again;
  - bought items arrive by mail and are not bought twice while they are on the way;
  - bind-on-pickup and quest items (also Soul Shards and Healthstones) are skipped;
  - if a vendor sells the item, the window shows the vendor price too (from TSM, or remembered from vendors you opened).

## Commands
| Command | What it does |
|---|---|
| `/ayp` | Open / close the window |
| `/ayp tracker` | Show / hide the tracker |
| `/ayp minimap` | Show / hide the minimap icon |
| `/ayp settings` | Open the settings (also under Options > AddOns) |
| `/ayp post raid\|party\|guild\|target\|w <name> [list]` | Post a list to chat (default: your current list) |
| `/ayp send [player] [list]` | Send a list to a player with the addon (no name = your target) |
| `/ayp <list name>` | Print that list's status to chat (handy in a macro) |

Right-click the minimap icon to toggle **Missing only**.

## Feedback
Found a bug or have an idea? Open an [issue](https://github.com/EckisCorner/AreYouPrepared/issues) or leave a comment on CurseForge.
