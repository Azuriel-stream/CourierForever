# CourierForever design

Not a port: no legacy addon. Decisions and evidence: `kb/addons/Courier.md` in the workspace.

## Modules (TOC order)

| File | Role |
|---|---|
| `Core/Init.lua` | namespace `CourierForever`, module registry, slash commands (`CF:AddCommand`), blocked-action interceptor |
| `Core/Config.lua` | account-wide `CourierForeverDB` (character list must be shared) |
| `Core/Utils.lua` | full name with surname, bag stacks / free slots, money text, constants |
| `Data/Categories.lua` | category filter from item class/subclass (Forever uses the modern classes) |
| `Modules/Roster.lua` | registers each character at login; recipient list; typed names remembered |
| `Modules/Inbox.lua` | reads the inbox by index into one group per item type; COD/GM mail skipped |
| `Modules/Snapshot.lua` | saves each character's mailbox on every read; read-only views (mailbox + bags + bank, `g.places`, `g.held`) with days counted from now |
| `Modules/Inventory.lua` | bags (login, `BAG_UPDATE_DELAYED`, logout), bank (only while open; a 0-slot read is never saved), gold; live view at a mailbox (inbox + sendable bags); holdings index for tooltips/orders; item tooltip hook (`TooltipDataProcessor`) |
| `Modules/Dispatcher.lua` | plan (checks) + the send job; `OnMailSent(fn(recipient, items))` after each mail |
| `Modules/Orders.lua` | standing orders: add (merges), fill offers per requester at a mailbox, delivery counting, login reports |
| `Modules/Bank.lua` | v0.7.0, while the bank is open: pull list (others' open orders this bank can fill beyond bags + own mailbox, plus picks `db.pulls[realm][name]`), put-away list (top-up of items the bank holds, minus taken-out-this-visit, order needs, picks and the player's choice per item `db.bankKeep[realm][name][itemID] = { off, keep }`, v0.13.0: `StoreRows` = all candidates, `PutAwayList` = those with something to move), move job (one split/pickup + drop per tick, waits until both slots unlock, ≤ 3 s), highlight slots |
| `Modules/Stock.lua` | v0.8.0: minimum stock rules `db.stock[realm][name][itemID]`; stock = mail + bags + bank (Holdings) + `db.transit` (Courier mail sent to it, cleared at its next inbox read); `Check()` on the owner's login / inventory / inbox changes (debounced, skipped during jobs, only after its bank was seen) keeps one auto order at the shortfall (`Orders:Add(.., auto)` / `Orders:Shrink`); expiry alert at login over all mailbox snapshots |
| `Modules/Crafts.lua` | v0.9.0: learned item recipes per character `db.crafts[realm][name][professionID]` (saved on `TRADE_SKILL_LIST_UPDATE` / `_SHOW` / `_DATA_SOURCE_CHANGED`; never linked / guild / NPC; `GetAllRecipeIDs` replaces, `GetFilteredRecipeIDs` fallback merges); `Suggest(order)`: short = remaining − what others can send, requester knows a recipe → reagents × ceil(short / yield) minus held / ordered; `Apply`: reagents ordered for the requester (`o.makes`), the order `Shrink`s by short, a stock rule gets `craft = true` (Stock counts `Craftable`). v0.10.0: `Crafter(o)` = requester if it knows a recipe, else the alt with reagents for the most crafts; for an alt, `Apply` orders reagents for it (`makesFor`), keeps the order open with `o.craftBy`; `Status(o)` (left = remaining − what the crafter holds) for the Orders tab; `Remind()` at the crafter's login |
| `Modules/Routes.lua` | v0.11.0: rules `db.routes[realm] = { items, cats }` (name or `KEEP`); `Preview()` per inbox item: own stock rule kept back, others' open orders, item rule > category rule > `Crafts:Users` (one → recipes, several → choose); `Batches` per recipient; `Summary` via `Dispatcher:Plan(.., { mailOnly = true })`; Send all = a queue of send jobs, next one 0.6 s after a job ends `done` (`Dispatcher.lastOutcome`), stops otherwise |
| `UI/Kit.lua` | Bulwark's look (same author): palette, fills, gold lines, buttons, checkboxes, edit boxes, dropdown lists, scroll bars (`Kit.ScrollBar(parent, name, model)`: Items, Orders, Routes) |
| `UI/Window.lua` | live mode (docked to `MailFrame` / `OpenMailFrame`, send) and snapshot mode (anywhere, read-only, character picker) |
| `UI/BankPanel.lua` | panel docked right of `BankFrame` (past its page tabs) while there's something to do, or after `/courier bank`; put-away rows with tick, keep box and Put (scrolling); gold frames over `BankFrame.BankPanel` item buttons and page tabs, re-laid after Blizzard rebuilds them (`hooksecurefunc` on `GenerateItemSlotsForSelectedTab` / `RefreshPageTabs`) |
| `UI/Reagents.lua` | v0.8.0: "Order reagents" button on `ProfessionsFrame.CraftingPage.SchematicForm`; recipe from `SchematicForm:GetRecipeInfo()`, crafts from its own count box, reagents from `C_TradeSkillUI.GetRecipeSchematic` (required slots); orders reagents × crafts − held − open orders. v0.12.0: the button opens a checklist (child of the recipe page, docked right of `ProfessionsFrame`; follows the selected recipe via `hooksecurefunc(form, "Init")`); unticked = `db.skipReagents[itemID]` (account-wide), read by `Crafts:Fill`, so `Crafts:Apply` skips them too and `Crafts:Craftable` ignores them; Shift-click orders without the list |
| `UI/Routes.lua` | v0.11.0: the Routes tab page (preview lines with tick + target dropdown, rules with ×, add-category row); footer text + Send all live in Window.lua |
| `UI/Minimap.lua` | minimap button (opens the window anywhere) |

## Send job (Dispatcher)

Sources per item: mail stacks expiring soon, then the bags (not soulbound, not locked), then the other mail
(`plan.fromMail` / `plan.fromBags`; bag units start as `owed`).

A `C_Timer` ticker (0.15 s, Blizzard's Open All delay) runs rounds of four phases, one round per mail. Each round
starts by planning the mail in whole stacks (`PlanRound` → `job.quota`): items in order, all of an item if its stacks
fit in the slots left, else only as many **full** stacks as fit (its rest, with the one partial stack, goes in a later
mail). So no item has a partial stack in two mails: attachments = the plan's `Σ ceil(units / max stack)`, and every
mail but the last is full. `/courier log` shows "mail N gets: ...".

1. **take**: one stack at a time (`TakeInboxItem`). Which stacks: `Dispatcher.PickStacks`, re-run on the fresh inbox
   before every take: stacks in mail expiring within 3 days first, then a 0/1 knapsack over the other stacks for the
   least left over, then the fewest stacks, then the soonest expiry. After a take Courier waits for
   `MAIL_INBOX_UPDATE` (and, if the mail was emptied, for it to be deleted), then credits what arrived (bag diff);
   an unticked item stops the job, nothing arriving is retried twice (kb gotchas#mail-take-stale).
   Takes only what this mail's quota still lacks (a taken stack's overshoot stays owed for a later mail). Bags full:
   mails what's there if anything of the quota is in the bags, else stops.
2. **merge**: partial stacks of the job's items, smallest onto the fullest, as much as fits (`SplitContainerItem` /
   `PickupContainerItem` + `PickupContainerItem` on the target), one move per tick, waiting until both slots unlock
   (3 s, else that item stays unmerged). Taken mail stacks only join a stack they fit into whole [in-game: user], so
   merging saves attachments. Take jobs run it after taking.
3. **attach**: one whole stack per tick onto Blizzard's Send Mail page (`PickupContainerItem`, then
   `ClickSendMailItemButton`): per item, the quota as full stacks, then the rest as one stack of exactly that size
   (a stack that size, else split off the smallest bigger one; if merging gave up, the biggest smaller one). A partial amount is first split into a free bag slot (`SplitContainerItem` +
   `PickupContainerItem(freeBag, freeSlot)`) and attached once it has settled there: a split on the cursor attaches
   the whole source stack [in-game 2026-12-08]. Attached stacks stay locked in the bags until the mail goes.
4. **send**: `GetSendMailPrice` vs `GetMoney`, then `SendMail(fullName, subject, "")`. After `MAIL_SEND_SUCCESS` the
   next round waits until the sent stacks have left their bag slots (≤ 5 s, else stop): the event comes while they're
   still there, and takes credit by bag diff [in-game 2026-12-17, kb gotchas#mail-sent-bags].

**Take jobs** (`PlanTake` / `StartTake`, kind `"take"`): only the take phase, into this character's bags. Gold first
(`TakeInboxMoney` on `Inbox:FirstMoneyMail()`, not COD/GM; settled like a take, credited by the `GetMoney` diff),
then the picked stacks with no 12-stack limit. A mail stack can't be split, so the plan shows the overshoot
(`extra`). Stops when no free slot fits the item (`Utils.RoomFor`: general + matching profession bags, like Open All
stopping at 0 free). Stop leaves Blizzard's Send Mail attachments alone.

Stops (attachments taken off again) on: Stop, mailbox closed, `MAIL_FAILED`, a take that doesn't arrive, not enough
gold, bags full. The game's red error text (`UI_ERROR_MESSAGE`) is shown with the reason.

Evidence: reads/takes on unopened mail, attach from addon code, and `SendMail` from addon code (click and timer)
are all [in-game 2026-12-05]. `SendMail` from `/run` is refused (#noscript).
