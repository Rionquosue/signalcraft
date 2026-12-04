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
- Dragging an entry to another day, or "Reschedule…" on the entry, opens a
  confirmation with the new date and time; confirming makes that publication
  Fixed time and leaves the post's other platforms as they are.
- Calendar converts each target's UTC time to the display timezone; the
  agenda is also the accessible fallback.
- **Archive:** a post with nothing scheduled, sending or waiting on the
  person (every publication a draft, published, failed or cancelled) can be
  archived from Drafts or the composer header. It leaves Drafts, its
  cancelled publications leave History (published and failed ones stay),
  and the notice offers Undo. An archived post opens read-only with a
  Restore button; its draft publications stay drafts. Both are audited
  (`post.archived`, `post.restored`). The design specifications don't cover
  archiving; this uses `posts.archived_at` from the schema.

## Code

`HistoryController`, `CalendarController`, `DraftsController` and their
views; `Post#archive!` and `#restore!`, with `PostsController#archive` and
`#restore`.

## Tests

`test/controllers/history_calendar_drafts_test.rb`.

## Not built yet

Nothing from sheet 11-3. On phones, empty days are hidden, so use
"Reschedule…" to move an entry to one of them.
