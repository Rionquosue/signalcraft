# Social platforms

Six social addons publish posts and read metrics. Each is tested end to end
against a fake version of the platform's API (`test/support/fake_*.rb`,
`test/addons/*_test.rb`). Provider rules change; each addon's sheet ends
with a "Verify at implementation" list.

## Bluesky (`plugins/bluesky`, sheet 02-5)

- **Sign-in:** handle and app password. Publishing uses short-lived session
  tokens; the app password is used only to start a new session when the
  refresh token is no longer accepted.
- **Posts:** text with link facets (byte offsets for multi-byte text) and
  grapheme-based limits; up to 4 images with alt text, resized to fit
  1,000,000 bytes and 2000 px when needed (a JPEG copy still over the byte
  limit is shrunk again in proportion to its size).
- **Safety:** after a lost response, it finds the post by its exact creation
  time and text before deciding anything. Rate limits honour the reset time.
- **Metrics:** likes, replies, reposts and quotes (Bluesky reports no views).
- **Video:** one MP4 per post (other formats get an MP4 copy), up to about
  300 MB and 10 minutes. The daily upload limits are checked first (over
  them, the post waits until the next day instead of failing); the file is
  streamed to Bluesky's video service, its job polled until processed, then
  embedded with alt text and aspect ratio.
- **atproto OAuth:** on a publicly reachable server (tracked links on),
  Accounts offers "Sign in with Bluesky": the handle is resolved to its DID,
  PDS and authorization server; a pushed authorization request with PKCE
  and DPoP sends the person to Bluesky; the code is exchanged for
  DPoP-bound tokens, refreshed the same way. Every call to the PDS then
  carries a DPoP proof (with the server's nonce when it asks). The client
  metadata is served at `/integrations/bluesky/client-metadata.json`. App
  passwords stay available ("Use an app password") and are the only option
  on LAN-only servers. Tested against a fake authorization server only:
  verify scopes and metadata with Bluesky before relying on it.

## Mastodon (`plugins/mastodon`, sheet 02-6)

- **Sign-in:** one OAuth app per server, registered on first connection;
  PKCE. Revoked on disconnect.
- **Posts:** per-server character limits, visibility and content-warning
  settings, idempotent statuses, media including servers that answer 202
  while processing.
- **Safety and metrics:** reconciliation after a lost response; favourites,
  boosts and replies.

## X (`plugins/x`, sheet 02-4)

- **Sign-in:** the operator's registered app (`credentials` in
  `config/plugins/x.yml`), PKCE with rotating refresh tokens.
- **Posts:** weighted 280-character limit, images and chunked video with
  processing polls, alt text. Images over 5 MB or of another type get a
  JPEG copy (q85, up to 4096 px), shrunk again if the copy is still over 5 MB.
  X takes video only as MP4 or MOV; other video (WebM, …) gets an MP4 copy
  (H.264/AAC, up to 1920 px on the longer side, even dimensions).
- **Cost:** paid API. Each post and metric read is priced and counted
  against `monthly_budget_usd` in `config/plugins/x.yml`; the composer shows
  the price.
- **Metrics:** read at 24 hours and 7 days only, to limit cost
  (`metrics_poll_after`).

## Instagram (`plugins/instagram`, sheet 02-1)

- **Sign-in:** Instagram Login with 60-day tokens.
- **Posts:** Instagram fetches media by URL, so it needs
  `public_media_base_url`. JPEG and MP4 copies are made as needed;
  containers (single, reel, story, carousel) are created at publish time,
  polled, then published. The daily publishing limit is respected.
- **Links:** captions aren't clickable (profile links are sheet 11-1).

## TikTok (`plugins/tiktok`, sheet 02-2)

- **Sign-in:** the operator's app, PKCE; creator info is checked before
  posting. Posts are private-only until the app passes TikTok's audit.
- **Videos:** uploaded in Content-Range chunks with progress saved in
  checkpoints, so a retry continues; a fresh upload starts if TikTok's upload
  URL expired. Publish status is polled.
- **Photos:** up to 35 JPEG or WebP photos (larger or other images get a
  1080-pixel JPEG copy). TikTok fetches them from signed URLs on the
  server's media address (`PULL_FROM_URL`), so `public_media_base_url` must
  be set and verified with TikTok; the owner then turns on "Media address
  verified with TikTok" in Settings → Plugins. Until then photo posts are
  blocked with that explanation. Title is the first line (90 characters).

## YouTube (`plugins/youtube`, sheet 02-3)

- **Sign-in:** the operator's Google project, PKCE with offline access.
- **Videos:** title from the setting or the post's first line; resumable
  uploads continue from YouTube's confirmed offset.
- **Quota:** the shared daily quota is treated as a provider-app rate limit
  until midnight Pacific time.
- **Shorts:** YouTube classifies square or vertical uploads up to three minutes as Shorts via the existing resumable upload path. Select the crop on the YouTube destination for that output. SignalCraft's mock tests cover upload bytes and original framing; YouTube's live classification is external. [YouTube Help](https://support.google.com/youtube/answer/15424877)
- **Safety:** reconciliation from the channel's uploads playlist.

## Shared behavior

Everything in [publishing.md](publishing.md) applies: exactly-once sending,
media preparation, checkpoints, rate limits and reconciliation.

- **Server errors after posting:** on Bluesky, Mastodon and X, a 5xx answer
  to the request that creates the post counts as a lost response: the post
  may exist, so it is reconciled, never resent. A 5xx before that request
  (sign-in, media upload) is retried as usual. Tests: "a server error after
  posting is reconciled, not posted twice" in `test/addons/x_test.rb`,
  `mastodon_test.rb` and `bluesky_test.rb`.
