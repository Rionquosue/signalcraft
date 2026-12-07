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
- **Autosave:** on the New post page the first pause in typing creates the
  draft (it appears in Drafts at once) and "Save draft" completes it with
  the chosen accounts. Clicking "Save draft" while that first save is
  pending or under way waits for it, so the form completes the same draft
  rather than making a second post. In the composer, the shared text and each platform's text save 2 seconds after
  typing stops and when the field loses focus, with Saving… / Saved / Save
  failed · Retry under the field. Unsaved text survives a reload in the same
  tab, leaving the page warns while something is unsaved, and the Schedule
  buttons are disabled until everything is saved. If someone saved the same
  text elsewhere first, the latest version is shown with "Use the latest
  version" or "Keep my text"; nothing is overwritten silently.
- **Use this time for all:** sets every editable row of the schedule table
  to Fixed time at one date and time, and says which rows changed.
- **Crop video to:** open an attached video's controls on the destination tab. Pick 16:9, 9:16, 1:1 or 4:5, move the framing sliders, and scrub the source. Choose **Generate cropped preview**, play the encoded result, and select **Use this crop** before scheduling. Moving a slider after approval requires a fresh preview. **Original framing** restores the source framing on that destination.
- **Per-post platform options:** addons may declare `target_options` (today
  Mastodon visibility and content warning, YouTube visibility and title).
  The platform tab shows them; empty means the workspace setting.

## How it works

- A `Post` holds the shared draft; each account gets a `PostTarget` with its
  own optional overrides, mode, time and revision. Editing one target bumps
  only its revision; its slot and its siblings stay as they are.
- Content can change only before publishing begins (`EDITABLE_STATES`),
  checked under a row lock.
- Platforms that need media (Instagram, TikTok, YouTube) show "Needs a photo
  or video". The X row shows the price when a budget applies.
- The "will publish now" confirmation is the composer page again with a
  422 status: Turbo shows a form response only when it redirects or reports
  an error, so a 200 would leave the button doing nothing.

## Code

| Part | Where |
|---|---|
| Pages | `PostsController`, `PostTargetsController`, `web/views/posts/` |
| Form logic | `Composer`, `MediaSelection` concern, `Publishing::TargetOptions`, `Publishing::VideoCrop` |
| Browser scripts | `web/javascript/controllers/autosave_controller.js`, `schedule_all_controller.js`, `video_crop_controller.js` |
| Models | `Post`, `PostTarget`, `PostMedia`, `PostTargetMedia` |

## Tests

`posts_controller_test`, `post_targets_controller_test`, `post_target_test`.
Autosave's browser behaviour is in
`test/javascript/controllers/autosave_controller_test.mjs` (`bin/test-javascript`).

The crop tests cover the saved framing, cross-tab responses, approval and replacement of the actual encoded result. See [the browser contract](../../design%20specifications/04_Rails_Plugin_API_Specification.md#host-owned-video-crop) and `tests/automatic_publish.sh`.

## Not built yet

Nothing from sheet 11-2.

Group-managed members are subject to the account’s Edit drafts and Schedule and publish permissions. A shared post is visible only when the member can see all its destinations. See [User management and permissions](user-management.md).
