# Bug check

Checklist for a debug pass. Go through each category, note each problem with
its file and line, and fix it to the category's resolution standard. Report
anything not fixed.

## Duplicates and idempotency (P)

- Can a post, media upload, store import or webhook be processed twice (retries, two workers, a double click, a lost response)?
- Is every provider call that may have reached the provider reconciled instead of resent?

**Resolution standard:** each action happens at most once, guarded by a claim, lock, unique constraint or idempotency key, with a test that runs it twice.

## Destructive actions and data loss (D)

- Does any action delete, overwrite or disconnect without a warning?
- Can cleanup, rotation or a stale form remove or overwrite data still in use?
- Are multi-record changes in a transaction?

**Resolution standard:** destructive actions are confirmed and say what will be lost; nothing in use is removed; partial failures leave no half-written state.

## UI (U)

- Wording and states match design specifications/05.
- Pages work at phone width, with no overflow or overlapping controls.
- Errors are shown plainly, without raw provider responses or stack traces.

**Resolution standard:** the page matches the sheet and stays calm and readable on a phone.

## Logging and audit (L)

- Are failures logged with enough context to diagnose them?
- Are credentials, tokens, secrets and buyer personal data kept out of logs, errors and `safe_message`?
- Are owner-visible events recorded where the design specifications ask for them?

**Resolution standard:** every failure is diagnosable from the logs, and no secret or personal data appears in them.

## Security (S)

- Workspace queries and mutation endpoints use the effective permission policy. Test direct IDs, explicit denies, and delegated grants.
- Credentials stored encrypted and never shown again after saving.
- CSRF protection on every form; webhooks verified by signature.
- No open redirects; tracked-link and callback destinations checked against the allowed domains.
- Addon HTTP only through `SignalCraft::HttpClient.for_addons`.
- `bundle exec brakeman` reports nothing new.

**Resolution standard:** each item holds, with a test for any fix.

---

If none of the above can be applied, append the problem below this line with its file, line and a short description.
