# TikTok photo posts — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Adds photo posts to the TikTok addon (02-2). TikTok takes photos only by
fetching them from a URL on a domain verified in the developer portal
(`PULL_FROM_URL`), so this needs a public media address.

## Requirements

- `public_media_base_url` set, and its domain (or URL prefix) verified for
  the operator's TikTok app.
- The addon setting `photo_domain_verified` (boolean, owner-set, default
  false) confirms the verification; until it is on, photo posts are blocked
  with "TikTok photo posts need this server's media address verified with
  TikTok" and a link to the setup steps.

## Behavior

- **Photos:** 1 to 35 images (verify), JPEG or WebP, up to 1080p and 20 MB
  each (02-2). Others get an adjusted copy through `media_variant` (JPEG,
  longest side 1080).
- **Post:** the content-init endpoint with media type `PHOTO`, source
  `PULL_FROM_URL`, one signed fetch URL per image (02, Signed provider
  fetches) with a lifetime long enough for TikTok to fetch them, the title
  (first line, up to 90 characters) and description, and `photo_cover_index`
  0.
- **Privacy:** the same creator-info checks and private-only rule as videos
  until the app is audited.
- **Status:** polled through the existing publish-status flow; a fetch
  failure from TikTok fails the target with its reason and is not retried
  blindly.

## Acceptance criteria

- With the setting off, a photo post is blocked with the message above; text
  and video posts are unaffected.
- With it on, a three-image post creates three signed URLs, publishes, and
  the URLs expire afterwards.
- A 4000×3000 PNG gets a 1080-pixel JPEG copy first, named per the library's
  modified-version rule.

## Verify at implementation

Photo count and size limits, the exact init endpoint and fields, how long
TikTok takes to fetch, and the domain verification process.

## Changes to other sheets

- 02-2: replaces "confirm the photo transfer method" with `PULL_FROM_URL`
  from a verified domain.
