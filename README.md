# Courier Forever

Mail routing for a bank character on **WoW: Forever** (interface 16001).

Open a mailbox and Courier's window docks to the right of it. It lists every item in your mail, grouped by item type
("Silk Cloth ×143"), without opening any mail, plus what your bags can send. Search, filter by place and category,
tick what you want, pick one of your characters and press **Send**. Courier takes the items into your bags, packs
them into mails of up to 12 stacks and sends them, one mail after another, until the order is done.

- **Checks first:** free bag space (one stack at a time is taken and mailed on, so a few free slots are enough) and
  gold for postage (checked again before every mail).
- **Amounts:** send all of an item or type an amount. Courier picks the mail stacks that add up to it exactly (or
  with the least left over, which stays in your bags), using as few stacks as possible.
- **Expiring mail:** items with a stack in mail that expires within 3 days get a red row ("15 in 2d"), the tooltip
  lists those mails, and the **Expiring soon** category shows only them. Courier always sends expiring stacks first.
- **More than the server sent:** the server hands out a limited number of mails and more about once a minute;
  Courier shows the countdown and fetches the rest by itself while its window is open.
- **Bags first:** what's already in your bags goes out before mail stacks, except mail stacks that are about to
  expire: those go first. Soulbound items are never offered.
- **Merged stacks:** stacks taken from the mail only join a stack they fit into whole, so 54 Silk Cloth can come out as
  12, 17, 16 and 9. Courier merges them (20, 20, 14) before attaching: fewer attachments, less postage. Take does the
  same with what it took.
- **Packed in whole stacks:** when a send needs more than one mail, an item is split between mails only at full
  stacks, so no item pays postage for a partial stack twice. Every mail but the last carries all 12 attachments.
- **Never touches** COD or GM mail.
- **Your characters** appear in the recipient list after they log in once with Courier enabled (same realm and
  faction). Names you type are remembered after the first mail. Mail needs the **full name** (first name and surname).

## Take into your bags

Need something for this character? Tick the items (and the **Gold** row, shown on top when mail carries gold, for
example auction sales) and press **Take**: no recipient needed. Courier takes them from however many mails they're
spread over, expiring stacks first, gold first. A stack in a mail can't be split, so asking for 30 from stacks of 20
brings 40; the summary says so before you press Take. Bag space is a warning, not a blocker: Courier takes until the
bags are full, then tells you what it took. COD and GM mail stay manual.

## Mailboxes, bags and banks of all your characters

Courier remembers what each character's mailbox held (every time it opens one), what its bags hold (at login and on every
change) and what its bank holds (whenever the bank is open: the game shows a bank only then, so it's
"seen 2 days ago"). Away from a mailbox, `/courier` or the minimap button opens the same window read-only: pick any
of your characters to see their mailbox, bags and bank, with the mail expiry days still counting down. The place
filter (Everywhere / Mailbox / Bags / Bank) narrows the list; each row says where the item is.

Pick **All characters** to see everything combined. **Item tooltips** anywhere in the game list who holds the item
and where ("Culter Vault: mail 20 · bank 40"), with a total (`/courier tooltip off` to turn that off). The minimap
button's tooltip and `/courier gold` show each character's gold.

## Standing orders

A character that needs items can order them. Open Courier away from a mailbox, pick another character's mailbox
(or All characters), tick items, set amounts and press **Order**: the order is for the character you're logged in
on. When any of your characters opens a mailbox and its mailbox or bags hold ordered items, Courier says so in chat
and shows a gold strip with **Fill**: it ticks what's still needed (up to what's there; bags first, unless mail is
expiring) and addresses the mail; you press Send. If that character's bank holds the items, the strip says so
("30 in your bank: fetch it first").
Any Courier mail of the item to the requester counts; a partial fill leaves the rest open for the next mailbox.
The requester hears about progress and completion at its next login. The **Orders** tab lists every open order
with its progress and who holds the items where (mail, bags, bank), and cancels orders: **×** asks first;
**Shift-click ×** removes at once.

### Keep in stock

Open Courier away from a mailbox, pick another character's view (or All characters), tick items, set the amount and
press **Keep in stock**: the character you're logged in on keeps at least that many. Its stock is what it holds in
bags, bank and mailbox (as last seen) plus Courier mail on its way to it. When it falls short, Courier orders the rest
as a standing order marked "(stock)"; when stock comes back another way, that order is lowered or closed. Rules wait
until the character has opened its bank once. The Orders tab lists the rules ("keep on Kaelen", stock / minimum,
where it is); × removes a rule (its open order stays). An order you top up by hand is never lowered.

### Order reagents

On the profession window, set the number of crafts in the box beside **Order reagents** and click it: a list opens
beside the window with each reagent, what this character is missing (reagents × crafts, minus what it holds anywhere
and what its open orders already ask for) and which of your characters hold it. Untick what you don't want ordered,
such as vendor items, and press **Order ticked**. Unticked reagents stay unticked in every recipe and on all your
characters until you tick them again; **Craft** on the Orders tab leaves them out too. Chat names what was missing but
not ordered. **Shift-click** the button to order without the list.

### Crafting suggestions

Courier remembers what each character can craft once it has opened that profession window. When an order can't be
filled because no other character holds enough of the item, but the character who ordered it can make it (Thorium
Ore into Thorium Bar, cloth into bolts, leather upgrades...), the order on the Orders tab says so: "20 short: no one
can send them. Caelia can make them from Thorium Ore ×20 (Culter Vault 40)". **Craft** orders the missing reagents
for that character instead and lowers the item's order by the shortfall. A minimum stock rule then counts what can
be crafted from the reagents on their way. **Order reagents** mentions it in chat too. One step only (ore → bar);
`/courier crafts` lists the saved recipes.

If the character who ordered can't make it but another of your characters can (Kaelen makes Light Leather for
Caelia), the hint names that character, the one holding reagents for the most crafts. **Craft** then orders the
reagents for the crafter; the order stays open and reads "Kaelen crafts them (N left)" until Kaelen sends what it
made (Fill at a mailbox, as usual). Kaelen is reminded at login: "Craft Light Leather ×100 for Caelia: reagents on
hand for 30".

## Routing rules

The **Routes** tab at a mailbox shows what **Send all** would send where, item by item, and why:
1. your own **Keep in stock** amount stays with you;
2. other characters' **open orders** come first (oldest first);
3. an **item rule** ("Silk Cloth → Kaelen"), else a **category rule** ("Herbs → Caelia");
4. no rule: the character whose saved recipes use the item. If several do, pick one: that becomes an item rule.

Every line has a target dropdown: picking a character (or **Keep here**) saves an item rule. Untick lines you
don't want sent this time. Category rules are added at the bottom of the tab; × removes a rule. **Send all** sends
recipient by recipient from the mailbox only (your bags stay as they are), with the usual log; Stop halts it.
Mail stacks can't be split in the mailbox, so a partial amount brings the rest of that stack into your bags.

## At the bank

When you open your bank and there's something to do, a Courier panel opens beside it (no panel = nothing to fetch
or store; its X closes it until your next visit):
- **Take out of the bank:** what other characters' open orders still need from this bank (beyond what your bags and
  mailbox already hold), plus items you marked yourself. To mark items: open Courier away from a mailbox, pick your
  own character, tick items in your bank, set amounts, press **Pull at bank**. **Take** per item or **Take all**
  moves the exact amount into your bags (split off a stack if needed, topping up stacks you already carry). The
  panel says how many free bag slots that needs; bank slots holding these items, and their page tabs, get a gold
  frame.
- **Put away:** tops up what the bank already holds: those items move from your bags onto the bank's stacks, then
  into free bank slots. Never what an open order still needs, never what you just took out, and no soulbound items
  that don't stack (gear).
  One row per item, and you decide what goes:
  - **Tick:** ticked items go to the bank, unticked ones stay in your bags. New items start ticked.
  - **keep:** how many to hold back. With 35 in your bags and keep at 20, 15 go.
  - **Put** moves only that item; **Put away** moves everything ticked.

  Ticks and keep amounts are remembered per character. If everything left stays in your bags, the panel doesn't open;
  `/courier bank` opens it anyway, to change a choice. Items the bank doesn't hold yet aren't listed: right-click them
  in your bags to store them, and Courier offers them from then on.

## Commands

| Command | What it does |
|---|---|
| **Courier** button (beside Blizzard's Inbox / Send Mail tabs) or `/courier` | show or hide the window; at a mailbox the choice is remembered for the next visit |
| minimap button, `/courier minimap on` / `off` | open Courier anywhere (snapshots); hide the button |
| `/courier auto on` / `off` | open the window with the mailbox (default on) |
| `/courier forget <name>` | remove a typed recipient |
| `/courier orders` | list open standing orders in chat |
| `/courier crafts` | saved recipes per character and profession |
| `/courier stock` | minimum stock rules with current stock |
| `/courier expiry` / `on` / `off` | mail expiring soon on any character (as last seen); `on`/`off`: the same list at login (default on) |
| `/courier gold` | gold per character on this realm |
| `/courier tooltip on` / `off` | who holds an item, and where, in item tooltips (default on) |
| `/courier log` | the last send or take, step by step (for bug reports) |
| `/courier bank` | at the bank: open the panel, even with nothing to do (to change what stays in your bags) |
| `/courier banklog` | the last bank take-out or put-away, step by step |
| `/courier status` | version and settings |
| `/courier debug` | last blocked action (for bug reports) |

When you open a mail, Courier moves beside it and moves back when the mail closes.

## Tests

`./tools/test.ps1 CourierForever` from the workspace root: luacheck + the wowsim tests in `tests/` (a fake mailbox).
