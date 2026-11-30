# Acceptance status

Checked on 30 November 2026 against the acceptance criteria in sheet 02 and
the UI acceptance scenarios in sheet 05. "Verified" names the automated test
or check that covers it.

## Sheet 02 (Rails container)

| Criterion | Status | Verified by |
|---|---|---|
| One post, three services, independent times, separate receipts | Met | `posts_controller_test` (independent scheduling), `dispatcher_test` (attempts and receipts per target) |
| Editing one platform's copy changes only that target; slot and siblings unchanged | Met | `post_target_test`, `post_targets_controller_test` (text and media) |
| Queue drag, pause, resume, DST and concurrent reorder never double-claim an occurrence | Met | `queue_allocator_test`, `slot_calendar_test`, `lateness_test`, unique index test |
| Duplicate dispatch and crash after send never blindly republish | Met | `dispatcher_test` (duplicate passes, crash after sending, superseded claims) |
| Grace window and missed-schedule rule | Met | `lateness_test` |
| Bounded media streaming; no whole file on Rails disk; buffers one chunk per thread on tmpfs | Met | chunked uploads, streamed FFmpeg uploads and downloads, ranged previews; tmpfs in `deploy/compose.yaml` |
| Interrupted uploads resume from the last stored chunk | Met | `uploads_controller_test`, browser check |
| Unvalidated uploads never served; previews use server-assigned types | Met | `media_assets_controller_test` |
| Passwords salted and slow-hashed, rehashed on login, non-hash digests rejected | Met with the documented bcrypt fallback (Rails 8.1 lacks the Argon2id option) | `user_test`, schema tests |
| Credentials unreadable without keys and surviving full key rotation | Met | `key_rotation_test`, `reencrypt_credentials_job_test` |
| Concurrent refresh makes one provider call; crash after rotation leads to reconnect | Met | `credential_refresh_test` |
| Existing PostgreSQL reused without changes | Met by configuration (`database_host`); the default deployment now bundles PostgreSQL, as requested | — |
| Workspace separation, expired media links, OAuth rotation, plugin disable | Met | controller tests (other workspaces), `media_fetches_controller_test`, `x_test` (rotating refresh tokens), `settings/plugins_controller_test` |
| Migration, rollback-compatible deployment and backup restore documented and exercised | Met for migration and backup restore (`bin/deploy-smoke`); rollback is documented in sheet 02 but not exercised | `bin/deploy-smoke` |

## Sheet 05 (UI scenarios)

| # | Scenario | Status |
|---|---|---|
| 1 | Shared post scheduled to three accounts at three times | Met (`posts_controller_test`) |
| 2 | Override one account's text; shared edits keep it | Met (`post_target_test`) |
| 3 | Move a queued target by keyboard, with changed dates before saving | Met (queue moves preview with Move up/down) |
| 4 | Pause one account; others continue | Met (`dispatcher_test`, `channel_queues_controller_test`) |
| 5 | Resolve an uncertain response without a blind retry | Met (publication_unconfirmed, reconciliation) |
| 6 | Composer and schedule at 200% zoom, keyboard only | Met (browser check: no horizontal overflow, Schedule reachable by Tab) |
| 7 | Disconnected or unsupported plugin states keep drafts | Met (blocked reasons; Settings → Plugins) |
| 8 | Phone layout | Met (browser check at 390 px across all main pages) |
| 9 | Interrupt a large upload and resume | Met |
| 10 | Missed fixed-time target with reason and actions | Met (`lateness_test`, status language) |
| 11 | Instagram, TikTok, YouTube explain the media requirement | Met ("Needs a photo or video") |
| 12 | Change only the X copy (text and image); others keep shared content and slots | Met (`post_targets_controller_test`) |
| 13 | Orders attributed by code and split by clicks, with Unattributed and the method explanation | Met (`attribution_test`, Insights); the explanation is inline text rather than a drawer |
| 14 | Unreported metrics shown as such, not zero | Met ("not reported" in Post performance) |

## Not yet built

- Composer "Track clicks" toggle and account profile links (tracked links are on for approved destinations).
- Calendar drag-to-reschedule (rescheduling is done from the post).
- Relay pull-mode long-polling (polls return immediately).
- Bluesky video and atproto OAuth (app passwords work); TikTok photo posts.
- Media garbage collection and per-workspace storage use on an owner dashboard.
- Jinxxy endpoint paths and webhook signature scheme need confirming against the API reference (sheet 02-8 marks them "confirm").
- A CI job for `bin/deploy-smoke` (it needs access to the private FFMPEG_container repository).
