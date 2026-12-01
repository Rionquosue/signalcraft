# Media housekeeping — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Implements the media rules of sheets 02 and 08 that aren't built: garbage
collection of index entries, storage use for owners, a deadline for stuck
processing jobs, and linking duplicate uploads to the existing asset.

## Garbage collection

Retention (08): a media index entry is kept while it is referenced by a post,
a target, an attempt in retained history, an active processing request or a
remote media handle.

- **Mark:** a daily pass (in `MediaCleanupJob`) sets `gc_marked_at` on
  entries with none of those references, in one transaction per batch that
  rechecks the references under row locks. Entries uploaded in the last 7
  days are never marked.
- **Unmark:** any new reference clears `gc_marked_at` in the same transaction
  that adds it.
- **Delete:** entries marked more than 7 days ago are removed, again
  rechecking references: a modified version's entry is deleted; an
  original's entry is set to `expired` instead, so its path stays known and
  the library scan doesn't import the file again. "Remove from this
  workspace" (11-4) expires the entry the same way.
- **Files:** after an entry is deleted, its file is deleted only if it is a
  modified version and no entry in any workspace points to it. **Originals
  are never deleted**, including rejected uploads; owners remove those from
  the folder themselves.
- Each pass records counts in the audit log ("media.gc": marked, deleted,
  files removed).

## Storage use

- The dashboard shows owners "Media: 3.2 GB of 10 GB" with a link to the
  Media page; at 90% it turns to a warning, at 100% uploads are refused with
  the existing message.
- Use is the sum of `byte_size` of the workspace's live entries (not failed,
  expired or rejected). The quota is the workspace's `media_quota_bytes`;
  `workspace_media_quota_bytes` is the default for new workspaces.

## Processing deadline

- A processing request that has been active for longer than
  `media_processing_deadline_minutes` (new setting, default 60) without
  reaching `completed` is abandoned: its remote job is deleted if known, the
  request becomes `abandoned` with `deadline_exceeded`, and its result entry
  becomes `failed`.
- A validation request abandoned this way leaves the original `failed`
  ("Couldn't check this file") with **Try again**, which queues a new
  validation.

## Duplicate uploads

Today a second ready original with the same bytes in a workspace is rejected
as `duplicate_media`. Instead (08, Deduplication):

- The duplicate's references (post media, target media) are moved to the
  existing ready entry, the duplicate becomes `expired`, and the upload
  answers with the existing entry, so the composer shows the existing file.
- The Media page says "Already in your library" for the duplicate upload.

## Acceptance criteria

- An upload never used becomes marked after 7 days and deleted 7 days later;
  using it in a draft in between clears the mark.
- An unused modified version's file is deleted once no workspace indexes it;
  an original's file is never deleted.
- A processing job that hangs past the deadline is abandoned and its remote
  job deleted; Try again validates afresh.
- Uploading the same image twice leaves one ready entry, and both drafts that
  picked it show it.
- The dashboard shows the right use and turns to a warning at 90%.

## Changes to other sheets

- 02: processing deadline and the file rule above (already stated:
  originals are never deleted automatically).
- `docs/variables.md`: `media_processing_deadline_minutes`.
