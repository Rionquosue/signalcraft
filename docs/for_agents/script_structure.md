# Script structure

How code is laid out in SignalCraft. Folder rules are in `../filestructure.md`.

## File structure

- **Reused code goes into classes.** If two places need the same logic, it becomes a service or a `lib/signal_craft` class; don't copy it.
- **UI is separate from logic.** Everything that draws UI lives in `web/` (see `../filestructure.md`). Controllers check the request, call models or services and render. Move logic into a service when it's reused or hard to test through a request (locking, multi-step workflows, provider calls). Views format; they don't decide.
- **Services** live in `app/services/<area>/` (access, accounts, customers, insights, links, media, metrics, publishing, scheduling, stores), one class per file, named for what it does (`Publishing::Dispatcher`, `Media::Uploads`).
- **Models** enforce the database rules (validations matching constraints, `string_enum`, associations) and hold small queries. Workflows belong in services.
- **Jobs** in `app/jobs/` only schedule and call a service; the work is in the service so it can be run and tested without the queue.
- **Framework-independent code** (addon contract types, HTTP client, settings, plugin loading) lives in `lib/signal_craft/` and must load without Rails; it is tested by the plain-Ruby library tests.
- **Addons** are self-contained in `plugins/<id>/`. They depend only on `lib/signal_craft` types, never on app models or services.
- **One job per file.** A file that does two unrelated things is split.

## Names

- Consistent area prefixes: a class's module is its area (`Insights::Revenue`, `Stores::Importer`), and its file path matches (`app/services/insights/revenue.rb`).
- Human-readable names, with a short comment above each class saying what it does and which design specification sheet it implements.
- Simple, descriptive method names that say what happens (`claim`, `reconcile`, `publish`), matching the wording in the design specifications.
- Tests mirror the file they test (`app/services/media/uploads.rb` → `test/services/media/uploads_test.rb`).

## UI design rules

- **Calm.** Don't overload a page. Use the status language and wording from design specifications/05 exactly.
- Secondary detail goes in expanders (`<details>`) or a separate page, not on the main view.
- The most-used actions come first.
- **Warn before destructive actions** (deleting, disconnecting, revoking, discarding a draft): confirm, and say what will be lost.
- Every page works at phone width.

## Undo and consistency rules

- An action either completes or leaves no trace: wrap multi-record changes in a transaction.
- Destructive actions are recoverable where the design specifications say so; otherwise they are warned about as above.
- Check overlaps: two workers, two tabs or a retry must not publish, import or charge twice. Use the existing claims, locks and idempotency keys.
- Check for races that lose data (a stale form overwriting a newer save, cleanup removing media still in use).
