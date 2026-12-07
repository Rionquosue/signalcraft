# Backend test results

Results include completed and failed stages. Full logs are in tests/.runs/.

## Run 2026-12-07-052554 UTC

Baseline commit 495b303.

- **PASS** Prepare test database (1.7s).  [Log](.runs/2026-12-07-052554/01-052554.log)
- **PASS** Rails backend and mock providers, round 1 (18.5s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-052554/02-052556.log)
- **PASS** Rails backend and mock providers, round 2 (19.2s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-052554/03-052614.log)
- **PASS** Rails backend and mock providers, round 3 (19.4s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-052554/04-052634.log)
- **PASS** Plain Ruby libraries (1.0s). 36 runs, 261 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-052554/05-052653.log)
- **FAIL (127)** Schema synchronization (0.0s). See the stage log for diagnostics. [Log](.runs/2026-12-07-052554/06-052654.log)
- **PASS** SQL schema constraints (1.4s). NOTICE:  ALL TESTS PASSED [Log](.runs/2026-12-07-052554/07-052654.log)
- **FAIL (127)** Isolated deployment and real FFmpeg (53.3s). See the stage log for diagnostics. [Log](.runs/2026-12-07-052554/08-052655.log)
- **PASS** Store Sync referral attribution with 90 days of mock storefronts (0.7s). 3240 views, 1080 clicks, 178 matched Gumroad sales; 223 Jinxxy orders and 180 itch.io sales. [Log](.runs/2026-12-07-052554/09-052749.log)

7/9 stages passed.

- **PASS** Schema synchronization (0.9s). Schema in sync with design specifications/08_schema.sql [Log](.runs/2026-12-07-052554/06-052806.log)
- **FAIL (1)** Isolated deployment and real FFmpeg (32.6s). See the stage log for diagnostics. [Log](.runs/2026-12-07-052554/08-052806.log)

8/9 stages passed.

- **FAIL (1)** Isolated deployment and real FFmpeg (72.8s). See the stage log for diagnostics. [Log](.runs/2026-12-07-052554/08-052947.log)

8/9 stages passed.

- **PASS** Isolated deployment and real FFmpeg (112.0s). PASS Web and media readiness; FFmpeg reachable from worker only. PASS Third unfinished upload receives HTTP 429 at the configured limit. PASS Ten fixture uploads with two concurrent clients, including multi-chunk, conflict and replay checks. PASS Eight originals verified through FFmpeg; malformed PNG and animated GIF rejected. PASS Original byte fidelity, valid and unsatisfiable ranges, and cross-workspace isolation. PASS PNG→JPEG, JPEG and WebP→PNG, VP9 WebM→H.264 MP4, H.264/AAC MOV→VP9/Opus WebM, WAV→MP3, seven thumbnails, and idempotent variant requests. Outputs verified with ffprobe. [Log](.runs/2026-12-07-052554/08-053214.log)

9/9 stages passed.


## Run 2026-12-07-053443 UTC

Baseline commit 495b303.

- **PASS** Prepare test database (1.9s).  [Log](.runs/2026-12-07-053443/01-053443.log)
- **PASS** Rails backend and mock providers, round 1 (21.0s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-053443/02-053445.log)
- **PASS** Rails backend and mock providers, round 2 (20.4s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-053443/03-053506.log)
- **PASS** Rails backend and mock providers, round 3 (19.4s). 463 runs, 2043 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-053443/04-053526.log)
- **PASS** Plain Ruby libraries (1.0s). 36 runs, 261 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-053443/05-053546.log)
- **PASS** Schema synchronization (0.9s). Schema in sync with design specifications/08_schema.sql [Log](.runs/2026-12-07-053443/06-053547.log)
- **PASS** SQL schema constraints (1.4s). 51 SQL integrity checks passed. [Log](.runs/2026-12-07-053443/07-053548.log)
- **PASS** Isolated deployment and real FFmpeg (206.5s). PASS Web and media readiness; FFmpeg reachable from worker only. PASS Third unfinished upload receives HTTP 429 at the configured limit. PASS 27 fixture uploads with two concurrent clients, including multi-chunk, conflict and replay checks. PASS 19 originals verified through FFmpeg; 8 corrupt or unsupported inputs rejected. PASS Original byte fidelity, valid and unsatisfiable ranges, and cross-workspace isolation. PASS PNG→JPEG, JPEG and WebP→PNG, VP9 WebM→H.264 MP4, H.264/AAC MOV→VP9/Opus WebM, WAV→MP3, and idempotent variant requests. PASS CMYK, grayscale, progressive JPEG, sRGB, Display P3 and Adobe RGB-compatible ICC inputs; 16-bit and alpha PNG, VP8, AV1, ProRes, Theora, and 10-bit HEVC BT.2020/PQ. ffprobe checked 19 conversions and 18 thumbnails. [Log](.runs/2026-12-07-053443/08-053549.log)
- **PASS** Store Sync referral attribution with 90 days of mock storefronts (0.7s). 3240 views, 1080 clicks, 178 matched Gumroad sales; 223 Jinxxy orders and 180 itch.io sales. [Log](.runs/2026-12-07-053443/09-053915.log)

9/9 stages passed.

- **FAIL (1)** Audio encoding and MP4/MKV containers (19.7s). See the stage log for diagnostics. [Log](.runs/2026-12-07-053443/09-054001.log)
- **FAIL (1)** Audio posts through the mock Mastodon API (3.2s). See the stage log for diagnostics. [Log](.runs/2026-12-07-053443/10-054021.log)

9/11 stages passed.

- **PASS** Audio encoding and MP4/MKV containers (104.0s). PASS Web and media readiness; FFmpeg reachable from worker only. PASS Third unfinished upload receives HTTP 429 at the configured limit. PASS 11 fixture uploads with two concurrent clients, including multi-chunk, conflict and replay checks. PASS 9 originals verified through FFmpeg; 2 corrupt or unsupported inputs rejected. PASS Original byte fidelity, valid and unsatisfiable ranges, and cross-workspace isolation. PASS WAV, MP3, M4A, FLAC, AAC, Ogg Vorbis and Opus re-encoded to MP3, M4A or Opus; AIFF and WMA rejected. MP4 and MKV H.264/AAC inputs and output extensions verified. [Log](.runs/2026-12-07-053443/09-054048.log)
- **PASS** Audio posts through the mock Mastodon API (4.2s). 1 runs, 70 assertions, 0 failures, 0 errors, 0 skips [Log](.runs/2026-12-07-053443/10-054232.log)

11/11 stages passed.


## Fixes verified during the run

- The schema check now uses the Rails test image's Ruby. The VM has no host Ruby executable.
- The FFmpeg test keeps fixture uploads at two concurrent sessions per user. It separately verifies HTTP 429 for a third unfinished upload.
- A valid static WebP fixture exposed missing FFmpeg demuxer and Rails MIME mappings. Both now recognize static WebP and the real container converted the fixture to PNG. Animated WebP remains a rejection case.
- The earlier shell failure occurred when the harness script was overwritten while Bash was still reading it. The rerun used a stable copy and passed.
- The FFmpeg companion Go suite passed twice from source against the container's FFmpeg executable. The companion source change is based on revision `37556264fe1bf4daaeb653f4e03f8ca953bf6ba5`.
- Adding the audio stage exposed a harness argument parsing error. The stage passed after the mode was parsed separately from the ports.
- The first successful mock publication stored its text in the Mastodon response's `content` field. The test was corrected to assert that response field. The final full Rails suite passed with the audio-post regression included.

## Supplemental verification

- **PASS** Final Rails suite after adding audio publishing coverage. 464 tests, 2,113 assertions, zero failures, errors, or skips. [Log](.runs/2026-12-07-053443/backend-rails-final.log)
- **PASS** Whole Mastodon addon suite. 13 tests, 124 assertions. The audio case created seven drafts through the posts endpoint and published seven attachments through the mock API. [First run](.runs/2026-12-07-053443/backend-mastodon-audio.log) · [Passing rerun](.runs/2026-12-07-053443/backend-mastodon-audio-retry.log)
- **PASS** FFmpeg companion Go suite, two repetitions. [Log](.runs/2026-12-07-053443/backend-ffmpeg-go.log)
- **PASS** Both real container stages combined exercised 38 fixture uploads, 28 conversions, and 20 thumbnails. Ten invalid or unsupported inputs were rejected as expected. Color-tagged fixture coverage measures acceptance and encoding integrity. Visual color fidelity was outside these tests.
- **PASS** All checked-in fixture files matched the SHA-256 manifest.
- **FAIL (1)** Image and video resolution limits (264.3s). See the stage log for diagnostics. [Log](.runs/2026-12-07-053443/09-060025.log)

11/12 stages passed.

- **PASS** Image and video resolution limits (106.0s). PASS Web and media readiness; FFmpeg reachable from worker only. PASS Submitted 15 image and video resolution cases. PASS Exact input dimensions retained from 1×1 to 16,777,216 pixels; oversized PNG and 8K MP4 rejected. PASS The exact 64 MiB RGBA source remains readable without queuing an unsafe preview. PASS Nine previews decoded, including tiny video, 4K media, and extreme aspect ratios. PASS Requests for 15- and 4097-pixel output widths failed cleanly. PASS 4K MP4 transcoded to 640×360 after rejecting oversized inputs. PASS Web, media, worker and FFmpeg stayed running without container restarts. [Log](.runs/2026-12-07-053443/09-060452.log)

12/12 stages passed.

- **PASS** 8K and social video transcode matrix (373.9s). PASS Web and media readiness; FFmpeg reachable from worker only. PASS Eight source sizes validated with the test stack's higher 8K input limit. PASS Verified 105 social-size combinations, 103 H.264 conversions, 2 clean upscale rejections, and 15 successful 8K conversions. PASS Web, media, worker and FFmpeg stayed running without container restarts. [Log](.runs/2026-12-07-053443/10-060657.log)

13/13 stages passed.

## Resolution and social video follow-up

- The first resolution run reproduced invalid thumbnail sizes on panoramic and tall images, forbidden thumbnail upscaling on small videos, and repeated work on a decoded RGBA frame at the 64 MiB allocation ceiling. Corrected geometry clamps output dimensions, preserves the source inside its preview, and retries historical geometry failures when the parameters have changed. The allocation guard skips the preview at the exact limit while the original remains readable.
- **PASS** Default deployment resolution checks. Fifteen inputs, including a 1×1 PNG and a 4096×4096 RGB PNG, nine previews, two oversized inputs rejected, two invalid output widths rejected, and a successful post-rejection 4K transcode. All services remained running. [Resolution log](.runs/2026-12-07-053443/09-060452.log)
- **PASS** Social conversion matrix. Every pairing of eight source sizes and twelve targets was exercised, plus nine crop-to-fill variants. Verified 103 H.264 conversions and two intentional upscale rejections. All 15 8K conversions succeeded, including 7680×4320 to 1024×576 in both fit and crop modes. Its isolated encoder used a 40-million-pixel limit. The default encoder limit remains 16,777,216 pixels. [Full matrix by conversion](.runs/2026-12-07-053443/10-060657.log)
- **PASS** Final Rails run after the sizing fix. 466 tests and 2,120 assertions with zero failures, errors or skips. [Rails log](.runs/2026-12-07-053443/backend-resolution-rails-final.log)
- **PASS** Automatic publishing conversions and crop approval (12.5s). 3 runs, 52 assertions, 0 failures, 0 errors, 0 skips PASS Mock upload tiktok-auto.mp4: h264 at 640×360. PASS Mock upload x-auto.mp4: h264 at 640×360. PASS Mock upload youtube-original.mp4: h264 at 640×360. PASS Mock upload tiktok-crop-right.mp4: h264 at 198×352. PASS Mock upload tiktok-crop.mp4: h264 at 198×352. PASS Mock upload bluesky-auto.jpg: mjpeg at 2000×1333. PASS Redo changed the preview from the blue right edge to the red left edge. TikTok received the approved bytes with audio and duration preserved. [Log](.runs/2026-12-07-053443/12-062812.log)

14/14 stages passed.

## Automatic publishing conversions and video crop review

- **PASS** Bluesky received a real automatically resized 2000×1333 JPEG. X and TikTok received 640×360 H.264 MP4 converted automatically from WebM. Mock YouTube received the same source video as the cropped TikTok post, with its original wide framing and bytes intact.
- **PASS** A 640×360 source was cropped to 198×352 for TikTok. The preview could be streamed before approval. Publishing was gated until approval, changing the framing invalidated the prior approval, and a stale preview could not be approved. FFmpeg decoded the initial right-edge preview as blue and the revised left-edge result as red. The mock upload matched the newly approved encoded file and preserved audio and duration. [Provider integration log](.runs/2026-12-07-053443/12-062812.log)
- **PASS** The full Rails suite completed with 470 tests, 2,136 assertions and zero failures or errors. Its three real-encoder cases were skipped in the ordinary invocation and passed separately with 52 assertions. [Full Rails log](.runs/2026-12-07-053443/backend-crop-rails-final.log)
- **PASS** The FFmpeg companion Go suite, including bounded crop coordinates. [Go log](.runs/2026-12-07-053443/backend-video-crop-go.log)
- **PASS** The preview controller hid the stale encoded result and disabled approval when framing changed in a JavaScript state test. The live provider endpoints were outside this test run.
## Unit, UI contract and documentation audit

The audit inventoried 67 Ruby test files, the JavaScript suite, the SQL reference suite and the container fixtures. It reviewed all 25 Markdown files in `docs/` against the changed behavior and updated the relevant feature pages and indexes. The Rails container, FFmpeg, publishing addon, UI and composer specifications now describe the verified contracts.

| Area | Evidence and blind spots |
|---|---|
| Browser actions and controller contracts | Simulated real Stimulus controller methods for the month selector, attachment carousel, resumable uploads and crop review. The theme script synchronized desktop and phone controls across storage and Turbo events. Rails request tests followed the rendered calendar link and form. Browser layout, native scrubbing and accessibility across engines remain outside these simulations. |
| Uploads, media and retention | Added completed-session replay, concurrent completion and late-chunk checks. Parallel completion returned the same usable original without restoring chunks. Added a regression that keeps an approved crop from garbage collection and releases it when approval clears. Simultaneous creation of different sessions near a user or workspace quota remains untested. |
| Scheduling, publishing and provider boundaries | Reviewed scheduling, snapshot, dispatch, failure, retry and reconciliation coverage. Added workspace scoping and stale framing checks for crop status. Real FFmpeg and mock TikTok, X, Bluesky and YouTube verified prepared bytes and approval. Automatic Instagram and Mastodon conversion is covered at the request-selection boundary; their live provider behavior remains unverified. |
| Accounts, settings, provider adapters and relays | Existing controller, library and provider-mock suites cover credentials, configuration, OAuth flows, reconnects, relay delivery and provider limits. Test coverage uses configured doubles and isolated stores. |
| Stores, customers, tracked links, metrics and attribution | Existing tests cover local controllers, imports, simulated attribution and provider metrics. The 90-day Grav fixture is synthetic and separate from SignalCraft's Rails store connections. |
| Schema, deployment and media limits | Checked the schema and real disposable roles. The default 8K rejection and post-rejection recovery were rerun. The earlier higher-limit 105-case social matrix was retained as historical evidence. |

- **PASS** JavaScript simulation suite. 10 tests. [Log](.runs/2026-12-07-063000-audit/ui-audit-javascript.log)
- **PASS** Rails suite. 472 tests, 2,150 assertions, zero failures or errors. Its three real-encoder tests were skipped in the ordinary invocation and all passed in the dedicated run with 53 assertions. [Rails](.runs/2026-12-07-063000-audit/ui-audit-final.log) · [Provider integration](.runs/2026-12-07-063000-audit/ui-audit-publish.log)
- **PASS** Plain Ruby. 36 tests and 261 assertions. The migration SQL matches its reference. [Log](.runs/2026-12-07-063000-audit/ui-audit-final.log)
- **PASS** 51 SQL constraints. [Log](.runs/2026-12-07-063000-audit/ui-audit-schema.log)
- **PASS** Real HTTP concurrent upload completion, late-chunk rejection, 15 resolution fixtures, nine previews and 4K recovery. No container restarted. [Log](.runs/2026-12-07-063000-audit/ui-audit-resolution.log)

## Local repost fingerprints

The offline benchmark used twelve generated source images, each with a common footer, and compared four transformed copies per image against all twelve originals. Reported errors use the stated thresholds on the same fixture set.

| Candidate | Resize | JPEG | Center crop | Edge crop | False positives / 528 |
|---|---:|---:|---:|---:|---:|
| pHash | 12/12 | 12/12 | 0/12 | 0/12 | 0 |
| PDQ | 12/12 | 12/12 | 0/12 | 0/12 | 0 |
| ImageHash crop-resistant | 12/12 | 12/12 | 0/12 | 1/12 | 0 |
| ORB with geometric inliers | 12/12 | 12/12 | 12/12 | 12/12 | 2 |

The winner is ORB at 12 geometric inliers for image review. Scores on synthetic fixtures are a starting calibration. Similarity stays visibly distinct from confirmed exact history.

- **PASS** The benchmark container produced its report with Docker networking disabled. [Benchmark](.runs/repost-fingerprints/hash-benchmark.txt)
- **PASS** The fingerprint service matched a cropped/re-encoded video to the wide original and rejected an unrelated clip. Rails stored the same relationship in PostgreSQL. [Encoder](.runs/repost-fingerprints/repost-sidecar.log) · [Worker](.runs/repost-fingerprints/repost-worker.log)
- **PASS** Rails suite. 474 tests and 2,175 assertions with no failures or errors. Three dedicated real-encoder tests ran separately and passed with 53 assertions. [Rails](.runs/repost-fingerprints/repost-rails-verified.log) · [Provider integration](.runs/repost-fingerprints/repost-publishing.log)
- **PASS** Migration, schema sync and 51 SQL constraints. [SQL](.runs/repost-fingerprints/repost-schema.log)
- The index uses confirmed SignalCraft publishing records. Live provider history, wider photo datasets, and production rollout were outside this test.
