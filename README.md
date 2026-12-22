# Are You Prepared? – Quick Start

Keep checklists of everything you want to carry (flasks, food, potions, reagents, repair bots...) and see at a glance if you're ready.

## Install
1. Unzip and copy the `AreYouPrepared` folder to
   `World of Warcraft\_forever_\Interface\AddOns\`
2. Restart the game (a full restart the first time, so the icon loads).

## Open it
- Click the **backpack icon** on the minimap, or type `/ayp`.

## Lists
- Pick a list in the **sidebar** on the left of the window (starts with *Raid* and *Adventuring*). The icon at the top left of the title bar (or a click on the list name) shows or hides the sidebar; drag its right edge to change its width.
- **+ New list...** at the bottom of the sidebar creates one. Right-click a list to **rename** or **delete** it.
- Tick the checkbox next to several lists to view them combined.
- **Folders:** drag a list onto a folder to put it in, drag lists and folders to reorder them. Right-click a list > *Move to folder* / *New folder...*. Right-click a folder to rename or delete it (its lists are kept). Click a folder to fold it. Lists made from an equipment set go to *Gear* automatically.
- **Export / Import** (bottom of the sidebar) lets you share a list as a text string.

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
Under the tracker, an icon appears for each flask, elixir, buff food, scroll or weapon oil on your list whose buff is **missing**. **Click to use it.**
- Works in any client language. Common buff items are known; others are learned the first time you use them.
- Item missing or wrong? **Right-click its row > Show on / Hide from buff bar.**
- It doesn't update in combat. Right-click the tracker header > *Hide buffs* to turn the bar off.

## Helper buttons (bottom right of the window)
- **Bank open:** **Withdraw** takes what you're missing from the bank, **Deposit** puts list items into the bank.
- **Vendor open:** **Buy** buys what's missing (if the vendor sells it).
- **Mailbox open:** **Attach** adds list items to a mail (also works with TSM's mail window).
- **Auction House open:** click a row to search for that item.

## Commands
| Command | What it does |
|---|---|
| `/ayp` | Open / close the window |
| `/ayp tracker` | Show / hide the tracker |
| `/ayp minimap` | Show / hide the minimap icon |
| `/ayp <list name>` | Print that list's status to chat (handy in a macro) |

Right-click the minimap icon to toggle **Missing only**.
