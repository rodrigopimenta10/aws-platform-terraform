# slo

An **availability SLO** for an API, watched with **multi-window burn-rate alarms**. Given the ID of an API Gateway
HTTP API and a target such as 99.9%, the module creates CloudWatch alarms that page when the API is failing
requests fast enough to use up its allowance of failures too soon, and only open a ticket when it is failing slowly.

## Vocabulary

| Term | Meaning here |
|------|--------------|
| **SLI** (service level indicator) | What users feel, measured: the share of requests that did not fail with a 5xx. From the API Gateway metrics `Count` (all requests) and `5xx` (server errors). |
| **SLO** (service level objective) | The target for the SLI over a window: *99.9% of requests succeed over 30 days*. |
| **Error budget** | `1 - SLO`. At 99.9% that is 0.001: one request in a thousand may fail. Over 30 days it is also 43.2 minutes of total outage. |
| **Burn rate** | How fast the budget is spent: `observed error ratio / error budget`. 1 means the budget lasts exactly the window; 14.4 means it is gone 14.4 times sooner. |

## The math

Spending a fraction `f` of the budget in a window of `w` hours, out of an SLO window of `W` hours, is a burn rate of
`f * W / w`. Pick how much budget you are willing to lose before someone is woken up, and the burn rate follows:

| Tier | Burn rate | Windows (long / short) | Budget spent when the long window fills | Whole budget lasts | Action |
|------|-----------|------------------------|------------------------------------------|--------------------|--------|
| `fast` | 14.4 | 1 h / 5 min | 14.4 * 1 / 720 = **2%** | 50 hours | page |
| `medium` | 6 | 6 h / 30 min | 6 * 6 / 720 = **5%** | 5 days | page |
| `slow` | 3 | 1 day / 2 h | 3 * 24 / 720 = **10%** | 10 days | ticket |

The alarm threshold is then `burn rate * error budget`. For a 99.9% SLO and the fast tier that is
14.4 * 0.001 = **0.0144**: if more than 1.44% of the last hour's requests failed, the API is burning budget 14.4x
too fast. (The 14.4 is not magic: it is 2% of a 30-day budget (720 h) in one hour.)

**Why two windows?** A single long window (say 1 h) alarms for a full hour after the errors stop, because the bad
minutes stay inside it. A single short window (5 min) alarms on any blip. Requiring both gives a **reset time of about
the short window**: the long window proves the problem is big, the short one proves it is still going on.
The module builds that with a **composite alarm**, a CloudWatch alarm whose state is a boolean rule over other
alarms: `ALARM(long) AND ALARM(short)`.

**Why not an alarm on error count or on "error rate above 1% for 5 minutes"?** A fixed threshold ignores how much
the incident costs. 5% errors for 2 minutes is harmless against a monthly budget; 0.5% errors for a whole week
quietly ends the quarter's reliability goal and never trips a 1% alarm. Burn rate puts both on one scale.

## What it creates

For each tier (`fast`, `medium`, `slow` by default):

- two **metric alarms**, `<project>-<environment>-<name>-<tier>-long` and `...-short`. Each uses *metric math*
  (CloudWatch computes a new number from others): `IF(total > 0, errors / total, 0)` over one datapoint as long as the
  window (period = window length in seconds). No actions: they are inputs.
- one **composite alarm**, `<project>-<environment>-<name>-<tier>`, that notifies `alarm_actions` on ALARM and on OK.

With no traffic there is no `Count` datapoint, and the expression returns 0: silence is not an outage the SLO can see.
(Catching a dead API is the job of a synthetic check, which this repo does not have yet.)

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project` | `string` | n/a (required) | Passed to `labels`. |
| `environment` | `string` | n/a (required) | `dev`, `staging`, `prod` or `live`. |
| `owner` | `string` | n/a (required) | Owner tag value. |
| `api_id` | `string` | n/a (required) | API Gateway HTTP API ID (`modules/api-lambda` output `api_id`). |
| `name` | `string` | `"api-availability"` | Objective name, part of every alarm name. |
| `slo_target_percent` | `number` | `99.9` | Target, at least 90 and below 100 (100 leaves no budget). |
| `slo_window_days` | `number` | `30` | SLO window, 1 to 90 whole days. Used in descriptions and the budget outputs. |
| `tiers` | `map(object)` | fast, medium, slow (above) | `burn_rate`, `long_window_minutes`, `short_window_minutes` per tier. Windows are whole minutes up to 1440 (a CloudWatch period limit), the short one shorter. A tier whose threshold would reach 1 is refused. |
| `alarm_actions` | `list(string)` | `[]` | ARNs notified by the composite alarms (at most 5), such as `modules/observability`'s `topic_arn`. |
| `create_alarms` | `bool` | `true` | `false` skips every alarm (used by the Moto test). |

## Outputs

| Name | Description |
|------|-------------|
| `error_budget_ratio` | `0.001` for 99.9%. |
| `allowed_downtime_minutes` | Total-outage minutes the budget equals over the window (43.2 by default). |
| `tier_thresholds` | Per tier: error-ratio threshold, hours to exhaustion, percent of budget spent when the long window fills. |
| `alarm_names` | Composite alarm names, sorted. |
| `window_alarm_names` | Metric alarm names (two per tier), sorted. |
| `alarm_arns` | Composite alarm ARNs by tier. |

## Example

```hcl
module "alerts" {
  source = "../../modules/observability"
  # ...
}

module "slo" {
  source = "../../modules/slo"

  project     = "platform"
  environment = "prod"
  owner       = "platform-team"

  api_id             = module.api.api_id
  slo_target_percent = 99.9
  alarm_actions      = [module.alerts.topic_arn]
}
```

The alerts topic from `modules/observability` accepts alarms of the account named `<project>-<environment>-*`, which
these are, so composite alarms can publish to it without changes.

## Why it's built this way

- **5xx only.** A 4xx is the caller's mistake (bad input, missing auth), not the service failing. Counting only 5xx keeps
  the SLI about what the platform owns. Add latency as a second SLI later if slow answers count as failures for you.
- **Request-based, not time-based.** "Share of requests that succeeded" needs no synthetic probes and weights busy
  minutes more than quiet ones, which matches what users experienced.
- **Period = window.** Each metric alarm reads one datapoint covering its whole window, so the alarm's own math is the
  ratio of sums (total errors / total requests), not an average of per-minute ratios, which would let a quiet minute
  with one failed request count as much as a busy one. This is also why windows are capped at 1440 minutes: CloudWatch
  alarm periods stop at one day. A 3-day window would need several periods and a different expression.
- **Only the composite notifies.** Otherwise one incident sends two messages per tier.
- **Thresholds are rounded to 9 decimals** so floating-point noise (`99.9 / 100`) never reaches the API.
- **No dashboard.** `modules/observability` already charts the API; this module is only the alarms.

## Testing

`tests/unit.tftest.hcl` (mock provider, plan only) checks the budget math (0.001, 43.2 minutes, 2% / 5% / 10%), the
number of alarms, the metric-math expression and periods, the composite rule, that window alarms stay silent, and
that every validation refuses what it should. **Moto cannot create metric-math alarms or composite alarms**, so
`tests/integration.tftest.hcl` only applies the module with `create_alarms = false`; the alarms themselves are covered
by the unit tests and by the live drill (`live/stacks/m6`).
