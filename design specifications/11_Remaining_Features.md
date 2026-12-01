# Remaining features — index sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Lists every feature from sheets 01 to 10 that isn't built yet on `dev`, with
one specification sheet each (11-1 to 11-12). The 11 sheets add detail and
close gaps; where they and an earlier sheet disagree, the 11 sheet is the
newer decision and names the earlier sheet's change at its end.

What is built today is described per feature in `docs/features/`.

## Sheets

| Sheet | Feature | Builds on | Schema change |
|---|---|---|---|
| [11-1](11-1_Tracked_Link_Controls_and_Profile_Links.md) | "Track clicks" toggle, store-link picker, per-account profile links | 05, 09 | `post_targets.track_links` |
| [11-2](11-2_Composer_Completion.md) | Autosave, "Use this time for all", per-post platform options, "Edit for {platform}" from cards | 04, 05 | none (uses `posts.lock_version`, `post_targets.provider_options`) |
| [11-3](11-3_Drag_and_Drop_and_Queue_Views.md) | Drag to reorder, drag to another account, calendar drag-to-reschedule, "Add to this slot", Expand, list view, account filter | 05 | none |
| [11-4](11-4_Media_Library_Browser.md) | Media page grouped by original, with versions, platforms, folders, missing files and usage | 02, 05, 08 | none |
| [11-5](11-5_Media_Housekeeping.md) | Media garbage collection, storage use, processing deadline, duplicate linking | 02, 08 | none |
| [11-6](11-6_Members_and_Workspace_Settings.md) | Members, invitations, roles, workspace settings and display preferences | 02, 05, 08 | `users.time_format` |
| [11-7](11-7_Search.md) | Search in the top bar | 05 | none |
| [11-8](11-8_Relay_Long_Polling.md) | Pull-mode long-polling | 10 | none |
| [11-9](11-9_Bluesky_Video_and_OAuth.md) | Bluesky video posts and atproto OAuth | 02-5, 04 | none |
| [11-10](11-10_TikTok_Photo_Posts.md) | TikTok photo posts | 02-2 | none |
| [11-11](11-11_Release_Checks.md) | Deployment smoke test in CI, rollback rehearsal, Jinxxy confirmation | 02, 02-8 | none |
| [11-12](11-12_Customers_and_Mailing_Lists.md) | Buyer details and checkout answers kept as customers; planned mailing-list module | 04, 08, 09, 02-7, 02-8 | `customers`, `store_customers` (schema 1.7) |

The schema changes together make schema 1.5 (sheet 08), added in one
migration with the first sheet that needs them.

## Suggested order

1. **11-2 Composer completion** and **11-1 Tracked link controls**: daily
   writing workflow; 11-1 uses the per-post options from 11-2.
2. **11-4 Media library browser** and **11-5 Media housekeeping**: the
   library holds files people now add by hand.
3. **11-3 Drag and drop** and **11-7 Search**.
4. **11-6 Members and workspace settings**: needed before a second person
   uses a workspace.
5. **11-9 Bluesky**, **11-10 TikTok** and **11-8 Relay long-polling**: each
   independent; order by which platforms you use most.
6. **11-11 Release checks**: before the first production release.

## Rules for every 11 sheet

- Follow `docs/for_agents/` (rules, script structure, bug check).
- Status language and wording come from sheet 05; new wording is listed in
  each sheet.
- Every destructive action confirms first and says what will be lost.
- Every page works at phone width and by keyboard alone.
- No new runtime dependency (gem, JavaScript package, service) without the
  owner's agreement; each sheet says when one would help.
