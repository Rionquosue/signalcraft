# Bluesky video and atproto OAuth — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Completes the Bluesky addon (02-5): video posts, and sign-in with atproto
OAuth where the server is publicly reachable. App passwords stay as the
fallback, and remain the only option on LAN-only servers.

## Video

- One video per post, with alt text; not combined with images.
- **Limits** (02-5; verify at implementation): about 300 MB (the processor's
  cap applies if lower) and 10 minutes. MP4 (H.264/AAC). Larger or other
  formats get an adjusted copy through `media_variant` (transcode, same
  naming rules as any modified version).
- **Upload:** through Bluesky's video service with a service-auth token for
  the account's PDS, streaming from `media.open`. The job is polled with
  `MediaResult.pending` until it is processed; the resulting blob reference
  is the handle.
- **Post:** an `app.bsky.embed.video` embed with alt text and aspect ratio.
- **Daily limits:** the video service's per-account upload limits are
  checked before uploading; when exceeded the target waits as rate limited
  until the reset time.
- Reconciliation after a lost response is unchanged (creation time and text).

## atproto OAuth

- **Client metadata** is served at
  `https://{public host}/integrations/bluesky/client-metadata.json` (public,
  cacheable), with the callback URL, scopes and DPoP-bound tokens.
- **Sign-in:** the person enters a handle; SignalCraft resolves it to the
  account's PDS and authorization server, then runs a pushed authorization
  request with PKCE and DPoP. The host's OAuth state rules (single use,
  session-bound, 10 minutes) apply.
- **Tokens:** access and refresh tokens are DPoP-bound; the DPoP private key
  is generated per account and stored encrypted with the credentials.
  Refresh follows 04's credential refresh rules.
- **Choice:** the credential form offers "Sign in with Bluesky" (OAuth) when
  `public_base_url` is reachable and tracked links are on, otherwise only the
  app-password form. Existing app-password accounts keep working;
  reconnecting may switch them to OAuth for the same account.

## Acceptance criteria

- A 2-minute MP4 publishes as a video post with alt text; a 4K MOV gets an
  adjusted MP4 copy first.
- A lost createRecord response for a video post is reconciled, not resent.
- OAuth sign-in works against the fake PDS with DPoP nonces; refresh rotates
  the tokens; a revoked grant leads to Reconnect.
- On a LAN-only configuration only the app-password form is offered.

## Verify at implementation

Video size, duration and daily limits; the video service host and
service-auth audience; OAuth scopes (`atproto`, `transition:generic`) and
client metadata fields; DPoP nonce handling.

## Changes to other sheets

- 02-5: these choices replace "OAuth preferred" with "OAuth when publicly
  reachable".
