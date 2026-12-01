# Customers

## What it does

Keeps the buyers behind store orders: their email, name, store usernames,
the answers they gave at checkout (such as a Discord or VRChat username) and
the license keys they bought. One person buying on itch.io and Jinxxy with
the same email is one customer. A later mailing-list module builds on this
(sheet 11-12).

## How to use it

Nothing to set up: every store import fills it. There is no page yet; the
Customers page, Forget customer and Export are planned (11-12).

## How it works

- Addons return each order's `customer`, `responses` and items'
  `license_key` (04); `Stores::Importer` hands them to `Stores::Customers`.
- **Matching:** by email (trimmed, lower case) within the workspace, else by
  the store's customer ID. A buyer first seen without an email is merged
  into the customer with that email when it appears.
- **Responses:** kept per order as asked; the customer keeps the latest
  answer per question label, and a late-imported older order doesn't
  overwrite a newer answer.
- **Storage:** email, name, usernames, responses and license keys are
  encrypted (Active Record Encryption). `email_digest` (HMAC-SHA-256 keyed
  from the application's secret) finds a customer without decrypting.

## Code

| Part | Where |
|---|---|
| Matching | `Stores::Customers`, called from `Stores::Importer#upsert_order` |
| Models | `Customer`, `StoreCustomer`, `StoreOrder` (`customer`, `responses`), `StoreOrderItem` (`license_keys`) |
| Digest rebuild | `bin/rails signalcraft:redigest_customers` (after the application's secret changes) |

## Settings

None.

## Tests

`test/services/stores/customers_test.rb`, `jinxxy_test`, `itch_io_test`.

## Not built yet

The Customers page (search, per-customer orders and answers), Forget
customer, Export, and the mailing-list module (11-12).
