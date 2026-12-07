# Composer completion — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Adds the composer behavior sheet 05 asks for that isn't built: autosave,
"Use this time for all", per-post platform options, and "Edit for
{platform}" from queue and calendar cards.

## Autosave

- Per-destination video framing supports landscape (16:9), vertical (9:16), square (1:1), and portrait (4:5). Scrubbing selects a frame for review. After rendering, the user approves the encoded result before the destination can be scheduled, or selects Original framing. See [the crop API](04_Rails_Plugin_API_Specification.md#host-owned-video-crop).
- Shared text, media choices and each platform's overrides save
  automatically 2 seconds after typing stops, and when focus leaves a field.
- An indicator by the footer shows **Saving…**, **Saved** (with the time) or
  **Save failed · Retry**. It is announced politely to screen readers.
- Saves send the post's `lock_version`. If someone else saved first, the
  composer shows "This post changed in another tab or by someone else.
  Review the latest version." with the two versions side by side for the
  changed fields; nothing is overwritten silently.
- On failure, the form keeps its local state for the session
  (`sessionStorage`, cleared after a successful save) and the browser warns
  before leaving the page.
- **Scheduling requires a confirmed save:** Schedule and Publish now are
  disabled while a save is pending or failed.
- Autosave never schedules, unschedules or moves anything.
- A new post is created on the first autosave, so a draft appears in Drafts
  as soon as something is typed.

## "Use this time for all"

- A link under the schedule table: **Use this time for all**. It asks for a
  date and time, then switches the selected rows to Fixed time at that time
  and shows which rows changed.
- It never changes account content, never touches rows that are already
  publishing, and is never the default.

## Per-post platform options

Today an addon's settings (for example Mastodon visibility and content
warning) apply to every post of the workspace. Addons may now also declare
options that can differ per post.

- **Manifest:** a new optional list `target_options`, in the same format as
  `settings` (key, type, values, default, label, help). Types: `enum`,
  `string` (with `max_length`), `boolean`.
- **Composer:** the platform tab shows the addon's target options under the
  text. Empty means "use the workspace setting", shown as the placeholder.
- **Storage:** values are stored in `post_targets.provider_options`
  (existing column), validated against the declaration; unknown keys are
  refused. Changing them creates a new revision of that target only.
- **Addons** see the post's options through `context.settings`: the host
  merges the target's declared options over the workspace settings when the
  post is sent (`Publishing::TargetOptions`), so addons need no change.
- First declarations: Mastodon `visibility` and `content_warning`; YouTube
  `title` and `privacy_status`, matching their existing workspace settings.

## "Edit for {platform}" from cards

- Queue and calendar cards get **Edit for {platform}** in their menu. It
  opens the composer with that account's tab selected.
- For a target that is preparing media or publishing, the menu shows **Copy
  to new draft** instead (already built in the composer).

## Code outline

- `autosave_controller.js` (Stimulus): debounce, request, indicator,
  sessionStorage, `beforeunload`.
- `PostsController#update` accepts JSON autosaves and answers 409 with the
  current values on a stale `lock_version`.
- `SignalCraft::Plugins::Manifest` validates `target_options`; a
  `TargetOptions` value object validates submitted values.

## Acceptance criteria

- Typing, waiting 2 seconds and reloading keeps the text; the indicator
  showed Saving then Saved.
- With the network blocked, the indicator shows Save failed, Schedule is
  disabled, leaving the page warns, and Retry saves once the network is back.
- Two tabs editing the same post: the second save shows the conflict and
  loses nothing.
- "Use this time for all" changes only the selected rows to Fixed time.
- A Mastodon post set to "unlisted" in its tab is published unlisted while
  the workspace default stays public.

## Changes to other sheets

- 04: manifest `target_options`; addons read per-post options before
  workspace settings.
- 05: the conflict wording above.
