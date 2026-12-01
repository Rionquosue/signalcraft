# Stores (itch.io and Jinxxy)

## What it does

Imports your products and orders from itch.io and Jinxxy so sales can be
matched to the posts and platforms that led to them. Buyer personal data is
discarded before anything is stored.

## How to use it

Accounts → Stores: connect a store with its API key, set fee estimates,
start an import, and (for Jinxxy) manage attribution codes. Import problems are listed with the store.

## How it works

- `StoreImportJob` imports products every 6 hours and orders every
  `store_poll_minutes`. Orders are deduplicated, refunds update the order,
  and estimated fees are marked as estimates.
- Links to a store's product pages are tracked and tied to the product.
- **itch.io** (`plugins/itch_io`, 02-7): warns about unscoped personal keys;
  games become products; purchases are read per game from an hour before the
  newest one seen; prices parsed per currency; buyer data dropped.
- **Jinxxy** (`plugins/jinxxy`, 02-8, Creator API 1.2.2): polled every 15
  minutes (Jinxxy has no webhooks). Order details are fetched only for new
  or changed orders, at most 25 per import, stopping early near the 120
  requests a minute limit; codes used come from the order's discount items;
  customer, license and checkout data dropped; discount codes can be linked
  to a social account for attribution.
- **Webhooks** (`/integrations/{plugin_id}/webhooks/{token}`): URL and
  signing secret are issued per store and shown once; tokens are stored as
  digests; rotation keeps the old one for a day; the addon verifies the
  signature over the raw body; events are deduplicated per store. No current
  addon offers webhooks.

## Code

| Part | Where |
|---|---|
| Pages | `StoresController`, `WebhooksController` |
| Import | `Stores::Importer`, `Stores::Connection`, `Stores::Context`, `StoreImportJob` |
| Models | `StoreAccount`, `StoreProduct`, `StoreOrder`, `StoreOrderItem`, `AttributionCode`, `WebhookEndpoint`, `WebhookEvent` |

## Settings

`store_poll_minutes`.

## Tests

`itch_io_test`, `jinxxy_test`.

## Not built yet

- Jinxxy's amount units, refunded amounts and the list `limit` are inferred
  (sheet 02-8) and not yet checked with a real key.
- The store webhook endpoint has no test now that Jinxxy doesn't use it.
