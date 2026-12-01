# Relay long-polling — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Implements the long-poll of sheet 10 (Pull mode): `GET /deliveries` waits up
to 25 seconds when nothing is due, so a relay hears about a post within a
second instead of on its next poll.

## Behavior

- `GET /deliveries?limit=20&wait=25`: if deliveries are due, they are
  leased and returned at once (as today).
- If none are due, the request waits up to `wait` seconds (0 to 25, default
  25). It returns as soon as a delivery becomes due for the link, or an empty
  list when the time runs out.
- One waiting request per link: a second one for the same link ends the
  first with an empty list.
- At most `relay_long_poll_max` (new setting, default 8) requests wait at
  once across the process; beyond that, requests return at once with an
  empty list and `Retry-After: 5`.

## Implementation

- Rails sends `NOTIFY relay_due, '{link_id}'` in the transaction that makes a
  pull delivery due. The waiting request runs `LISTEN relay_due` on its own
  database connection with a timeout, then leases through
  `Publishing::RelayPull#lease` as today.
- Waiting requests are served by the media role, whose thread pool is sized
  for slow clients; the proxy routes `/integrations/*/relay/v1/deliveries` to
  it. Its thread count must cover `relay_long_poll_max` plus normal media
  traffic (02, Configuration and capacity).
- The database pool for that role grows by `relay_long_poll_max`.

## Acceptance criteria

- A relay waiting on an empty queue receives a delivery within 1 second of
  it becoming due.
- With nothing due, the request returns an empty list after 25 seconds.
- A second wait for the same link ends the first.
- The ninth concurrent wait returns immediately with `Retry-After`.
- The existing guarantee holds: no delivery is handed out twice.

## Changes to other sheets

- 02: media role routes and thread budget above.
- 10: the optional `wait` parameter.
- `docs/variables.md`: `relay_long_poll_max`.
