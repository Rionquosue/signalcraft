# Tracked link controls and profile links — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Finishes tracked links (09, Tracked links; 05, Provider-specific composer
behavior). Today every approved link in a post is tracked automatically and
platforms with non-clickable captions get nothing. This sheet adds the
composer controls and the per-account profile links.

## Store-link picker

- The composer toolbar gets **Insert store link**. It opens a dialog listing
  the workspace's connected store products (name, store, price), searchable
  by name, keyboard-navigable.
- Choosing a product inserts its product URL at the cursor, in the shared
  draft or in the selected platform tab.
- With no store connected, the button is replaced by "Connect a store to
  insert product links" linking to Accounts → Stores.

## "Track clicks" toggle

- Each platform tab shows **Track clicks** (a switch) whenever its text
  contains a link to a store product or an approved site. On by default.
- The choice is per target, stored in the new column
  `post_targets.track_links boolean NOT NULL DEFAULT true`.
- When off, the snapshot keeps the original URLs for that target; no tracked
  link is created for it.
- Changing the toggle is a content edit: it creates a new revision of that
  target only (02) and never moves the target's slot.
- When `tracked_links` is off for the deployment, the switch is shown
  disabled with "Click tracking needs a public address for this server".
- The preview shows the tracked form (`https://{host}/r/…`) when on.

## Profile links

For platforms whose captions aren't clickable (`link_placement:
profile_only`, for example Instagram and TikTok).

- **Accounts page:** each such account has a **Profile links** section. The
  owner adds a destination (a store product or an approved site); SignalCraft
  creates one tracked link per account and destination
  (`tracked_links.post_target_id IS NULL`; unique per account and URL
  already in the schema) and shows it with **Copy**.
- **Composer:** the platform tab shows "Links aren't clickable on
  {platform}. Your profile link: [Copy]" with that account's profile link
  for the destination in the text, or "Add a profile link" when there is
  none.
- **Removing** a profile link confirms with "Clicks already counted are kept;
  the link stops redirecting." and sets `disabled_at`. A disabled link
  answers 410 Gone with a plain page.
- **Clicks** are credited to the account, not a post (09). Revenue by source
  counts them in the account's row.

## Data

| Change | Detail |
|---|---|
| `post_targets.track_links` | New column, default true; part of the target's content hash |
| `tracked_links` | No change; profile links use `post_target_id IS NULL` |

Migration: add the column with its default (no rewrite on PostgreSQL 11+);
a no-op when 0001 already has it.

## Code outline

- `Links::Tracker` skips a target with `track_links = false`.
- `Links::ProfileLinks` (new service) creates, lists and disables profile
  links.
- Composer: a Stimulus controller for the picker dialog; the toggle is a
  normal form field saved with the target.

## Acceptance criteria

- A store link inserted from the picker in the X tab is tracked for X only;
  turning Track clicks off for Bluesky publishes the original URL on Bluesky
  and still tracks X.
- Toggling never changes a queued target's slot or other targets' revisions.
- An Instagram account's profile link redirects with UTM tags, counts clicks
  against the account, and appears in the Instagram tab's hint.
- A disabled profile link answers 410 and keeps its click history.
- With `tracked_links` off, the switch is disabled with the explanation.

## Changes to other sheets

- 08: `post_targets.track_links` (schema 1.5).
- 04: `TargetSnapshot` text has tracked links substituted only when the
  target's `track_links` is true.
