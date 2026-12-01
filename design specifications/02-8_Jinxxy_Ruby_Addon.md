# 2 - 8 Jinxxy Ruby addon — specification sheet

Addon 1.1 • 1 December 2026 • plugin_id `jinxxy` • kind `commerce`

Provider facts are confirmed against Jinxxy's Creator API reference (OpenAPI 3.1, API version 1.2.2, `https://api.creators.jinxxy.com/v1/docs`, read 1 December 2026), except where marked **inferred**: the reference leaves those open, and no live call has been made yet (see Verify before production). The commerce contract is in 04; attribution is in 09.

## Purpose

Import your Jinxxy products and orders so Insights can estimate, and where possible measure exactly, which social platforms drive sales.

## The Creator API

| Topic | Confirmed in the reference |
|---|---|
| Base URL and key | `https://api.creators.jinxxy.com/v1`; API key from the creator dashboard in `x-api-key` |
| Scopes | `products_read`, `orders_read`, `discount_codes_read`, `discount_codes_write` (also `customers_read`, `licenses_read`, `licenses_write`, unused) |
| Rate limit | 120 requests a minute per key; `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` (Unix time) on every response; 429 when exceeded |
| `GET /me` | `id`, `name`, `username`, `profile_image`, `scopes` |
| Lists | `GET /products`, `/orders`, `/discount_codes` take `page`, `limit`, `search_query`, `sort_field` (`created_at` or `updated_at`), `sort_order`; answer `page`, `page_count`, `cursor_count`, `results` |
| Products | `id`, `name`, `url`, `base_price`, `currency_code`, `visibility`, `pwyw_pricing`, … |
| Orders (list) | `id`, `email`, `paid_at`, `user`, `payment_status`, `payout_total`; no items, currency or update time |
| `GET /orders/{id}` | The same plus `checkout_fields` and `order_items`: `target_type` (`DIGITAL_PRODUCT`, `PLATFORM_FEE`, `DISCOUNT`, …), `target_id`, `name`, `license`; no prices |
| Payment status | `PAID`, `REFUNDED`, `PARTIALLY_REFUNDED` (documented on licenses) |
| Discount codes | `POST /discount_codes`: `name`, `code`, `type` (`PERCENTAGE` or `FIXED_AMOUNT`), `amount` (percent, or cents), `scope` (`STORE` or `PRODUCT`), `product_ids`, `use_limit`, `expires_at`; also `PATCH` and `DELETE /discount_codes/{id}` |
| Webhooks | **None** in the reference |

| Inferred | Treatment |
|---|---|
| Units of `payout_total` and `base_price` | Cents, as discount amounts are documented; a fractional value is read as whole currency units |
| Order currency | The store's `currency_code` (from its products) |
| `payout_total` | The creator's payout, imported as the order amount; the fee settings estimate any fee on top (leave at 0 if payouts already exclude it) |
| Refunded amount | Not reported: the drop in `payout_total` since the order was first imported; a refund seen on first import counts the remaining payout |
| Item amounts | Not reported: the order amount split evenly between its `DIGITAL_PRODUCT` items |

## Manifest

```yaml
id: jinxxy
kind: commerce
name: Jinxxy
plugin_api: ">=1.2 <2.0"
auth:
  strategy: api_key
  scopes: [products_read, orders_read, discount_codes_read, discount_codes_write]
capabilities:
  refunds_visible: true
  fees_reported: false
  attribution_codes: discount
  order_history_days: null
settings:
  - key: platform_fee_percent
    type: decimal
    help: "Leave at 0 if Jinxxy's order payouts already exclude its fee"
  - key: payment_fee_percent
    type: decimal
    default: 0
```

## Import behavior

| Task | Behavior |
|---|---|
| Products | `list_products` reads products every 6 hours: ID, name, URL, `base_price` and `currency_code`; `visibility` "private" is inactive. |
| Orders | `fetch_orders` runs every 15 minutes, reading `/orders` sorted by `updated_at` descending. The list has no update time, so the addon keeps a "seen" mark per order (status and payout) and fetches `GET /orders/{id}` only for new or changed orders. Once every order has been read, paging stops at a page with no changes; the first import resumes where the previous run stopped. Orders are deduplicated by order ID, and refunds update the existing order. |
| Request budget | At most 25 order details per import, and the import stops early while fewer than 30 requests of the minute's 120 remain, so other tools on the same key keep working. A 429 delays the import (host back-off). |
| Codes | `DISCOUNT` items name their code by ID; the store's codes are read once per import, only when an order has one. |
| Customers | `email` and `user` (ID, name, username) become the customer; `checkout_fields` (label, answer, such as a Discord or VRChat username) are the order's responses; each item's `license.key` is kept (11-12). |

## Exact attribution with codes

Jinxxy is the one store in the set where some sales can be attributed exactly: an order's `DISCOUNT` items name the code used. The owner can opt in per social account:

1. In Accounts → Stores → Jinxxy → Attribution codes, the owner creates a code for an account (for example `BSKY10` for Bluesky), choosing the discount and products. The addon creates it with `create_attribution_code` (discount codes, through the API), and the host links it to that social account.
2. The composer can insert the account's code into that platform's version of a post ("Use code BSKY10 for 10% off").
3. An order that used a linked code is credited 100% to that account (09, method `code`). Orders without a code fall back to click share.

Discount codes reduce revenue per sale, and Insights computes net revenue after the discount. If Jinxxy's affiliate codes turn out to be readable on orders through the API, they can be used the same way, but they pay the promoter a commission, so they only make sense when the promoter is a real third party.

## Errors

| Condition | Handling |
|---|---|
| 401 or 403 (403: a scope is missing) | ReauthorizationRequired: "Reconnect" on the store connection |
| Unknown `payment_status` | The order is skipped and reported on the store |
| 429 or 5xx | Back off and retry the import later; the seen marks are kept |

## Addon-specific tests

Buyer, responses and license keys kept encrypted, one customer across orders, refund and partial-refund updates, codes on orders, an unchanged import reading one list page, stopping near the rate limit and resuming, 429 handling, and the discount-code request body (`test/addons/jinxxy_test.rb` against `test/support/fake_jinxxy.rb`).

## Verify before production

The paths and fields above are confirmed from the reference. Not yet checked with a real key (no live calls have been made): the inferred rows above, and the largest `limit` the lists accept (the addon asks for 50). Check them with a few read-only calls on a test key, then record the result here.

## References

- [How can I access the Creator API? (Jinxxy support)](https://support.jinxxy.com/hc/en-us/articles/28052364650637-How-can-I-access-the-Creator-API)
- [Jinxxy changelog](https://feedback.jinxxy.com/changelog)
- [Jinxxy Creators API loader (dltHub)](https://dlthub.com/context/source/jinxxy-creators-api)
- [Jinx Discord bot](https://github.com/zkxs/jinx) and [YUCP Creator Assistant](https://github.com/Yeusepe/YUCP-Creator-Assistant)
