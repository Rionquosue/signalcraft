# Classes

Index of the classes and modules in `app/`, `web/`, `lib/` and `plugins/`, by folder,
with the first sentence of the comment above each. Error classes declared on
one line and namespace-only modules are left out. Update this file when a class
is added, renamed or removed.

## `app/controllers/`

| Class or module | File | Purpose |
|---|---|---|
| `AccountsController` | `app/controllers/accounts_controller.rb` | The Accounts page (design specifications/05, Plugin-driven UI): connected accounts with their status, and Connect for each provider enabled in the workspace. |
| `ApplicationController` | `app/controllers/application_controller.rb` | Rails base class. |
| `CalendarController` | `app/controllers/calendar_controller.rb` | Calendar (design specifications/05): a month of scheduled and published targets, with a detailed list for the selected day in the display timezone. |
| `ChannelQueuesController` | `app/controllers/channel_queues_controller.rb` | Queue slots, pause and resume for one account (design specifications/05, Scheduling and timezone interaction). |
| `CustomersController` | `app/controllers/customers_controller.rb` | Accounts → Customers (design specifications/11-12): buyers from the workspace's stores, searchable by email, name, username or response. |
| `DashboardController` | `app/controllers/dashboard_controller.rb` | The Queue landing page (design specifications/05, Queue view; 06, The publishing desk): one column per account showing its publication targets, not shared posts, or one chronological list. |
| `DraftsController` | `app/controllers/drafts_controller.rb` | Drafts (design specifications/05): shared posts with targets that are not scheduled yet, last edited first, with each target's readiness. |
| `HealthController` | `app/controllers/health_controller.rb` | /health/live: the process is up. |
| `HistoryController` | `app/controllers/history_controller.rb` | History (design specifications/05, Navigation): published, failed, cancelled and uncertain targets, newest first, with their attempts. |
| `InsightsController` | `app/controllers/insights_controller.rb` | Insights (design specifications/05 and 09). |
| `IntegrationsController` | `app/controllers/integrations_controller.rb` | Connecting accounts through an addon (design specifications/04, OAuth, webhooks and lifecycle). |
| `InvitationsController` | `app/controllers/invitations_controller.rb` | Accepting an invitation (design specifications/11-6). |
| `MediaAssetsController` | `app/controllers/media_assets_controller.rb` | The Media page and validated media previews (design specifications/02, Validation, previews and processing; 05, Media upload). |
| `MediaFetchesController` | `app/controllers/media_fetches_controller.rb` | Provider fetches of signed media URLs (design specifications/02, Signed provider fetches). |
| `PostTargetsController` | `app/controllers/post_targets_controller.rb` | Per-platform actions on one target: its own content (design specifications/05, Editing a queued post for one platform) and its schedule, which is a separate action from content edits. |
| `PostsController` | `app/controllers/posts_controller.rb` | The composer (design specifications/05, Composer and independent publishing times): one shared draft, one target per selected account, each with its own mode and time. |
| `PreferencesController` | `app/controllers/preferences_controller.rb` | Display preferences (design specifications/11-6): each person's display timezone and time format, used wherever times are shown. |
| `ProfileLinksController` | `app/controllers/profile_links_controller.rb` | Profile links on the Accounts page (design specifications/11-1): add one for a store product or approved site, or remove it. |
| `QueueMovesController` | `app/controllers/queue_moves_controller.rb` | Move up / Move down for queued targets, and dropping a dragged card before another one (11-3). |
| `RedirectsController` | `app/controllers/redirects_controller.rb` | GET /r/{code} (design specifications/09, Redirect): logs the click and redirects to the link's destination. |
| `RelayMediaController` | `app/controllers/relay_media_controller.rb` | Media a relay fetches for one delivery (design specifications/10). |
| `RelayPullController` | `app/controllers/relay_pull_controller.rb` | Relay pull mode: endpoints Rails provides to a relay that cannot accept connections (design specifications/10, Pull mode), under /integrations/{plugin_id}/relay/v1. |
| `SearchController` | `app/controllers/search_controller.rb` | /search?q=… (design specifications/11-7): grouped results for the current workspace only. |
| `SessionsController` | `app/controllers/sessions_controller.rb` | Signing in and out with e-mail and password (design specifications/02, User login passwords). |
| `StoresController` | `app/controllers/stores_controller.rb` | Accounts → Stores (design specifications/05; 04, Commerce addon contract; 09): connecting itch.io and Jinxxy, fee settings, importing on demand. |
| `UploadsController` | `app/controllers/uploads_controller.rb` | Chunked uploads (design specifications/02, Chunked upload protocol). |

## `app/controllers/concerns/`

| Class or module | File | Purpose |
|---|---|---|
| `Authentication` | `app/controllers/concerns/authentication.rb` | Cookie-based sign-in. |
| `MediaSelection` | `app/controllers/concerns/media_selection.rb` | Reads a media picker's fields, media[ASSET_ID][selected\|position\|alt_text], into [{ media_asset:, alt_text: }] in the chosen order (design specifications/05, Composer). |
| `MediaStreaming` | `app/controllers/concerns/media_streaming.rb` | Sends a validated asset with byte ranges and the safety headers of design specifications/02 (Validation, previews and processing): verified Content-Type, nosniff, sandbox CSP and inline only for allowlisted types. |
| `OwnerSettings` | `app/controllers/concerns/owner_settings.rb` | Workspace settings (design specifications/11-6): finds the workspace and refuses members without the Workspace settings permission. |
| `WorkspaceAccess` | `app/controllers/concerns/workspace_access.rb` | Resolves active workspaces and applies the signed-in user's effective account and workspace permissions to controller queries. |

## `app/controllers/settings/`

| Class or module | File | Purpose |
|---|---|---|
| `Settings::AccessGroupsController` | `app/controllers/settings/access_groups_controller.rb` | Creates, edits, copies and deletes permission groups within the actor's delegation scope, and restores the default groups. |
| `Settings::InvitationsController` | `app/controllers/settings/invitations_controller.rb` | Invitations (design specifications/11-6). |
| `Settings::LinkDomainsController` | `app/controllers/settings/link_domains_controller.rb` | Settings → Tracked links (design specifications/09): the domains, besides store products, that tracked links may point at. |
| `Settings::MembersController` | `app/controllers/settings/members_controller.rb` | User management lists members and invitations and assigns workspace groups. |
| `Settings::PluginsController` | `app/controllers/settings/plugins_controller.rb` | Settings → Plugins (design specifications/05, Plugin-driven UI; 04, lifecycle): needs the Plugins permission. |
| `Settings::WorkspacesController` | `app/controllers/settings/workspaces_controller.rb` | Settings → Workspace (design specifications/11-6): name, default timezone, reporting currency and attribution settings (09). |

## `app/jobs/`

| Class or module | File | Purpose |
|---|---|---|
| `ApplicationJob` | `app/jobs/application_job.rb` | Rails base class. |
| `DispatchJob` | `app/jobs/dispatch_job.rb` | Recurring dispatcher pass (config/recurring.yml). |
| `FingerprintJob` | `app/jobs/fingerprint_job.rb` | Recurring fingerprint pass (config/recurring.yml): indexes confirmed publications for repost review, then a small batch of visual fingerprints through the local fingerprint service. |
| `InsightsJob` | `app/jobs/insights_job.rb` | Nightly Insights work (config/recurring.yml; design specifications/09): ECB reference rates, then attribution for the last window plus a day. |
| `MediaCleanupJob` | `app/jobs/media_cleanup_job.rb` | Daily cleanup (config/recurring.yml): unused media index entries (design specifications/11-5), signed provider-fetch URLs a week after they expired (08, retention), raw link clicks after the retention period and visitor-digest secrets after 48 hours (09, Privacy). |
| `MediaLibraryScanJob` | `app/jobs/media_library_scan_job.rb` | Runs the media library scan (design specifications/02, Library scan; config/recurring.yml), then asks for thumbnails that were never made. |
| `MediaProcessingJob` | `app/jobs/media_processing_job.rb` | Recurring media pass (config/recurring.yml): advances due FFmpeg processing requests, deletes finished remote jobs and removes abandoned uploads. |
| `MetricsPollingJob` | `app/jobs/metrics_polling_job.rb` | Recurring metrics pass (config/recurring.yml; design specifications/09, Polling schedule). |
| `PublishAttemptJob` | `app/jobs/publish_attempt_job.rb` | Sends one claimed attempt. |
| `ReconcileAttemptJob` | `app/jobs/reconcile_attempt_job.rb` | Asks the addon about a submitted attempt under a poll claim. |
| `ReencryptCredentialsJob` | `app/jobs/reencrypt_credentials_job.rb` | Runs Accounts::Reencryption after a key rotation (design specifications/02, Key rotation); returns the number of rows re-encrypted. |
| `StoreImportJob` | `app/jobs/store_import_job.rb` | Recurring store import (config/recurring.yml; design specifications/09). |

## `app/models/`

| Class or module | File | Purpose |
|---|---|---|
| `ApplicationRecord` | `app/models/application_record.rb` | Active Record model (design specifications/08). |
| `AccessGroup` | `app/models/access_group.rb` | A workspace's permission group: a name and its allow rules (design specifications/11-6). |
| `AccessGroupAssignment` | `app/models/access_group_assignment.rb` | Associates workspace memberships with their groups. |
| `ApprovedLinkDomain` | `app/models/approved_link_domain.rb` | A non-store destination an owner allows tracked links to point at (design specifications/09, Tracked links). |
| `AttributionAllocation` | `app/models/attribution_allocation.rb` | Active Record model (design specifications/08). |
| `AttributionCode` | `app/models/attribution_code.rb` | A store code linked to one social account, for exact attribution (02-8; 09). |
| `AuditEvent` | `app/models/audit_event.rb` | Append-only audit log (design specifications/08). |
| `ChannelQueue` | `app/models/channel_queue.rb` | One account's posting queue (design specifications/02, Scheduling semantics). |
| `CostEntry` | `app/models/cost_entry.rb` | A manual monthly cost for an account, a platform or the whole workspace (09). |
| `CredentialRefreshLease` | `app/models/credential_refresh_lease.rb` | Who is refreshing an account's credentials, and until when (design specifications/02, Credential refresh). |
| `Current` | `app/models/current.rb` | Active Record model (design specifications/08). |
| `FxRate` | `app/models/fx_rate.rb` | Daily reference rates, units of currency per 1 EUR (design specifications/09). |
| `IntegrationToken` | `app/models/integration_token.rb` | A Rails-issued token a pull-mode relay presents (design specifications/10, Authentication). |
| `Invitation` | `app/models/invitation.rb` | Active Record model (design specifications/08). |
| `LinkClick` | `app/models/link_click.rb` | One redirect through a tracked link (design specifications/09, Click logging). |
| `LoginThrottle` | `app/models/login_throttle.rb` | Failed-login counters shared by every web process (design specifications/02, Security and operations). |
| `MediaAsset` | `app/models/media_asset.rb` | One workspace's index entry for a file in the media library, original or modified version (design specifications/02, Media library; 07 for protection). |
| `MediaFingerprint` | `app/models/media_fingerprint.rb` | A workspace file's visual fingerprint and the files it resembles, for repost review. |
| `MediaAssetTarget` | `app/models/media_asset_target.rb` | A platform (addon ID) a modified version was made for (design specifications/02, Index of modified versions; 08, media_asset_targets). |
| `MediaChunk` | `app/models/media_chunk.rb` | Active Record model (design specifications/08). |
| `Membership` | `app/models/membership.rb` | Active Record model (design specifications/08). |
| `OauthState` | `app/models/oauth_state.rb` | A pending OAuth sign-in (design specifications/04, OAuth, webhooks and lifecycle): single-use, bound to the browser session and user that started it, and valid for 10 minutes. |
| `OutboxEvent` | `app/models/outbox_event.rb` | Durable dispatch intent written in the same transaction as the change it announces (design specifications/02, Publishing state and delivery). |
| `Plugin` | `app/models/plugin.rb` | One installed addon, synced from the plugins directory (SignalCraft::Plugins::Registry, PluginRegistrySync). |
| `PluginAppRegistration` | `app/models/plugin_app_registration.rb` | The provider app a connection signs in through (design specifications/08): operator-configured for most providers, stored per instance for Mastodon. |
| `PluginCheckpoint` | `app/models/plugin_checkpoint.rb` | Encrypted addon state for resuming one publish attempt or one remote media handle (design specifications/04, Checkpoint and state versioning). |
| `Post` | `app/models/post.rb` | The shared draft; archiving hides a settled post from Drafts and its cancellations from History. |
| `PostMedia` | `app/models/post_media.rb` | Active Record model (design specifications/08). |
| `PostMetricPoll` | `app/models/post_metric_poll.rb` | Active Record model (design specifications/08). |
| `PostMetricSnapshot` | `app/models/post_metric_snapshot.rb` | Active Record model (design specifications/08). |
| `PostTarget` | `app/models/post_target.rb` | One scheduled publication of a post to one account. |
| `PostTarget::NotEditable` | `app/models/post_target.rb` | Active Record model (design specifications/08). |
| `PostTargetMedia` | `app/models/post_target_media.rb` | Active Record model (design specifications/08). |
| `ProcessHeartbeat` | `app/models/process_heartbeat.rb` | Active Record model (design specifications/08). |
| `ProcessingRequest` | `app/models/processing_request.rb` | One FFmpeg service job for a media asset (design specifications/08, processing_requests; 03 for the remote contract). |
| `ProviderRequestWindow` | `app/models/provider_request_window.rb` | Requests counted against one rate-limit rule of an addon's config, per scope and window (ProviderRateLimit). |
| `ProviderThrottle` | `app/models/provider_throttle.rb` | A rate limit an addon reported, persisted at the scope it applies to (design specifications/04, Independent schedules and provider limits): one account, the whole provider, or this deployment's API client (provider_app, keyed by plugin_app_registration id). |
| `ProviderUsage` | `app/models/provider_usage.rb` | Paid-API spending per addon per calendar month (design specifications/08, provider_usage), in micro-dollars. |
| `PublishAttempt` | `app/models/publish_attempt.rb` | One claim and send. |
| `PublishedFingerprint` | `app/models/published_fingerprint.rb` | Text, link and media hashes of a publication, searched for earlier posts of the same content. |
| `PublishIntent` | `app/models/publish_intent.rb` | Owns the idempotency key for one decision to publish a target revision (design specifications/08, Delivery). |
| `QueueEntry` | `app/models/queue_entry.rb` | Active Record model (design specifications/08). |
| `QueueSlot` | `app/models/queue_slot.rb` | Active Record model (design specifications/08). |
| `RelayDelivery` | `app/models/relay_delivery.rb` | One request to post one target to one relay destination (design specifications/10, Data in Rails). |
| `RelayMediaGrant` | `app/models/relay_media_grant.rb` | A single-delivery media URL for a relay (design specifications/10, POST /deliveries: fetch_url). |
| `RemoteMediaHandle` | `app/models/remote_media_handle.rb` | A provider's reference to media uploaded for one account (design specifications/04, Remote media handles): reused until it expires, reuploaded after. |
| `Session` | `app/models/session.rb` | A signed-in browser. |
| `SignedMediaUrl` | `app/models/signed_media_url.rb` | A temporary public URL for one validated asset, issued only when PUBLIC_MEDIA_BASE_URL is set, so a provider can fetch the media (design specifications/02, Signed provider fetches; 08 signed_media_urls). |
| `Customer` | `app/models/customer.rb` | A buyer from the workspace's stores (design specifications/11-12), matched across stores by email. |
| `SocialAccount` | `app/models/social_account.rb` | A connected social account. |
| `StoreAccount` | `app/models/store_account.rb` | A connected storefront (design specifications/04, Commerce addon contract; 09). |
| `StoreCustomer` | `app/models/store_customer.rb` | A customer's identity at one store (design specifications/11-12): the store's customer ID and their encrypted username there. |
| `StoreOrder` | `app/models/store_order.rb` | An imported order, with its buyer and their checkout answers (04; 09, Orders and profit; 11-12). |
| `StoreOrderItem` | `app/models/store_order_item.rb` | Active Record model (design specifications/08). |
| `StoreProduct` | `app/models/store_product.rb` | Active Record model (design specifications/08). |
| `TrackedLink` | `app/models/tracked_link.rb` | A short link the host issues so clicks can be counted (design specifications/09, Tracked links): one per post target and destination, or one per account and destination for a profile link. |
| `UploadSession` | `app/models/upload_session.rb` | Active Record model (design specifications/08). |
| `User` | `app/models/user.rb` | Active Record model (design specifications/08). |
| `VisitorDigestSecret` | `app/models/visitor_digest_secret.rb` | The day's random secret for visitor digests (design specifications/09, Privacy). |
| `Workspace` | `app/models/workspace.rb` | Active Record model (design specifications/08). |
| `WorkspacePlugin` | `app/models/workspace_plugin.rb` | A workspace's enablement and settings for one installed addon. |
| `WorkspacePlugin::InvalidSettings` | `app/models/workspace_plugin.rb` | Active Record model (design specifications/08). |

## `app/models/concerns/`

| Class or module | File | Purpose |
|---|---|---|
| `DigestedToken` | `app/models/concerns/digested_token.rb` | Random lookup tokens of which only the SHA-256 digest is stored (design specifications/02, Lookup tokens). |

## `app/services/`

| Class or module | File | Purpose |
|---|---|---|
| `AddonEndpoints` | `app/services/addon_endpoints.rb` | Where an addon sends its requests (design specifications/04, Manifest and discovery: approved API hosts). |
| `AddonEndpoints::Access` | `app/services/addon_endpoints.rb` | `endpoint(name)` for the contexts handed to addons. |
| `Composer` | `app/services/composer.rb` | The composer's schedule table: one row per target with its mode and time (design specifications/05, Composer and independent publishing times). |
| `Customers::Directory` | `app/services/customers/directory.rb` | The Customers page's list (design specifications/11-12): a workspace's customers, newest first, searched by email, name, store username or response. |
| `Customers::Export` | `app/services/customers/export.rb` | Export customers (design specifications/11-12): a CSV of email, name, usernames, latest responses, first and last order, and order count. |
| `Customers::Forget` | `app/services/customers/forget.rb` | Forget customer (design specifications/11-12): deletes the customer and their store identities, and clears the responses and license keys on their orders, in one transaction. |
| `Media` | `app/services/media.rb` | Media validation and variants through the FFmpeg service (design specifications/02, Media library and Validation, previews and processing; 03). |
| `PluginRegistrySync` | `app/services/plugin_registry_sync.rb` | Records the addons found in the plugins directory in the `plugins` table (design specifications/04, Manifest and discovery; 08, plugins). |
| `ProviderRateLimit` | `app/services/provider_rate_limit.rb` | Keeps addons under their providers' rate limits before a request is sent, from the rate_limits in each addon's config (sliding window per account or provider app). |
| `Search` | `app/services/search.rb` | Top-bar search (design specifications/11-7): posts, media, accounts and store products of one workspace, matched case-insensitively anywhere in the field (and accent-insensitively where the unaccent extension is installed). |

## `app/services/access/`

| Class or module | File | Purpose |
|---|---|---|
| `Access::DefaultGroups` | `app/services/access/default_groups.rb` | Permission groups every workspace starts with. |
| `Access::WorkspacePolicy` | `app/services/access/workspace_policy.rb` | One member's permissions in a workspace: the permission registry, grant resolution and the records they may see. |

## `app/services/accounts/`

| Class or module | File | Purpose |
|---|---|---|
| `Accounts::AuthContext` | `app/services/accounts/auth_context.rb` | Context handed to an addon while connecting or refreshing an account (design specifications/04, Context services). |
| `Accounts::Connection` | `app/services/accounts/connection.rb` | Connecting, reconnecting and disconnecting social accounts (design specifications/04, OAuth, webhooks and lifecycle; 02, Credential storage). |
| `Accounts::CredentialRefresh` | `app/services/accounts/credential_refresh.rb` | Refreshes an account's credentials under a lease, never holding a database lock across HTTP (design specifications/02, Credential refresh; 04, Credential refresh): 1. |
| `Accounts::Reencryption` | `app/services/accounts/reencryption.rb` | Re-encrypts every encrypted column with the newest primary key after a rotation (design specifications/02, Key rotation). |

## `app/services/insights/`

| Class or module | File | Purpose |
|---|---|---|
| `Insights::Attribution` | `app/services/insights/attribution.rb` | Attribution model version 1 (design specifications/09, Attribution model), per order line: 1. |
| `Insights::Conversions` | `app/services/insights/conversions.rb` | Conversion rates per account for members with View conversions: whole percentages, shown only above minimum click and order counts. |
| `Insights::Fx` | `app/services/insights/fx.rb` | Currency conversion through EUR with the European Central Bank's daily reference rates (design specifications/09, Orders and profit). |
| `Insights::Revenue` | `app/services/insights/revenue.rb` | Revenue by source (design specifications/09, Comparison and guidance): per platform and per account over a period, posts, human clicks, attributed orders and net revenue in the reporting currency, costs (paid API usage and manual entries), estimated profit and profit per post. |

## `app/services/links/`

| Class or module | File | Purpose |
|---|---|---|
| `Links::Clicks` | `app/services/links/clicks.rb` | Records one click and classifies it (design specifications/09, Click logging and bot filtering): known preview agents, requests that do not accept HTML, and bursts of distinct visitors right after publishing are bots. |
| `Links::ProfileLinks` | `app/services/links/profile_links.rb` | Per-account profile links for platforms whose captions aren't clickable (design specifications/09, Profile links; 11-1): one tracked link per account and destination, shown on the Accounts page and in the composer. |
| `Links::Tracker` | `app/services/links/tracker.rb` | Replaces trackable URLs in a target's text with that target's own short links (design specifications/09, Tracked links), when the snapshot is taken. |

## `app/services/media/`

| Class or module | File | Purpose |
|---|---|---|
| `Media::Browser` | `app/services/media/browser.rb` | What the Media page shows (design specifications/11-4): one workspace's originals with their modified versions, the platforms each version was made for, the library folders, filters and where each file is used. |
| `Media::Chunks` | `app/services/media/chunks.rb` | Reads the PostgreSQL chunks of an upload in progress, one chunk in memory at a time (design specifications/02, Chunked upload protocol). |
| `Media::GarbageCollector` | `app/services/media/garbage_collector.rb` | Removes media index entries nothing uses any more (design specifications/ 08, Retention; 11-5): marks unreferenced entries older than GRACE, clears the mark when something uses them again, and deletes entries still unreferenced GRACE after marking: a modified version's entry is deleted (and its file once no workspace indexes it); an original's entry is expired instead, so the library scan doesn't bring it back. |
| `Media::Library` | `app/services/media/library.rb` | The pooled media library (design specifications/02, Media library): every original and modified version is a plain file under MEDIA_LIBRARY_PATH, with a readable name. |
| `Media::LibraryFiles` | `app/services/media/library_files.rb` | File operations for the pooled library keep paths and attached asset IDs in sync. |
| `Media::LibraryScan` | `app/services/media/library_scan.rb` | Scans the media library and every subfolder (design specifications/02, Library scan): imports new files as originals into every workspace's index, indexes files named like modified versions against their source, marks indexed files that are gone as missing, and follows moved files by their checksum. |
| `Media::Preview` | `app/services/media/preview.rb` | Serving validated media back to browsers (design specifications/02, Validation, previews and processing): byte ranges are read from the asset's file in the media library, and each 206 response is capped so a thread is not held for a whole file. |
| `Media::Probe` | `app/services/media/probe.rb` | Turns the FFmpeg service's sanitized `metadata` result into the asset's verified content type, media kind and stored probe data. |
| `Media::Processor` | `app/services/media/processor.rb` | Advances due processing requests through the FFmpeg service (design specifications/02, Validation, previews and processing; 03, Client recovery; 08, processing_requests): pending/submitting -> submitted -> downloading -> completed A request is claimed by moving its `next_attempt_at` a lease ahead under SKIP LOCKED. |
| `Media::RemoteCleanup` | `app/services/media/remote_cleanup.rb` | Deletes remote jobs whose result is committed or abandoned, so orphaned outputs do not occupy processor capacity (design specifications/02, Validation, previews and processing; 03, Client recovery). |
| `Media::Uploads` | `app/services/media/uploads.rb` | Browser-side chunked uploads (design specifications/02, Chunked upload protocol). |
| `Media::Uploads::Error` | `app/services/media/uploads.rb` | A refused upload request, with the HTTP status to answer with. |

## `app/services/metrics/`

| Class or module | File | Purpose |
|---|---|---|
| `Metrics::Context` | `app/services/metrics/context.rb` | Account-level context for fetch_metrics (04, Context services). |
| `Metrics::Poller` | `app/services/metrics/poller.rb` | Fetches metrics for published targets that are due (design specifications/09, Polling schedule): up to 100 posts per account per call, one snapshot row per reported metric, the poll's cost recorded and counted against a paid provider's budget. |
| `Metrics::Schedule` | `app/services/metrics/schedule.rb` | When a published post's metrics are fetched (design specifications/09, Polling schedule): fixed ages after publishing, then never again, and never past the addon's metrics_max_age_days. |

## `app/services/publishing/`

| Class or module | File | Purpose |
|---|---|---|
| `Publishing::Addons` | `app/services/publishing/addons.rb` | Finds the social publisher for an installed addon. |
| `Publishing::Budget` | `app/services/publishing/budget.rb` | Paid-API budgets per addon and calendar month (design specifications/02, Retries and rate limits; 08, provider_usage). |
| `Publishing::Claimer` | `app/services/publishing/claimer.rb` | Claims due targets for publishing (design specifications/08, Key transactions: Claim a due target; 02, Publishing state and delivery). |
| `Publishing::Context` | `app/services/publishing/context.rb` | Per-invocation context handed to an addon (design specifications/04, Context services). |
| `Publishing::Context::Checkpoints` | `app/services/publishing/context.rb` | Checkpoints for one publish attempt, encrypted at rest. |
| `Publishing::Dispatcher` | `app/services/publishing/dispatcher.rb` | One dispatcher pass, run every DISPATCH_INTERVAL_SECONDS by DispatchJob (design specifications/02, Lateness and missed schedules and Publishing state and delivery). |
| `Publishing::Executor` | `app/services/publishing/executor.rb` | Sends one claimed attempt through its addon and records the outcome (design specifications/02, Publishing state and delivery; 04, Result mapping to target state and Normalized errors). |
| `Publishing::MediaPreparation` | `app/services/publishing/media_preparation.rb` | Prepares a claimed attempt's media before anything is sent (design specifications/04, Remote media handles and "The host calls prepare_media for each asset before publish"; 02, Validation, previews and processing; 07 for protected images). |
| `Publishing::Readiness` | `app/services/publishing/readiness.rb` | Rechecked at claim time and again just before sending: account connection, addon availability and media (design specifications/02, Publishing state and delivery; 04, Normalized errors). |
| `Publishing::Resolution` | `app/services/publishing/resolution.rb` | What a publisher can do about a publication whose outcome is unknown: check status, mark published, or mark not published and optionally publish again after a duplicate-risk confirmation (design specifications/05, Status language; 02, Publishing state and delivery). |
| `Publishing::Reconciler` | `app/services/publishing/reconciler.rb` | Asks the addon what happened to a submitted attempt: after a pending result, an unknown outcome or a stale publishing lease (design specifications/04, Result mapping to target state). |
| `Publishing::RelayPull` | `app/services/publishing/relay_pull.rb` | Relay pull mode (design specifications/10, Pull mode): what a relay that cannot accept connections may do with its link's Rails-issued token. |
| `Publishing::RelayPull::Refused` | `app/services/publishing/relay_pull.rb` | A request the protocol refuses; `status` and `code` are what the relay is told. |
| `Publishing::RepostReview` | `app/services/publishing/repost_review.rb` | Finds earlier confirmed publications of the same text, links or media on an account, and the approval to publish again. |
| `Publishing::Results` | `app/services/publishing/results.rb` | Writes publishing outcomes (design specifications/04, Result mapping to target state; 08, Record a provider result). |
| `Publishing::Snapshot` | `app/services/publishing/snapshot.rb` | The immutable TargetSnapshot recorded on each publish attempt before any network activity (design specifications/04, Social addon DTO definitions). |
| `Publishing::VideoCrop` | `app/services/publishing/video_crop.rb` | One fixed frame, stored per attached video and publishing destination. |
| `Publishing::TargetOptions` | `app/services/publishing/target_options.rb` | Per-post platform options an addon declares in its manifest's `target_options` (design specifications/11-2): validated before they are stored on a target, and merged over the workspace's addon settings when the post is sent, so addons read them through `context.settings`. |

## `app/services/scheduling/`

| Class or module | File | Purpose |
|---|---|---|
| `Scheduling::Lateness` | `app/services/scheduling/lateness.rb` | The missed-schedule rule (design specifications/02, Lateness and missed schedules). |
| `Scheduling::QueueAllocator` | `app/services/scheduling/queue_allocator.rb` | Assigns a queue's waiting entries to its next slot occurrences, in rank order (design specifications/02, Scheduling semantics; 08, Reorder a queue). |
| `Scheduling::QueueAllocator::StaleQueue` | `app/services/scheduling/queue_allocator.rb` | The queue changed since the owner last saw it. |
| `Scheduling::SlotCalendar` | `app/services/scheduling/slot_calendar.rb` | Concrete occurrences of a queue's recurring slots, evaluated in the queue's time zone (design specifications/02, Scheduling semantics). |
| `Scheduling::WallClock` | `app/services/scheduling/wall_clock.rb` | Turns a wall-clock time in an IANA time zone into a UTC instant, following the project's daylight-saving rules (design specifications/02, Scheduling semantics; 05, Scheduling and timezone interaction): - a time that does not exist (clocks jump forward over it) is rejected, and the next valid wall time is offered; - a time that happens twice (clocks fall back) needs an explicit UTC offset, which picks one of the two instants. |
| `Scheduling::WallClock::Nonexistent` | `app/services/scheduling/wall_clock.rb` | A local time skipped by a clocks-forward change, with the next valid time. |
| `Scheduling::WallClock::Ambiguous` | `app/services/scheduling/wall_clock.rb` | A local time that happens twice (clocks move back), with both UTC offsets. |

## `app/services/stores/`

| Class or module | File | Purpose |
|---|---|---|
| `Stores::Connection` | `app/services/stores/connection.rb` | Connecting and disconnecting stores through commerce addons (04). |
| `Stores::Customers` | `app/services/stores/customers.rb` | Finds or creates the customer behind an imported order (design specifications/11-12): by email within the workspace, else by the store's customer ID. |
| `Stores::Context` | `app/services/stores/context.rb` | Context handed to a commerce addon (04, Context services): credentials decrypted for this call only, the owner's fee settings, the addon's import state and the host HTTP client. |
| `Stores::Importer` | `app/services/stores/importer.rb` | Imports a store's products (every 6 hours) and orders (every STORE_POLL_MINUTES) through its commerce addon (design specifications/04, Commerce addon contract; 09, Orders and profit). |

## `lib/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalCraft` | `lib/signal_craft.rb` | Framework-independent core of SignalCraft. |

## `lib/signal_craft/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalCraft::FfmpegClient` | `lib/signal_craft/ffmpeg_client.rb` | HTTP client for the FFmpeg service, contract 1.1 (design specifications/03). |
| `SignalCraft::FfmpegClient::Error` | `lib/signal_craft/ffmpeg_client.rb` | A synchronous failure: an HTTP error response or a network failure (status nil, code "unavailable"). |
| `SignalCraft::FfmpegClient::Multipart` | `lib/signal_craft/ffmpeg_client.rb` | A multipart/form-data body with the `request` part followed by the `file` part, read by Net::HTTP as a stream (03, Create request). |
| `SignalCraft::HttpClient` | `lib/signal_craft/http_client.rb` | The host HTTP client handed to addons as `context.http` (design specifications/02, Security and operations; 04, Context services). |
| `SignalCraft::HttpClient::Multipart` | `lib/signal_craft/http_client.rb` | A multipart/form-data body read by Net::HTTP as a stream. |
| `SignalCraft::HttpClient::Stream` | `lib/signal_craft/http_client.rb` | A raw body of known size read by Net::HTTP as a stream. |
| `SignalCraft::RelayAddon` | `lib/signal_craft/relay_addon.rb` | The shared Rails side of the relay bot protocol (design specifications/10), push mode: the worker calls the relay's HTTPS API. |
| `SignalCraft::Settings` | `lib/signal_craft/settings.rb` | Operator configuration for one deployment. |
| `SignalCraft::SocialPublisher` | `lib/signal_craft/social_publisher.rb` | Types shared between the host and social addons for publishing (design specifications/04, Social addon DTO definitions and Normalized errors and retry policy). |
| `SignalCraft::SocialPublisher::Error` | `lib/signal_craft/social_publisher.rb` | Base for every normalized addon error. |
| `SignalCraft::SocialPublisher::ValidationError` | `lib/signal_craft/social_publisher.rb` | The content can't be published as it is; nothing was sent. |
| `SignalCraft::SocialPublisher::RateLimited` | `lib/signal_craft/social_publisher.rb` | The provider asked to wait; `scope` says whether the limit is per account, provider or provider app. |
| `SignalCraft::SocialPublisher::UnknownOutcome` | `lib/signal_craft/social_publisher.rb` | The request may have reached the provider. |

## `lib/signal_craft/plugins/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalCraft::Plugins::Config` | `lib/signal_craft/plugins/config.rb` | Each addon's API settings: shipped defaults (plugins/<id>/config.defaults.yml) generated per deployment into config/plugins/<id>.yml, validated against the manifest's hosts (docs/plugins/configuration.md). |
| `SignalCraft::Plugins::Lock` | `lib/signal_craft/plugins/lock.rb` | Fingerprint of the plugins directory, written when the image is built (bin/plugin-lock) and checked at container start (bin/docker-entrypoint). |
| `SignalCraft::Plugins::Manifest` | `lib/signal_craft/plugins/manifest.rb` | A validated addon manifest (design specifications/04, Manifest and discovery). |
| `SignalCraft::Plugins::Registry` | `lib/signal_craft/plugins/registry.rb` | Discovers addons in the plugins directory (/var/www/signalcraft/plugins in a deployment). |
| `SignalCraft::Plugins::SecretBox` | `lib/signal_craft/plugins/secret_box.rb` | Encrypts credential values in addon config files: AES-256-GCM, a random salt per value, key derived from encryption_primary_keys. |

## `plugins/bluesky/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftBluesky::Addon` | `plugins/bluesky/lib/signalcraft_bluesky/addon.rb` | The Bluesky social addon (design specifications/02-5; contract in 04). |
| `SignalcraftBluesky::Client` | `plugins/bluesky/lib/signalcraft_bluesky/client.rb` | XRPC calls to the account's PDS through the host HTTP client, with provider errors mapped to the host's normalized errors (02-5, Errors). |
| `SignalcraftBluesky::Dpop` | `plugins/bluesky/lib/signalcraft_bluesky/dpop.rb` | DPoP proofs for atproto OAuth (design specifications/11-9; RFC 9449): a P-256 key per account, and an ES256-signed JWT per request naming the method and URL, the server's nonce when it asked for one, and the access token's hash on resource requests. |
| `SignalcraftBluesky::OAuth` | `plugins/bluesky/lib/signalcraft_bluesky/oauth.rb` | atproto OAuth for Bluesky (design specifications/11-9, 02-5): resolve the handle to its DID, PDS and authorization server, send a pushed authorization request with PKCE and DPoP, exchange the code for DPoP-bound tokens, and refresh them. |
| `SignalcraftBluesky::Text` | `plugins/bluesky/lib/signalcraft_bluesky/text.rb` | Post text rules (design specifications/02-5, Publishing): length in graphemes and bytes, and links as rich-text facets with UTF-8 byte offsets. |

## `plugins/discord_yagpdb/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftDiscordYagpdb::Addon` | `plugins/discord_yagpdb/lib/discord_yagpdb.rb` | Discord channels through the YAGPDB socialpub relay (design specifications/02-9): the shared relay protocol plus Discord's options. |

## `plugins/instagram/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftInstagram::Addon` | `plugins/instagram/lib/signalcraft_instagram/addon.rb` | The Instagram social addon (design specifications/02-1; contract in 04), with Instagram Login through the operator's Meta app. |
| `SignalcraftInstagram::Client` | `plugins/instagram/lib/signalcraft_instagram/client.rb` | Instagram Graph API calls through the host HTTP client, with provider errors mapped to the host's normalized errors (02-1, Errors). |

## `plugins/itch_io/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftItchIo::Addon` | `plugins/itch_io/lib/signalcraft_itch_io/addon.rb` | The itch.io commerce addon (design specifications/02-7; contract in 04). |
| `SignalcraftItchIo::Price` | `plugins/itch_io/lib/signalcraft_itch_io/price.rb` | Parses itch.io's formatted prices ("$1.00", "1,50 €", "¥500") into minor units for the purchase's currency (02-7, Price parsing). |

## `plugins/jinxxy/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftJinxxy::Addon` | `plugins/jinxxy/lib/signalcraft_jinxxy/addon.rb` | The Jinxxy commerce addon (design specifications/02-8; contract in 04), following the Creator API reference (OpenAPI 1.2.2). |

## `plugins/mastodon/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftMastodon::Addon` | `plugins/mastodon/lib/signalcraft_mastodon/addon.rb` | The Mastodon social addon (design specifications/02-6; contract in 04). |
| `SignalcraftMastodon::Client` | `plugins/mastodon/lib/signalcraft_mastodon/client.rb` | Mastodon REST calls through the host HTTP client, with provider errors mapped to the host's normalized errors (02-6, Errors). |

## `plugins/telegram_bot/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftTelegramBot::Addon` | `plugins/telegram_bot/lib/telegram_bot.rb` | Telegram chats through your own bot (design specifications/02-10): the shared relay protocol plus Telegram's options. |

## `plugins/tiktok/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftTiktok::Addon` | `plugins/tiktok/lib/signalcraft_tiktok/addon.rb` | The TikTok social addon (design specifications/02-2; contract in 04). |

## `plugins/x/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftX::Addon` | `plugins/x/lib/signalcraft_x/addon.rb` | The X social addon (design specifications/02-4; contract in 04). |
| `SignalcraftX::Client` | `plugins/x/lib/signalcraft_x/client.rb` | X API v2 calls through the host HTTP client, with provider errors mapped to the host's normalized errors (02-4, Errors). |
| `SignalcraftX::Text` | `plugins/x/lib/signalcraft_x/text.rb` | Post length as X counts it (twitter-text weighting): most scripts count 1, characters outside the light ranges (CJK, emoji) count 2, and every link counts 23, against a limit of 280. |

## `plugins/youtube/`

| Class or module | File | Purpose |
|---|---|---|
| `SignalcraftYoutube::Addon` | `plugins/youtube/lib/signalcraft_youtube/addon.rb` | The YouTube social addon (design specifications/02-3; contract in 04). |

## `web/helpers/`

| Class or module | File | Purpose |
|---|---|---|
| `AccountsHelper` | `web/helpers/accounts_helper.rb` | Account status language (design specifications/05, Status language). |
| `ApplicationHelper` | `web/helpers/application_helper.rb` | Rails base class. |
| `ComposerHelper` | `web/helpers/composer_helper.rb` | Labels for the composer (design specifications/05, Composer and independent publishing times; 06, One draft. |
| `MediaHelper` | `web/helpers/media_helper.rb` | Media status language (design specifications/05, Media upload; Empty, loading and error states). |
| `PluginsHelper` | `web/helpers/plugins_helper.rb` | Addon status language for Settings → Plugins (design specifications/04, Manifest and discovery: the owner dashboard exposes load failures). |
| `QueueHelper` | `web/helpers/queue_helper.rb` | Labels for the Queue page (design specifications/05, Queue card anatomy; 06, The publishing desk). |
| `ShellHelper` | `web/helpers/shell_helper.rb` | The app shell around every signed-in page (design specifications/05, Navigation and information architecture; 06, The publishing desk): the workspace shown in the top bar, whether "New post" is offered, and the navigation items and shared Tabler icons. |
