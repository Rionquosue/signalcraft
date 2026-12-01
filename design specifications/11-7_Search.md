# Search — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Adds the top-bar search of sheet 05 (Navigation): one box that finds posts,
media and accounts in the current workspace.

## Behavior

- The search box sits in the top bar; `/` focuses it. Results appear on
  `/search?q=…` (also reachable without JavaScript).
- At least 2 characters. Matching is case- and accent-insensitive on words
  anywhere in the field.
- Results are grouped, newest first, at most 20 per group with "Show more":

| Group | Searches | Shows |
|---|---|---|
| Posts | Shared text and every platform's override text | First line, state per platform, scheduled or published time |
| Media | File names and alt text | Thumbnail, file name, folder |
| Accounts | Display name and handle | Platform, connection state |
| Products | Store product names | Store, price |

- Only the current workspace is searched; nothing else is reachable through
  search.
- No results: "Nothing matches “{q}”."

## Implementation

- PostgreSQL `ILIKE` with `unaccent` where the extension is available,
  plain `ILIKE` otherwise (the database is the operator's existing server;
  extensions are not required). Each group is one query with `LIMIT 21`.
- If searching gets slow on large workspaces, a later change may add
  `pg_trgm` indexes; that needs the owner's agreement because it requires a
  database extension.

## Acceptance criteria

- Searching "tortilla" finds the post containing "Tortilla" in its X
  override only, the file `food/tortilla.png`, and nothing from another
  workspace.
- Searching "cafe" finds "Café".
- Results load in under 300 ms for a workspace with 10,000 posts on the
  reference hardware.

## Changes to other sheets

None.
