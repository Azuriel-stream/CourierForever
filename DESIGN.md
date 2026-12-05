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
| `Modules/Snapshot.lua` | saves each character's mailbox on every read; read-only views with days counted from now |
| `Modules/Dispatcher.lua` | plan (checks) + the send job; `OnMailSent(fn(recipient, items))` after each mail |
| `Modules/Orders.lua` | standing orders: add (merges), fill offers per requester at a mailbox, delivery counting, login reports |
| `UI/Kit.lua` | Bulwark's look (same author): palette, fills, gold lines, buttons, checkboxes, edit boxes, dropdown lists |
| `UI/Window.lua` | live mode (docked to `MailFrame` / `OpenMailFrame`, send) and snapshot mode (anywhere, read-only, character picker) |
| `UI/Minimap.lua` | minimap button (opens the window anywhere) |

## Send job (Dispatcher)

A `C_Timer` ticker (0.15 s, Blizzard's Open All delay) runs rounds of three phases:

1. **take**: one stack at a time (`TakeInboxItem`). Which stacks: `Dispatcher.PickStacks`, re-run on the fresh inbox
   before every take: stacks in mail expiring within 3 days first, then a 0/1 knapsack over the other stacks for the
   least left over, then the fewest stacks, then the soonest expiry. After a take Courier waits for
   `MAIL_INBOX_UPDATE` (and, if the mail was emptied, for it to be deleted), then credits what arrived (bag diff);
   an unticked item stops the job, nothing arriving is retried twice (kb gotchas#mail-take-stale).
   Stops taking when one mail's worth (12 stacks) is in the bags or no free slot is left.
2. **attach**: one stack per tick onto Blizzard's Send Mail page (`PickupContainerItem` / `SplitContainerItem` for a
   partial amount, then `ClickSendMailItemButton`). Attached stacks stay locked in the bags until the mail goes.
3. **send**: `GetSendMailPrice` vs `GetMoney`, then `SendMail(fullName, subject, "")`; the next round starts on
   `MAIL_SEND_SUCCESS`.

**Take jobs** (`PlanTake` / `StartTake`, kind `"take"`): only the take phase, into this character's bags. Gold first
(`TakeInboxMoney` on `Inbox:FirstMoneyMail()`, not COD/GM; settled like a take, credited by the `GetMoney` diff),
then the picked stacks with no 12-stack limit. A mail stack can't be split, so the plan shows the overshoot
(`extra`). Stops when no free slot fits the item (`Utils.RoomFor`: general + matching profession bags, like Open All
stopping at 0 free). Stop leaves Blizzard's Send Mail attachments alone.

Stops (attachments taken off again) on: Stop, mailbox closed, `MAIL_FAILED`, a take that doesn't arrive, not enough
gold, bags full. The game's red error text (`UI_ERROR_MESSAGE`) is shown with the reason.

Evidence: reads/takes on unopened mail, attach from addon code, and `SendMail` from addon code (click and timer)
are all [in-game 2026-12-05]. `SendMail` from `/run` is refused (#noscript).
