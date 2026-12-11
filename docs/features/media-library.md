# Media library

## What it does

Keeps every original and every modified version as a plain file in one
folder, `/var/www/signalcraft/medialibrary`, with readable names. Each
workspace indexes the files related to it. Media is validated by the
isolated FFmpeg service before it's ever shown or published.

## How to use it

- **Upload** from the Media page (`/media`) or the composer. Uploads go in
  chunks, show real progress, and resume after an interruption or a page
  reload. If the server completed an upload before the browser received its response, the browser replays completion without resending chunks. A new upload shows "Checking media" until it's validated.
- **Add files directly** by copying them into the library folder or any
  subfolder. The scan (every 10 minutes) adds them to every workspace's
  index and validates them.
- **Browse** on the Media page: folders from the library on the left, each
  original with its size, dimensions or duration, state, and where it's used
  ("Used in 3 posts" or "Not used"). "N versions" opens its modified
  versions, each with chips for the platforms it was made for, or "Added
  from the folder". Filter by kind, state (including Missing), platform and
  "Not used". Uploading while a folder is open stores the file in that folder.
- **File management:** Create folders from the upload toolbar (Organise media permission). Members with the Library files permission can rename, move, download, or send available files and their versions to Trash. Open **Trash** to restore items to their original folders. Changing a shared file requires Library files in every workspace indexing it. Files in use or being processed cannot be trashed.
- **Thumbnails:** a validated video normally gets a frame up to 480 pixels wide (from about a second in) used as its poster, and an image wider than 480 pixels gets a
  480-pixel-wide copy (JPEG stays JPEG, anything else becomes PNG to keep
  transparency). The Media page and queue cards show it instead of the
  original. It isn't listed as a version and lives as long as its original.
  Protected images get none and are shown as uploaded (07). Originals that never had one asked for
  (images added before this) get one with the library scan, ten per scan;
  until then the original is shown. Images too big for the FFmpeg service
  to decode get none either: it runs FFmpeg with `-max_alloc` at 64 MiB, so
  the decoded frame must fit below that ceiling (a 16-bit RGBA PNG over about 8.4
  megapixels doesn't). PNGs are measured from their header
  (`Media.decodable?`); these are skipped without using up a scan's ten.
- **Actions:** Use in new post (opens the composer with the file), Try again (a file whose check failed), Declare protected /
  Withdraw protection, Remove from this workspace (the file stays in the
  folder; refused while a draft or scheduled post uses it), and Rescan now.
  Try again, protection and removal need the Organise media permission;
  Rescan now needs Library files.
- **Storage:** the Media page and (for owners) the queue page show use
  against the workspace's quota, as a warning from 90%.
- **Protection:** an image declared protected against AI training is
  published byte-for-byte; no adjusted copies are made of it.

An approved destination crop remains available while the destination can use it. The encoded preview is an ordinary media variant, served with byte ranges so the player can seek.

**Already posted** shows one service icon per platform with a confirmed matching file. **Possible repost** shows similarity matches to confirmed history. The badges are based on local publication records.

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
- **A busy FFmpeg service:** a 429 or a 503 `capacity_exhausted` means the
  service turned the job away for now (it allows few jobs per consumer). The
  request waits for the service's Retry-After without using up one of its
  five attempts; only failures count, and the deadline bounds the wait.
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
| Library files, names and file management | `Media::Library`, `Media::LibraryFiles` |
| Scan | `Media::LibraryScan`, `MediaLibraryScanJob` |
| Browser and clean-up | `Media::Browser`, `Media::GarbageCollector`, `web/views/media_assets/` |
| Uploads | `Media::Uploads`, `Media::Chunks`, `UploadsController`, `upload_controller.js` |
| Processing | `Media`, `Media::Processor`, `Media::Probe`, `Media::RemoteCleanup`, `SignalCraft::FfmpegClient`, `MediaProcessingJob` |
| Previews and fetches | `Media::Preview`, `MediaStreaming`, `MediaAssetsController`, `MediaFetchesController`, `SignedMediaUrl` |
| Models | `MediaAsset`, `MediaAssetTarget`, `MediaChunk`, `UploadSession`, `ProcessingRequest` |

## Settings

`media_library_path`, `media_processing_deadline_minutes`, `max_upload_bytes`, `media_chunk_bytes`,
`max_uploads_per_user`, `workspace_media_quota_bytes`,
`max_range_response_bytes`, `ffmpeg_base_url`, `ffmpeg_api_key`,
`public_media_base_url`, `signed_media_url_ttl_seconds`.

## Tests

`test/services/media/` (library, scan, uploads, processor including "a busy
service does not use up the request's attempts", probe, FFmpeg client), `uploads_controller_test`, `media_assets_controller_test`,
`media_fetches_controller_test`, `media_asset_test`, `workspace_test`
(quotas above 2 GiB), `bin/deploy-smoke`.

## Housekeeping

- **Clean-up** (daily, in `MediaCleanupJob`): an index entry no post,
  target, attempt, provider handle, fetch link, relay grant, active job or
  version uses is marked after 7 days, and removed 7 days after that unless
  something used it again. A modified version's entry is deleted, and its
  file once no workspace indexes it. An original's entry is kept as expired
  (hidden), so the library scan doesn't import the file again; originals'
  files are never removed.
- **Deadline:** a processing job still active after
  `media_processing_deadline_minutes` (default 60) is abandoned; a check
  that was abandoned leaves the file "Couldn't check this file" with Try again.
- **Duplicates:** uploading bytes the workspace already has links to the
  existing file instead of rejecting the upload.

## Not built yet

Nothing from sheet 11-4.

Group-managed members browse their own uploads and can upload when they have Edit drafts on a visible account. Shared folder operations and platform derivative details stay restricted. If deduplication would reuse an original the member cannot see, upload completion returns a generic error and withholds the existing asset ID. See [User management and permissions](user-management.md).
