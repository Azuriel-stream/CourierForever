# Courier Forever

Mail routing for a bank character on **WoW: Forever** (interface 16001).

Open a mailbox and Courier's window docks to the right of it. It lists every item in your mail, grouped by item type
("Silk Cloth ×143"), without opening any mail. Search, filter by category, tick what you want, pick one of your
characters and press **Send**. Courier takes the items into your bags, packs them into mails of up to 12 stacks and
sends them, one mail after another, until the order is done.

- **Checks first:** free bag space (one stack at a time is taken and mailed on, so a few free slots are enough) and
  gold for postage (checked again before every mail).
- **Amounts:** send all of an item or type an amount. Courier picks the mail stacks that add up to it exactly (or
  with the least left over, which stays in your bags), using as few stacks as possible.
- **Expiring mail:** items with a stack in mail that expires within 3 days get a red row ("15 in 2d"), the tooltip
  lists those mails, and the **Expiring soon** category shows only them. Courier always sends expiring stacks first.
- **More than the server sent:** the server hands out a limited number of mails and more about once a minute;
  Courier shows the countdown and fetches the rest by itself while its window is open.
- **Never touches** COD or GM mail.
- **Your characters** appear in the recipient list after they log in once with Courier enabled (same realm and
  faction). Names you type are remembered after the first mail. Mail needs the **full name** (first name and surname).

## Take into your bags

Need something for this character? Tick the items (and the **Gold** row, shown on top when mail carries gold, for
example auction sales) and press **Take**: no recipient needed. Courier takes them from however many mails they're
spread over, expiring stacks first, gold first. A stack in a mail can't be split, so asking for 30 from stacks of 20
brings 40; the summary says so before you press Take. Bag space is a warning, not a blocker: Courier takes until the
bags are full, then tells you what it took. COD and GM mail stay manual.

## Mailbox snapshots

Every time a character opens a mailbox, Courier remembers what it held. Away from a mailbox, `/courier` or the
minimap button opens the same window read-only: pick any of your characters in the banner to see what's waiting in
their mail ("seen 2 h ago"), with the expiry days still counting down. Mail that has expired since is left out.

Pick **All characters** to see every mailbox combined; hover an item to see who holds how many.

## Standing orders

A character that needs items can order them. Open Courier away from a mailbox, pick another character's mailbox
(or All characters), tick items, set amounts and press **Order**: the order is for the character you're logged in
on. When any of your characters opens a mailbox that holds ordered items, Courier says so in chat and shows a gold
strip with **Fill**: it ticks what's still needed (up to what's there) and addresses the mail; you press Send.
Any Courier mail of the item to the requester counts; a partial fill leaves the rest open for the next mailbox.
The requester hears about progress and completion at its next login. The **Orders** tab lists every open order
with its progress and who holds the items, and cancels orders.

## Commands

| Command | What it does |
|---|---|
| **Courier** button (beside Blizzard's Inbox / Send Mail tabs) or `/courier` | show or hide the window; at a mailbox the choice is remembered for the next visit |
| minimap button, `/courier minimap on` / `off` | open Courier anywhere (snapshots); hide the button |
| `/courier auto on` / `off` | open the window with the mailbox (default on) |
| `/courier forget <name>` | remove a typed recipient |
| `/courier orders` | list open standing orders in chat |
| `/courier log` | the last send or take, step by step (for bug reports) |
| `/courier status` | version and settings |
| `/courier debug` | last blocked action (for bug reports) |

When you open a mail, Courier moves beside it and moves back when the mail closes.

## Tests

`./tools/test.ps1 CourierForever` from the workspace root: luacheck + the wowsim tests in `tests/` (a fake mailbox).
