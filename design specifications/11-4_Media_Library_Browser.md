# Media library browser — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Turns the Media page into a browser for the pooled media library (02, Media
library): each original with its modified versions, what each version was
made for, the library's folders, missing files and where media is used.

## Layout

- **Folders:** a folder list on the left (a select menu at phone width),
  built from the directories in the workspace's `library_path` values. "All
  media" is the default; the root shows as "Library".
- **Originals:** a grid of cards: thumbnail (or a placeholder), file name,
  kind, size, dimensions or duration, state ("Checking media", "Ready",
  "Rejected: {reason}", "Missing from the library folder").
- **Versions:** each card shows "{n} versions" when it has modified versions.
  Opening it lists them under the original: file name, format and size, and
  a chip per platform from `media_asset_targets` ("Bluesky", "X", …).
  Versions found by the scan with no platform say "Added from the folder".
- **Usage:** each original and version says where it's used: "Used in 3
  posts" linking to them, or "Not used".

## Filters

Kind (image, video, audio), state (ready, checking, rejected, missing),
platform (versions made for a platform), and "Not used". Filters combine and
are kept in the URL.

## Actions

| Action | Rule |
|---|---|
| Upload | Uploads into the folder being viewed (the upload names the folder; the file keeps its safe name) |
| Use in new post | Opens the composer with the original selected |
| Declare protected / Withdraw | Existing rules (07); refused while versions exist, with "Remove this image's adjusted copies first" |
| Remove from this workspace | Removes the workspace's index entry only, never the file; confirms with "The file stays in the library folder. Posts already published keep their copy." Refused while a draft or scheduled post uses it |
| Rescan now | Owners only; queues `MediaLibraryScanJob` and says "Scanning the library…" |

Renaming and moving files are done in the folder itself; the scan follows
moves.

## Storage use

The page header shows the workspace's use against its quota ("3.2 GB of
10 GB"), counting every file the workspace indexes.

## Code outline

- `MediaAssetsController#index` with a `Media::Browser` query object
  (folders, grouping, filters, usage counts in a fixed number of queries).
- The upload controller passes the folder; `Media::Uploads.complete!` places
  the file in it (`Media::Library.place!` with a folder prefix, which must
  stay inside the library).
- Thumbnails: the existing preview for images; for video, a `thumbnail`
  processing request made once and stored as a version
  (`{name}_modified_jpg_{w}x{h}.jpg`) with no platform.

## Acceptance criteria

- An original with versions for Bluesky and X shows both, each with its
  platform chip, and its usage count.
- A file deleted from the folder shows "Missing from the library folder"
  after the next scan, and can't be picked in the composer.
- Uploading while viewing `food/` stores the file in `food/`.
- Removing from the workspace leaves the file on disk and other workspaces'
  entries untouched.
- The page lists 1,000 originals in under a second on the reference hardware
  (paginated, 60 per page).

## Changes to other sheets

- 05: Media area wording above.
