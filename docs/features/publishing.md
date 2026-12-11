# Publishing

## What it does

Sends each due post to its platform exactly once. When the result is
uncertain, it checks with the platform before doing anything else.

## How it works

- **Dispatch** (`DispatchJob` every `dispatch_interval_seconds`): drains the
  outbox, then claims due targets with `FOR UPDATE SKIP LOCKED`, a lease and
  a fencing token. Each claim opens (or reuses) a publish intent and records
  an attempt with a frozen snapshot of the content. This is committed before
  any HTTP call.
- **Readiness:** account connected, addon enabled, queue not paused,
  throttles clear, budget available and media ready. Anything else blocks the
  target with a reason (sheet 05 status language) instead of failing it.
- **Media preparation:** the addon may ask for an adjusted copy (made by the
  FFmpeg service and stored beside the original in the media library), then
  uploads it with `prepare_media`. Provider handles are encrypted and reused.
  Protected images are never altered: a platform that can't take them as
  they are is blocked. Waiting for media doesn't count as a retry.
- **Reposts:** the composer asks **Post again?** when locally indexed text, URLs, or media match confirmed history for the same destination account. Open the earlier publication to review it, then confirm before scheduling. A changed revision or match set requires fresh confirmation. The local history check uses no provider calls.
- **Approved crops:** the host resolves a destination's approved encoded video before addon media preparation. If the original changed or the approved result is missing, the publication waits for the editor to review the crop again. Normal provider conversion rules still run on the approved result.
- **Copies that still miss a limit:** each finished copy is offered to the
  addon again, so a JPEG still over a byte limit (which only shows once it's
  made) gets a smaller copy of the copy, up to three rounds. Copies record
  their size (and a video's duration), which addons use for this check and
  Bluesky sends as the aspect ratio; a copy made before that is measured from
  the request that made it.
- **A copy that can't be made:** once the FFmpeg service has failed a copy
  for this publish request, the target is blocked (`media_unavailable`)
  instead of asking for the same copy again. Rescheduling tries again.
- **Results:** published, pending (polled later), or an error. Errors that
  may have reached the provider (`UnknownOutcome`) are reconciled, never
  resent. Retries happen only when nothing was sent, with backoff.
- **Checkpoints:** an addon's resumable state (for example an upload offset)
  carries to the next attempt of the same intent when the previous attempt
  sent nothing.
- **Paid APIs:** `Publishing::Budget` reserves the estimated cost under the
  month's lock before sending, commits it after, and releases it when nothing
  was sent. Without budget left the target is blocked as `budget_exhausted`.
- **Stale work:** expired leases are recovered; superseded workers write
  nothing because the fencing token no longer matches.
- **Publication unconfirmed:** when the platform can't say whether a post
  went out, nothing is resent. The card offers Check status (asks the addon
  again under a new claim, in the background), Open account (the profile on
  the platform) and Resolve… (sheet 05). Resolve asks what the person found:
  "It's on {platform}" marks it Published, with an optional link; "It isn't"
  either leaves it Failed or, after the person confirms they checked and
  accepts that it could appear twice, publishes it again under a new
  `manual_retry` intent. `Publishing::Resolution` does all three; each is
  audited.
- **Reconciling without a receipt:** when a send failed before the platform
  answered (a timeout), the checkpoint the addon saved before sending stands
  in for the receipt's, so the addon can still look the post up.

## Code

| Part | Where |
|---|---|
| Dispatch and claims | `Publishing::Dispatcher`, `Publishing::Claimer`, `DispatchJob` |
| Sending | `Publishing::Executor`, `Publishing::Context`, `PublishAttemptJob` |
| Results and reconciliation | `Publishing::Results`, `Publishing::Reconciler`, `ReconcileAttemptJob` |
| Unconfirmed publications | `Publishing::Resolution`, `PostTargetsController#check_status` / `#resolve`, `web/views/post_targets/resolve_preview.html.erb` |
| Readiness, snapshots, media | `Publishing::Readiness`, `Publishing::Snapshot`, `Publishing::MediaPreparation` |
| Budgets | `Publishing::Budget`, `ProviderUsage` |
| Models | `PublishIntent`, `PublishAttempt`, `PluginCheckpoint`, `ProviderThrottle`, `OutboxEvent` |

## Settings

`dispatch_interval_seconds`, `publish_concurrency`,
`provider_pending_timeout_seconds`; per addon, `monthly_budget_usd` and
`rate_limits` in `config/plugins/<id>.yml` (`docs/plugins/configuration.md`).

## Tests

`dispatcher_test` (duplicate passes, crash after sending, superseded claims,
retries), `resolution_test` (check status, marking published or not, publishing
again only after the duplicate-risk confirmation), `snapshot_test`, and the addon tests in `test/addons/`. `bluesky_test`
covers a copy still over the byte limit and a copy that can't be made;
`processor_test` covers the size a copy records.
