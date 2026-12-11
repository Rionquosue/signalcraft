# Customers

## What it does

Keeps the buyers behind store orders: their email, name, store usernames,
the answers they gave at checkout (such as a Discord or VRChat username) and
the license keys they bought. One person buying on itch.io and Jinxxy with
the same email is one customer. A later mailing-list module builds on this
(sheet 11-12).

## How to use it

Every store import fills it. Accounts → Customers (the button in the Stores
section) lists buyers, newest first; search by email, name, store username or
checkout answer, such as a Discord or VRChat name. Open a customer to see
their stores, answers, orders and license keys. Members with the Export and
forget customers permission can **Export CSV** and **Forget customer**
(deletes their details and answers; orders stay).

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
| Page | `CustomersController`, `Customers::Directory`, `Customers::Export`, `Customers::Forget`, `web/views/customers/` |
| Models | `Customer`, `StoreCustomer`, `StoreOrder` (`customer`, `responses`), `StoreOrderItem` (`license_keys`) |
| Digest rebuild | `bin/rails signalcraft:redigest_customers` (after the application's secret changes) |

## Settings

None.

## Tests

`test/services/stores/customers_test.rb`, `customers_controller_test`, `jinxxy_test`, `itch_io_test`.

Checked in a browser at 1280 px and 390 px with long, non-Latin and HTML-like
names and answers: they wrap inside their cards and are shown as text.

## Not built yet

- Search decrypts and matches in the application, so it reads at most
  20,000 customers per workspace.
- The mailing-list module (11-12).

Customer records require the Customers permission. Export and removal require Export and forget customers; members not in permission groups need workspace ownership (see [User management and permissions](user-management.md)).
