# Discord and Telegram relays

## What it does

Posts to Discord and Telegram through bots you run yourself: a self-hosted
YAGPDB fork for Discord (sheet 02-9) and your own Telegram bot (sheet 02-10).
SignalCraft talks to them over the relay protocol of sheet 10.

## How to use it

- **Push mode** (the relay accepts connections): Accounts → Connect, then
  enter the relay URL, destination and token. Each destination becomes an
  account.
- **Pull mode** (the relay can't accept connections, for example a Telegram
  bot on another machine): Accounts → "Create pull link". The link token is
  shown once; give it to the relay. Destinations the relay reports become
  accounts.

## How it works

- **Push:** SignalCraft sends each delivery with an idempotency key and a
  single-use media URL (`/integrations/{plugin_id}/relay/media/{token}`,
  from `relay_media_base_url`), then polls queued deliveries. The relay's
  error shape maps to delivery states.
- **Pull** (`/integrations/{plugin_id}/relay/v1`): the relay leases due
  deliveries for 120 seconds (extendable for large uploads) and reports
  results. Results are idempotent; a different result for a finished
  delivery is refused. Leases that run out become "unknown" and are never
  handed out again, so nothing is sent twice.
- **Long-polling:** `GET deliveries?wait=25` waits up to 25 seconds when
  nothing is due and returns as soon as something is, woken by a database
  notification and rechecking every second. A newer wait for the same link
  ends the older one; beyond `relay_long_poll_max` waiters per process the
  answer is an empty list with `Retry-After: 5`. Route
  `/integrations/*/relay/v1/deliveries` to the media role, whose threads
  suit slow requests.
- Link tokens are stored only as digests.

## Code

| Part | Where |
|---|---|
| Relay base | `lib/signal_craft/relay_addon.rb` |
| Addons | `plugins/discord_yagpdb`, `plugins/telegram_bot` |
| Pull mode | `Publishing::RelayPull`, `RelayPullController` |
| Media | `RelayMediaController`, `RelayMediaGrant` |
| Models | `RelayDelivery`, `IntegrationToken` |

## Settings

`relay_long_poll_max` (default 8), `relay_media_base_url` (defaults to `public_base_url`; may be a private
address such as `http://web:3000` on a shared Docker network).

## Tests

`discord_relay_test` (push, against `test/support/fake_relay.rb`),
`telegram_pull_test` (pull).

## Not built yet

Nothing from sheet 11-8.
