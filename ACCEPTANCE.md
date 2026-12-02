# Acceptance status

Checked on 1 December 2026 against the acceptance criteria in sheet 02 and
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
| Bounded media streaming; media files written only to the media library; buffers one chunk per thread on tmpfs | Met | chunked uploads, streamed FFmpeg uploads and downloads, ranged previews, streamed provider uploads (`stream:`); tmpfs in `deploy/compose.yaml`; `bin/deploy-smoke` checks the stored file |
| Originals and modified versions are plain files with readable names; versions indexed with their platforms; the scan imports, marks missing and follows moves | Met | `library_test`, `library_scan_test`, `processor_test`, `uploads_test`, `bluesky_test` (platform index) |
| Interrupted uploads resume from the last stored chunk | Met | `uploads_controller_test`, browser check |
| Unvalidated uploads never served; previews use server-assigned types | Met | `media_assets_controller_test` |
| Passwords salted and slow-hashed, rehashed on login, non-hash digests rejected | Met with the documented bcrypt fallback (Rails 8.1 lacks the Argon2id option) | `user_test`, schema tests |
| Credentials unreadable without keys and surviving full key rotation | Met | `key_rotation_test`, `reencryption_test` |
| Concurrent refresh makes one provider call; crash after rotation leads to reconnect | Met | `credential_refresh_test` |
| Existing PostgreSQL reused without changes | Met by configuration (`database_host`); the default deployment now bundles PostgreSQL, as requested | — |
| Workspace separation, expired media links, OAuth rotation, plugin disable | Met | controller tests (other workspaces), `media_fetches_controller_test`, `x_test` (rotating refresh tokens), `settings/plugins_controller_test` |
| Migration, rollback-compatible deployment and backup restore documented and exercised | Met | `bin/deploy-smoke` (migration, backup restore), `bin/rollback-check` (previous release on the new schema, run against 4405ab3) |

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

## Sheets 11-1 to 11-11 (remaining features)

| Sheet | Status | Verified by |
|---|---|---|
| 11-1 Tracked link controls and profile links | Met | `tracked_links_test` |
| 11-2 Composer completion | Met | `posts_controller_test`, `post_targets_controller_test`, `target_options_test`, `mastodon_test`, browser check of autosave |
| 11-3 Drag and drop and queue views | Met | `dashboard_controller_test`, `channel_queues_controller_test`, `post_targets_controller_test`, browser checks (mouse and touch) |
| 11-4 Media library browser | Met | `media_assets_controller_test`, `processor_test` (thumbnails), browser check |
| 11-5 Media housekeeping | Met | `garbage_collector_test`, `uploads_test`, `processor_test`, `dashboard_controller_test` |
| 11-6 Members and workspace settings | Met; a refused request redirects with a message rather than answering 403 | `settings/members_controller_test` |
| 11-7 Search | Met; accent-insensitive only where `unaccent` is installed | `search_controller_test` |
| 11-8 Relay long-polling | Met | `telegram_pull_test` |
| 11-9 Bluesky video and atproto OAuth | Met against fake services; to verify with Bluesky | `bluesky_test` |
| 11-10 TikTok photo posts | Met against a fake API; to verify with TikTok | `tiktok_test` |
| 11-11 Release checks | Met: rollback rehearsed, CI smoke job passes, Jinxxy checked against its API reference; inferred Jinxxy points not yet checked with a real key | `bin/rollback-check`, `.github/workflows/ci.yml` |

| 11-12 Customers | Met: one customer per email across stores, matching by store ID, encrypted details, Forget keeps orders, owner-only export; search reads at most 20,000 customers per workspace | `customers_test`, `customers_controller_test`, `jinxxy_test`, `itch_io_test` |

## Open

- Jinxxy: amount units, refunded amounts, order currency and the largest list page are inferred (sheet 02-8, Verify before production); check them with a few read-only calls on a test key.
- Bluesky OAuth, Bluesky video and TikTok photo limits are verified only against fake services.
- Customers: orders imported before schema 1.7 have no buyer; the mailing-list module (11-12) is not built.
