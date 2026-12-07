# Stores (itch.io and Jinxxy)

## What it does

Imports your products and orders from itch.io and Jinxxy so sales can be
matched to the posts and platforms that led to them. Buyers, their checkout
answers and license keys are kept as customers ([customers.md](customers.md)).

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
  newest one seen; prices parsed per currency; the buyer's email (and itch.io account when
  present) kept.
- **Jinxxy** (`plugins/jinxxy`, 02-8, Creator API 1.2.2): polled every 15
  minutes (Jinxxy has no webhooks). Order details are fetched only for new
  or changed orders, at most 25 per import, stopping early near the 120
  requests a minute limit; codes used come from the order's discount items;
  the buyer, checkout answers (such as a Discord or VRChat username) and
  license keys kept; discount codes can be linked
  to a social account for attribution.

## Code

| Part | Where |
|---|---|
| Pages | `StoresController` |
| Import | `Stores::Importer`, `Stores::Connection`, `Stores::Context`, `StoreImportJob` |
| Models | `StoreAccount`, `StoreProduct`, `StoreOrder`, `StoreOrderItem`, `AttributionCode` |

## Settings

`store_poll_minutes`.

## Tests

`itch_io_test`, `jinxxy_test`.

The local backend suite also exercises a 90-day Store Sync fixture through the separate Grav plugin. Its Gumroad, Jinxxy and itch.io results are synthetic. This Rails page connects itch.io and Jinxxy through the addons described above.

## Not built yet

- Jinxxy's amount units, refunded amounts and the list `limit` are inferred
  (sheet 02-8) and not yet checked with a real key.

Managing a store needs both View financial reports and Manage social connections. Attribution code actions apply only to visible social accounts.
