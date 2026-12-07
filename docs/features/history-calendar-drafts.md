# History, Calendar and Drafts

## What it does

Three views of the workspace's posts beyond the queue.

| Page | Shows |
|---|---|
| History (`/history`) | Published, failed, cancelled and uncertain targets, filterable by outcome, with attempt details and links to the post on the platform |
| Calendar (`/calendar`) | A month grid of scheduled and published targets in the display timezone, with details for the selected day |
| Drafts (`/drafts`) | A grid of unscheduled posts with attachment carousels, a text preview, and publication readiness |

## How it works

- History reads publish intents and attempts, so every attempt's outcome and
  receipt is visible.
- Dragging an entry to another day, or "Reschedule…" on the entry, opens a
  confirmation with the new date and time; confirming makes that publication
  Fixed time and leaves the post's other platforms as they are.
- Selecting a month opens it immediately. Previous and Next move one month at a time.
  Day cards show up to three short post previews and a count for the rest.
  Select any day to see its publications, including their time, account and status.
  Calendar converts each target's UTC time to the display timezone.
- Draft cards show shared attachments and any distinct media attached to a draft platform version. Swipe or use the arrow buttons to browse. The text box shows the shared text, and **Continue editing** opens the composer.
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

`test/controllers/history_calendar_drafts_test.rb` follows the actual rendered day link and month form. Browser-script simulations cover immediate month submission and attachment navigation, including swipe overscroll.

## Not built yet

Nothing from sheet 11-3.

Group-managed members see posts only when all destinations are visible to them. See [User management and permissions](user-management.md).
