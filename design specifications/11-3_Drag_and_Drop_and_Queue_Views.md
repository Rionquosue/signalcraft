# Drag and drop and queue views — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Adds the pointer interactions and queue-page controls of sheet 05 (Queue
view, Scheduling and timezone interaction). Every drag has a keyboard
alternative that already exists or is added here; no workflow is drag-only.

## Queue: drag to reorder

- Queued cards get a drag handle. Dropping a card in a new position opens the
  same preview as Move up/down: the changed dates, then **Save order**.
- The move commits through `Scheduling::QueueAllocator` with the queue's
  version. A conflict shows "This queue changed. Review the updated order."
  and keeps the intended move so it can be retried.
- Fixed-time cards (pinned) can't be dragged within the queue.

## Queue: drag to another account

- Dropping a card on another account's column never moves it. A dialog asks
  **Add a copy for {account}?**, checks that account's platform rules
  (length, media, required options) and shows problems before confirming.
- Confirming adds a new target for that account to the same post, in that
  account's queue; the original target is unchanged.
- Keyboard alternative: the card menu's **Copy to another account…**.

## Calendar: drag to reschedule

- Dragging a scheduled target to another day or time opens a confirmation
  showing the old and new time in the display timezone, and that the target
  becomes **Fixed time**.
- Only that target changes; the post's other targets stay as they are.
- Times that don't exist or happen twice in the account's timezone use the
  same choices as the composer (02, Scheduling semantics).
- Keyboard alternative: the card menu's **Reschedule…** opens a date and time
  picker with the same confirmation.

## Queue page controls

| Control | Behavior |
|---|---|
| Add to this slot | On empty slots: opens the composer with that account selected in Queue mode; saving assigns that slot if it is still free, otherwise the next free one, and says so |
| Expand | Card text shows four lines; Expand shows the rest in place |
| List view | A toggle between columns and one list sorted by time; remembered per user in local storage |
| Account filter | Shows only the chosen accounts; remembered per user in local storage |

## Implementation notes

- Use native pointer events in a Stimulus controller (`drag_controller.js`):
  no new JavaScript dependency. Touch: long-press to start dragging.
- Respect reduced motion; no column-shifting animation; a background
  refresh never moves a focused card.
- Drop targets are announced ("Drop to place before {card}").

## Acceptance criteria

- Dragging a card two places down shows the preview and saves both changed
  dates; a concurrent reorder in another tab produces the conflict message
  and keeps the move.
- Dragging an X card onto the Bluesky column adds a Bluesky copy only after
  confirmation and leaves the X target in place.
- Dragging a calendar target to tomorrow 10:00 switches it to Fixed time at
  10:00 in the display timezone; siblings are unchanged.
- Every action above can be done by keyboard alone.

## Changes to other sheets

None; this implements sheet 05 as written.
