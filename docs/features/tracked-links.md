# Tracked links

## What it does

Counts clicks from each platform, account and post. Links to approved sites
in a post are replaced with a short link of SignalCraft's own for each
platform's copy, so clicks can be told apart.

## How to use it

- **Approve sites:** Settings → Tracked links (`/settings/link_domains`,
  owners only). Store product pages are tracked automatically.
- **Write normally:** when a post is sent, each approved link in each
  platform's text becomes that copy's own `/r/{code}` link.

## How it works

- Links are substituted when the publish snapshot is taken, not while you
  edit. Platforms whose captions aren't clickable (`link_placement:
  profile_only`) keep the original link.
- The redirect adds UTM tags and `Cache-Control: no-store`.
- **Clicks** are classified as human or bot: known preview and crawler
  agents (`bot_user_agents`), non-browser requests, and bursts right after
  publishing (`bot_burst_threshold`). Visitors are counted with a digest
  under a secret that rotates daily, keeping only the referrer's host.
- **Retention:** raw clicks are deleted after `click_raw_retention_days`;
  daily totals stay. Digest secrets are deleted after 48 hours.

## Code

| Part | Where |
|---|---|
| Substitution | `Links::Tracker` |
| Clicks | `Links::Clicks`, `RedirectsController` |
| Models | `TrackedLink`, `LinkClick`, `ApprovedLinkDomain`, `VisitorDigestSecret` |
| Settings page | `Settings::LinkDomainsController` |

## Settings

`tracked_links` (off on LAN-only deployments), `bot_user_agents`,
`bot_burst_threshold`, `click_raw_retention_days`.

## Tests

`test/controllers/tracked_links_test.rb`.

## Not built yet

The composer's "Track clicks" toggle and store-link picker, and per-account
profile links for Instagram and TikTok (sheet 11-1).
