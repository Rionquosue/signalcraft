# Post metrics and Post performance

## What it does

Collects what each platform reports about published posts (views, likes,
replies, watch time and so on) and shows it on Insights → Post performance.

## How to use it

Insights (`/insights`), Post performance: each post's latest value per
metric, under the platform's own names, plus tracked-link clicks for users with financial reporting access. A metric
the platform doesn't report shows "not reported", never zero.

## How it works

- **Schedule:** after publishing, at 1 h, 6 h, 24 h, 3 d, 7 d and 30 d (X:
  24 h and 7 d only), never past the age the addon declares in its manifest
  (`capabilities.metrics_max_age_days`).
- `MetricsPollingJob` runs every 5 minutes and asks each addon's
  `fetch_metrics` for up to 100 posts per account per call.
- Each poll stores snapshots and its cost; X reads count toward the X
  budget. A failed poll is delayed and never touches the post's publish
  state.

## Code

| Part | Where |
|---|---|
| Polling | `Metrics::Poller`, `Metrics::Schedule`, `Metrics::Context`, `MetricsPollingJob` |
| Models | `PostMetricPoll`, `PostMetricSnapshot` |
| Page | `InsightsController` |

## Tests

`test/services/metrics/poller_test.rb`, `insights_controller_test`, and
the metrics tests in each addon test.
