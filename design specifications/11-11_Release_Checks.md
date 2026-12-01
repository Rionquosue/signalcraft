# Release checks — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

The checks that still need doing before a production release: the
deployment smoke test in CI, a rehearsed rollback, and confirming Jinxxy's
API against its reference.

## Deployment smoke test in CI

- A CI job builds `signalcraft:latest` and `ffmpeg-service:latest` and runs
  `bin/deploy-smoke` on pushes to `main`, and on `dev` when `Dockerfile`,
  `deploy/`, `bin/*deploy*`, `config/` or `db/` change.
- The FFmpeg service is built from the private `FFMPEG_container`
  repository, so the job needs read access to it: a deploy key or
  fine-grained token stored as a repository secret by the owner. The job is
  skipped with a notice when the secret is absent.
- On failure the job uploads the compose logs.

## Rollback rehearsal

Sheet 02 (Rollback compatibility) requires that the previous release runs
against the migrated database.

- A script `bin/rollback-check` starts the previous release's image against a
  database migrated by the new release, runs the previous release's smoke
  steps (sign in, upload, validate), then stops it.
- Migrations that would break this follow the two-release rule (08,
  Migration rules); the check fails otherwise.
- Run before each release; in CI with the smoke test once that exists.

## Jinxxy confirmation

Sheet 02-8 marks endpoint paths, order fields and the webhook signature
scheme as "confirm". Before relying on Jinxxy in production:

- Compare each path, field and the signature header and algorithm with
  Jinxxy's API reference, and update `plugins/jinxxy` and
  `test/support/fake_jinxxy.rb` to match.
- Make one real read-only call with a test key and one signed test webhook,
  and record the result in sheet 02-8.

## Acceptance criteria

- CI runs the smoke test and goes red when an upload is no longer stored or
  validated.
- `bin/rollback-check` passes for the current release against the previous
  one.
- Sheet 02-8 has no remaining "confirm" items.

## Changes to other sheets

- 02-8: confirmed values replace the "confirm" notes.
