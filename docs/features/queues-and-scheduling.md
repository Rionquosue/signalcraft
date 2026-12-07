# Queues and scheduling

## What it does

Each account has a queue of recurring time slots. Queued posts take the next
free slot; fixed-time posts go out at their own time. Daylight-saving
changes, reorders, pauses and late workers are all handled without ever
giving two posts the same slot.

## How to use it

- **Queue page** (`/`, the dashboard): one column per account with its
  queued cards in sheet 05's status language. A card with media shows up to
  four small previews (an image's or video's 480-pixel thumbnail, or a plain
  square while media is still being prepared) above its media count. A
  Publication unconfirmed card offers Check status, Open account and
  Resolve… (see `publishing.md`); "Copy to new draft" copies the text and
  media. Card actions sit on their
  own row under the status badges.
- **Slots:** edit an account's weekdays and local times; the editor shows the
  next ten occurrences.
- **Reorder:** drag a card to a new place in its column, or use Move up /
  Move down; either way a preview shows the changed dates before saving.
- **Copy to another account:** drag a card onto another account's column, or
  use "Copy to another account…" on the card. A page asks "Add a copy for
  {account}?" and shows that platform's problems first; the original stays.
- **Views:** Columns or List, an account filter, and Expand on long cards.
  "Add a post" on a free slot opens the composer with that account chosen.
- **Pause / Resume:** pausing stops that account only; resuming shows which
  posts move and to when.

## How it works

- Slot times are local wall-clock times in the queue's timezone. A time
  skipped by clocks moving forward moves to the next valid time; a time that
  happens twice uses the first occurrence (`Scheduling::WallClock`).
- `Scheduling::QueueAllocator` assigns slot occurrences under the queue's row
  lock and a version check, so a stale reorder is refused ("This queue
  changed"). A unique index guarantees one entry per occurrence.
- **Lock order:** a queue's row is locked before any of its targets, by every
  path, so they never deadlock.
- **Lateness:** a target up to `missed_schedule_grace_seconds` late still
  publishes; later than that it's marked missed with a reason and actions
  (`Scheduling::Lateness`).

A destination with an active crop must have its current encoded result approved before it can be scheduled. Other destinations on the same post keep their own readiness states.

## Code

| Part | Where |
|---|---|
| Pages | `DashboardController`, `ChannelQueuesController`, `QueueMovesController` |
| Scheduling | `app/services/scheduling/` |
| Models | `ChannelQueue`, `QueueSlot`, `QueueEntry` |

## Settings

`default_timezone`, `missed_schedule_grace_seconds`.

## Tests

`queue_allocator_test`, `slot_calendar_test`, `wall_clock_test`,
`lateness_test`, `channel_queues_controller_test`, `dashboard_controller_test`.

## Not built yet

Nothing from sheet 11-3. On touch screens, hold a card for about half a
second to pick it up, then move and lift.

Group-managed members need Schedule and publish on the account to change its queue. See [User management and permissions](user-management.md).
