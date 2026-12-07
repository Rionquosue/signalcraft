# Search

## What it does

Finds posts, media, accounts and store products in the current workspace
from one box in the top bar.

## How to use it

Type in the top bar's search box (press `/` to jump to it) and press Enter.
On phones the box is at the top of the Menu. Results are grouped (Posts,
Media, Accounts, Products), newest first, up to 20 per group; type at least
2 characters.

## How it works

- Posts match on the shared text and every platform's own text; media on
  file names (including the library folder) and alt text; accounts on name
  and handle; products on name.
- Matching is case-insensitive anywhere in the field, and also
  accent-insensitive ("cafe" finds "Café") when PostgreSQL's `unaccent`
  extension is installed. SignalCraft never installs extensions itself.
- Search covers records the user can access in the selected workspace. Store products require financial reporting access.

## Code

| Part | Where |
|---|---|
| Query | `Search` (`app/services/search.rb`) |
| Page | `SearchController`, `web/views/search/show.html.erb` |
| Top bar | `web/views/ui/_topbar.html.erb`, `search_shortcut_controller.js` |

## Tests

`test/controllers/search_controller_test.rb`.

## Not built yet

Trigram indexes for very large workspaces (sheet 11-7 says to ask first,
since they need a database extension).
