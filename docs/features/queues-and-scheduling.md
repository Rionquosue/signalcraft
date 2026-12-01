# Queues and scheduling

## What it does

Each account has a queue of recurring time slots. Queued posts take the next
free slot; fixed-time posts go out at their own time. Daylight-saving
changes, reorders, pauses and late workers are all handled without ever
giving two posts the same slot.

## How to use it

- **Queue page** (`/`, the dashboard): one column per account with its
  queued cards in sheet 05's status language.
- **Slots:** edit an account's weekdays and local times; the editor shows the
  next ten occurrences.
- **Reorder:** Move up / Move down on a card, with a preview of the changed
  dates before saving.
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

- Drag-and-drop on the queue page and calendar, the copy-to-another-account
  dialog, "Add to this slot", card Expand, list view and account filters
  (sheet 11-3). Move up/down works today.
