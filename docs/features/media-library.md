# Media library

## What it does

Keeps every original and every modified version as a plain file in one
folder, `/var/www/signalcraft/medialibrary`, with readable names. Each
workspace indexes the files related to it. Media is validated by the
isolated FFmpeg service before it's ever shown or published.

## How to use it

- **Upload** from the Media page (`/media`) or the composer. Uploads go in
  chunks, show real progress, and resume after an interruption or a page
  reload. A new upload shows "Checking media" until it's validated.
- **Add files directly** by copying them into the library folder or any
  subfolder. The scan (every 10 minutes) adds them to every workspace's
  index and validates them.
- **Protection:** an image declared protected against AI training is
  published byte-for-byte; no adjusted copies are made of it.

## File names

| File | Name |
|---|---|
| Original | Its uploaded name, made safe; `_2`, `_3` if the name holds other bytes; the same bytes reuse the existing file |
| Modified version | Beside its source: `tortilla.png` → `tortilla_modified_webp_1920x1080.webp`; audio has no size (`interview_modified_mp3.mp3`) |

## How it works

- **Uploads:** chunks are stored in PostgreSQL only while the upload is in
  progress. Completing it streams them into the library file, computes
  SHA-256, deletes the chunks and queues validation.
- **Validation and processing:** `Media::Processor` streams the file to the
  FFmpeg service, polls, and downloads the result into the library's hidden
  `.incoming` folder (resuming after an interruption). After the size and
  SHA-256 match, it moves the result to its modified-version name.
- **Index of versions:** each modified version is a variant of its source.
  Each platform it was used for (`bluesky`, `mastodon`, `x`, …) is recorded
  in `media_asset_targets`. Another workspace needing the same version of the
  same file reuses it without processing.
- **Scan:** walks the library and subfolders, skipping hidden names and files
  changed in the last minute. New files become originals; files named like
  modified versions are linked to their source; vanished files are marked
  missing (not served or published); a new file with a missing file's
  checksum is treated as a move.
- **Previews** (`/media/:id`): byte ranges from the file, capped per response,
  with the verified Content-Type, `nosniff`, sandbox CSP, and inline only for
  allowlisted types. Unvalidated uploads are never served.
- **Signed provider fetches** (`/fetch/:token`): for platforms that fetch
  media by URL; only with `public_media_base_url`, one asset per URL,
  digest-only tokens, expiry and revocation.

## Code

| Part | Where |
|---|---|
| Library files and names | `Media::Library` |
| Scan | `Media::LibraryScan`, `MediaLibraryScanJob` |
| Uploads | `Media::Uploads`, `Media::Chunks`, `UploadsController`, `upload_controller.js` |
| Processing | `Media`, `Media::Processor`, `Media::Probe`, `Media::RemoteCleanup`, `SignalCraft::FfmpegClient`, `MediaProcessingJob` |
| Previews and fetches | `Media::Preview`, `MediaStreaming`, `MediaAssetsController`, `MediaFetchesController`, `SignedMediaUrl` |
| Models | `MediaAsset`, `MediaAssetTarget`, `MediaChunk`, `UploadSession`, `ProcessingRequest` |

## Settings

`media_library_path`, `max_upload_bytes`, `media_chunk_bytes`,
`max_uploads_per_user`, `workspace_media_quota_bytes`,
`max_range_response_bytes`, `ffmpeg_base_url`, `ffmpeg_api_key`,
`public_media_base_url`, `signed_media_url_ttl_seconds`.

## Tests

`test/services/media/` (library, scan, uploads, processor, probe, FFmpeg
client), `uploads_controller_test`, `media_assets_controller_test`,
`media_fetches_controller_test`, `media_asset_test`, `bin/deploy-smoke`.

## Not built yet

- A library browser that groups versions under their original, with platform
  tags, folders and missing files (sheet 11-4).
- Media garbage collection and storage use on the dashboard (sheet 11-5).
- An overall deadline for a job stuck in `processing`, and linking a
  duplicate upload to the existing asset instead of rejecting it (sheet 11-5).
