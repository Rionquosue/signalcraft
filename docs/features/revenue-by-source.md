# Revenue by source

## What it does

Estimates which platforms and accounts lead to sales, and what each earns
after costs. Shown on Insights → Revenue by source.

## How to use it

Insights (`/insights`): per platform and per account, posts, human clicks,
orders, net revenue in the workspace's reporting currency, costs, profit and
profit per post. The page needs the Insights permission and the figures need Financial reports. Members with Record monthly costs (and owners) can enter monthly costs on this page. Sources with too
little data say "Not enough data" and are left out of "Where to focus".

## How it works

- **Currency:** ECB reference rates are fetched nightly and converted through
  EUR. A rate up to 7 days old is used; older than that, the order is
  excluded and flagged.
- **Attribution model v1**, per order line: a discount code linked to an
  account gets 100%; otherwise the share is split across recent clicks on the
  product's tracked links, weighted by age with the workspace's half-life and
  window; otherwise it's unattributed. Shares always sum to 1.
  Recomputed nightly and when new orders arrive.
- **Costs:** paid API usage (publishing and metric reads) and manual entries.
  Workspace-wide costs and unattributed revenue are shown separately, never
  subtracted from a source.

## Code

| Part | Where |
|---|---|
| Calculation | `Insights::Revenue`, `Insights::Attribution`, `Insights::Fx`, `InsightsJob` |
| Models | `AttributionAllocation`, `FxRate`, `CostEntry` |
| Page | `InsightsController` |

## Settings

`insights_min_posts`, `insights_min_orders`.

## Tests

`test/services/insights/attribution_test.rb`, `insights_controller_test`.

Account-scoped conversion rates are available through a separate permission. See [conversion privacy](user-management.md#conversion-privacy).
