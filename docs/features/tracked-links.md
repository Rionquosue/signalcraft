# Tracked links

## What it does

Counts clicks from each platform, account and post. Links to approved sites
in a post are replaced with a short link of SignalCraft's own for each
platform's copy, so clicks can be told apart.

## How to use it

- **Approve sites:** Settings → Tracked links (`/settings/link_domains`,
  Tracked link domains permission). Store product pages are tracked automatically.
- **Write normally:** when a post is sent, each approved link in each
  platform's text becomes that copy's own `/r/{code}` link.
- **Insert store link** (composer, under the shared text and each
  platform's text) lists your connected stores' products; choosing one puts
  its URL at the cursor.
- **Track clicks:** each platform tab with a trackable link has a switch (on
  by default). Off keeps the original URL for that platform only.
- **Profile links** (Instagram, TikTok and other platforms whose captions
  aren't clickable): add them per account on the Accounts page, copy the
  short link into the profile or bio. The composer tab shows "Links aren't
  clickable on {platform}. Your profile link: …". Removing one stops it
  redirecting (410 Gone); its clicks are kept.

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
| Substitution | `Links::Tracker` (skips a copy with `track_links` off) |
| Profile links | `Links::ProfileLinks`, `ProfileLinksController`, `web/views/accounts/_profile_links.html.erb` |
| Composer controls | `web/views/posts/_link_controls.html.erb`, `_store_link_picker.html.erb`, `insert_link_controller.js`, `copy_controller.js` |
| Clicks | `Links::Clicks`, `RedirectsController` |
| Models | `TrackedLink`, `LinkClick`, `ApprovedLinkDomain`, `VisitorDigestSecret` |
| Settings page | `Settings::LinkDomainsController` |

## Settings

`tracked_links` (off on LAN-only deployments), `bot_user_agents`,
`bot_burst_threshold`, `click_raw_retention_days`.

## Tests

`test/controllers/tracked_links_test.rb`.

## Not built yet

Nothing from sheet 11-1 is left.
