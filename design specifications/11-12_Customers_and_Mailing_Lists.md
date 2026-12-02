# Customers and mailing lists — specification sheet

Specification 1.0 • 1 December 2026 • Proposed implementation contract

## Purpose

Keep the buyer details that stores send with each order, in a `customers`
table, so the owner knows who bought what, can match buyers to their
Discord or VRChat names, and a later mailing-list module can reach them.
Replaces the rule in 09 and 02-7/02-8 that addons discard buyer data.

The sheet has two parts: **Customers** (build now) and **Mailing lists**
(a planned module; nothing in it is built yet).

## Customers

### What is kept

| Store | Customer | Per order | Per order item |
|---|---|---|---|
| Jinxxy (02-8) | `email`; `user.id`, `user.name`, `user.username` | Responses: `checkout_fields` (`label`, `answer`), such as a Discord or VRChat username | License key (`license.key`) |
| itch.io (02-7) | `email`; the buyer's itch.io user ID, username and display name when the purchase has them | Shipping `address` when present, kept as responses | — |

**Responses** are what the buyer typed into the store's checkout questions.
They are kept per order exactly as asked and answered, and the customer
also keeps their latest answer to each question (by label, so "Discord
username" on two stores is one entry), so the owner can see a buyer's
Discord or VRChat name without opening orders. Any store whose addon
reports checkout answers fills them the same way. Profile images and
payment details are not kept.

### Addon contract (04)

`Order` gains `customer` (a `Customer`: `provider_customer_id`, `email`,
`name`, `username`; any may be nil, or `customer` itself nil) and
`responses` (a list of `{label, answer}` strings). `OrderItem` gains
`license_key`. All three are optional, so addons written for 1.2 keep
working.

### Matching

- A customer belongs to one workspace. Within it, buyers are matched by
  email (trimmed, lower case), so one person buying on itch.io and Jinxxy is
  one customer.
- Without an email, the buyer is matched by the store's own customer ID
  (`store_customers`); without either, the order has no customer.
- The newest non-empty name and username win. A buyer seen first without an
  email and later with one is merged into the customer with that email.

### Storage (schema 1.7)

| Table | Columns |
|---|---|
| `customers` | `workspace_id`, encrypted `email`, `email_digest` (HMAC-SHA-256 of the normalized email, unique per workspace), encrypted `name`, encrypted `responses` (JSON: latest answer per label), `first_order_at`, `last_order_at` |
| `store_customers` | `customer_id`, `store_account_id`, `provider_customer_id` (unique per store account), encrypted `username` |
| `store_orders` | adds `customer_id` (null when unknown; set null if the customer is forgotten) and encrypted `responses` (JSON) |
| `store_order_items` | adds encrypted `license_keys` (JSON list; items of one product are combined) |

- Email, names, usernames, responses and license keys are encrypted at
  rest with Active Record Encryption, like credentials (08, Secrets), so a
  copied database or backup doesn't expose them. The email
  digest uses a key derived from the application's secret, so it can't be
  reversed by guessing addresses without it; it changes if that secret is
  replaced, after which `bin/rails signalcraft:redigest_customers`
  recomputes it.
- Customer details are filtered from logs and audit events (which name the
  customer ID).

### Access, export and erasure

- Customer details are shown to everyone who can see the workspace's
  stores and orders.
- **Forget customer** (owner, audited), for a buyer who asks to be removed:
  deletes the customer and their store identities, and clears `responses`
  and `license_keys` on their
  orders, in one transaction. The orders stay, without a customer.
  Re-importing the same order later links it to a new customer, so
  forgetting someone for good also needs the store's own deletion.
- **Export customers** (owner, audited): a CSV of email, name, usernames,
  latest responses, first and last order, and order count.

### Retention

Customers and their order details are kept until the owner forgets them or
the workspace is deleted. Disconnecting a store keeps them.

### Acceptance criteria

- A Jinxxy order and an itch.io purchase with the same email become one
  customer with two store identities; the order count is 2.
- A buyer without an email is matched on the next order by their store ID.
- A Jinxxy order's checkout answers are kept on the order, and the
  customer shows their latest answer per question.
- Email, name, username, responses and license keys are ciphertext in the
  database; the email digest is unique per workspace.
- Forgetting a customer removes every stored detail about them and keeps
  the orders.

## Customers page

Accounts → Customers (linked from the Stores section): newest customers
first, 50 a page, searched by email, name, store username or response (such
as a Discord or VRChat name). Details are encrypted, so search decrypts and
matches at most 20,000 customers per workspace. Each customer's page shows
their stores and usernames, latest answers, and orders with their answers
and license keys. Everyone in the workspace can look; owners see Export CSV
and Forget customer. Exported cells starting with `=`, `+`, `-` or `@` are
prefixed with `'` so spreadsheets don't run them.

## Mailing lists (planned module)

A later module turns customers into mailing-list subscribers. Planned shape,
to be specified in full before it is built:

- **Consent first.** Buying something is not consent to marketing email.
  A customer joins a list only with recorded consent: the source (a store
  checkout opt-in the store reports, a SignalCraft sign-up form, or an
  import the owner confirms was opted in), the time and the wording shown.
  Double opt-in for sign-up forms.
- **Lists and subscribers.** A workspace has lists; a subscriber is a
  customer (or a sign-up without purchases) on a list, with consent and
  status (pending, subscribed, unsubscribed, bounced, complained).
- **Sending through addons.** A new addon kind, `mailing`, delivers through
  an email service (for example a newsletter provider) in the same way
  social addons publish: the host owns lists and consent, the addon syncs
  subscribers and sends. Unsubscribes and bounces reported by the service
  update the subscriber.
- **Unsubscribe and suppression.** Every email carries a one-click
  unsubscribe; an unsubscribed or forgotten address is suppressed (kept
  only as a digest) so it is never re-added by an import.
- **Composer.** A newsletter can be another target of a post, with its own
  copy, like the social platforms.
- **Insights.** Opens and clicks through tracked links, attributed like
  social posts (09).

## Changes to other sheets

- 04: `Customer`, `Order.customer`, `Order.responses`,
  `OrderItem.license_key`.
- 08: schema 1.7 (tables above); retention row for customers.
- 09: orders keep buyer details as described here, instead of none.
- 02-7, 02-8: Personal data rows.
- 11: add this sheet to the index.
