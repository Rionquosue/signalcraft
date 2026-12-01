# History, Calendar and Drafts

## What it does

Three views of the workspace's posts beyond the queue.

| Page | Shows |
|---|---|
| History (`/history`) | Published, failed, cancelled and uncertain targets, filterable by outcome, with attempt details and links to the post on the platform |
| Calendar (`/calendar`) | Scheduled targets by week or month in a chosen display timezone; on narrow screens, an agenda list |
| Drafts (`/drafts`) | Shared posts not yet scheduled, with when they were last edited and which targets are ready |

## How it works

- History reads publish intents and attempts, so every attempt's outcome and
  receipt is visible.
- Calendar converts each target's UTC time to the display timezone; the
  agenda is also the accessible fallback.

## Code

`HistoryController`, `CalendarController`, `DraftsController` and their
views.

## Tests

`test/controllers/history_calendar_drafts_test.rb`.

## Not built yet

Drag on the calendar to reschedule (sheet 11-3); rescheduling is done from
the post today.
