# Composer and per-platform editing

## What it does

You write one shared post and choose, per account, when and how it goes
out. Each account's copy can have its own text and media without touching
the others.

## How to use it

- **New post** (`/posts/new`): write the shared text, pick media from the
  library (order and alt text), then fill the schedule table: one row per
  account with Queue, Fixed time or Now. "Schedule ready only" schedules the
  rows that have everything they need. Publishing now asks for confirmation
  first.
- **Per-platform tabs:** each account has a tab showing its preview. Editing
  there marks it "Edited for {platform}"; "Reset text to shared" and
  "Reset media to shared" (both confirm first) go back to the shared draft.
- **In-flight posts:** a target that has started publishing can't be edited;
  "Copy to new draft" starts a new post from it.
- **Save draft** keeps text and schedule choices without scheduling.

## How it works

- A `Post` holds the shared draft; each account gets a `PostTarget` with its
  own optional overrides, mode, time and revision. Editing one target bumps
  only its revision; its slot and its siblings stay as they are.
- Content can change only before publishing begins (`EDITABLE_STATES`),
  checked under a row lock.
- Platforms that need media (Instagram, TikTok, YouTube) show "Needs a photo
  or video". The X row shows the price when a budget applies.

## Code

| Part | Where |
|---|---|
| Pages | `PostsController`, `PostTargetsController`, `web/views/posts/` |
| Form logic | `Composer`, `MediaSelection` concern |
| Models | `Post`, `PostTarget`, `PostMedia`, `PostTargetMedia` |

## Tests

`posts_controller_test`, `post_targets_controller_test`, `post_target_test`.

## Not built yet

- Autosave, "Use this time for all", per-platform options such as visibility, title or content warning, and "Edit for {platform}" on cards (sheet 11-2).
- "Track clicks" toggle, store-link picker and profile-link hints (sheet 11-1).
