# observability

**CloudWatch** is AWS's metrics service. Every AWS service publishes numbers into it for free (requests, errors,
latency, queue age), and you get three things on top: a **dashboard** that draws them, **alarms** that watch one
number against a threshold, and a place for logs. **SNS** (Simple Notification Service) is the delivery side: an
alarm publishes a message to a **topic**, and the topic fans it out to whoever subscribed (email, a chat webhook, a
pager). This module builds all three for the platform's workloads: one dashboard, a few alarms with sensible
thresholds, and one encrypted alerts topic.

Each workload is optional. Pass the name or ID to include it, leave it `null` to leave it out:

| Workload | Input | Dashboard row | Alarms |
|----------|-------|---------------|--------|
| API Gateway HTTP API ([`api-lambda`](../api-lambda/)) | `api_id` | requests, 4xx, 5xx; latency p50 and p99 | `api-5xx`, `api-latency-p99` |
| Lambda function (`api-lambda`) | `function_name` | invocations, errors, throttles; duration p50 and p99 | `lambda-errors`, `lambda-throttles`, `lambda-duration-p99` |
| SQS queue ([`queue`](../queue/)) | `queue_name`, `dlq_name` | messages waiting (queue and DLQ); age of oldest message | `queue-age` |
| EKS cluster ([`eks`](../eks/)) | `eks_cluster_name` | node count and failed nodes; node CPU | `eks-failed-nodes` |

Alarms are named `<project>-<environment>-<name>-<alarm>`, the dashboard `<project>-<environment>-<name>` and the
topic `<project>-<environment>-<name>-alerts` (ADR 0002). The queue module's own DLQ-depth alarm stays in
[`queue`](../queue/); give it `alarm_actions = [module.observability.topic_arn]` and it uses the same topic.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project`, `environment`, `owner` | `string` | n/a (required) | Passed to `labels`. |
| `name` | `string` | `"platform"` | Lowercase words for the dashboard and topic names. |
| `kms_key_arn` | `string` | n/a (required) | ARN (not alias) of the KMS key for the topic. It must allow `cloudwatch.amazonaws.com` through `service_grants`. |
| `email_endpoints` | `list(string)` | `[]` | Addresses subscribed to the topic. Each must confirm by clicking the link AWS emails. |
| `api_id` | `string` | `null` | HTTP API to watch. |
| `function_name` | `string` | `null` | Lambda function to watch. |
| `function_timeout_seconds` | `number` | `10` | The function's timeout, used for the duration alarm. |
| `duration_alarm_ratio` | `number` | `0.8` | Fraction of the timeout that p99 duration may reach, 0.1 to 1. |
| `queue_name`, `dlq_name` | `string` | `null` | Queue and dead-letter queue to watch and chart. |
| `eks_cluster_name` | `string` | `null` | EKS cluster to watch. Needs Container Insights (see below). |
| `api_5xx_threshold` | `number` | `5` | Server errors per 5 minutes. |
| `api_latency_p99_ms` | `number` | `1000` | p99 latency in milliseconds. |
| `lambda_error_threshold` | `number` | `3` | Function errors per 5 minutes. |
| `queue_age_threshold_seconds` | `number` | `300` | Age of the oldest message. |
| `eks_failed_node_threshold` | `number` | `1` | Failed nodes. |
| `evaluation_periods` | `number` | `2` | Consecutive 5-minute periods that must breach, 1 to 12. |
| `create_alarms` | `bool` | `true` | Leave it `true`; the switch exists only because Moto cannot create alarms. |
| `create_dashboard` | `bool` | `true` | Leave it `true`; the switch exists only because Moto cannot create dashboards. |

## Outputs

| Name | Description |
|------|-------------|
| `topic_arn`, `topic_name` | The alerts topic. Pass `topic_arn` as `alarm_actions` to other modules. |
| `dashboard_name` | The dashboard (null when `create_dashboard` is false). |
| `dashboard_body` | The dashboard JSON, for tests and review. |
| `alarm_names`, `alarm_arns` | The alarms this module created. |

## Example

```hcl
module "kms_alerts" {
  source = "../../modules/kms"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  purpose     = "alerts"
  description = "Encrypts the platform alerts topic"

  service_grants = {
    CloudWatch = { service = "cloudwatch.amazonaws.com" }
  }
}

module "observability" {
  source = "../../modules/observability"

  project         = "platform"
  environment     = "dev"
  owner           = "platform-team"
  kms_key_arn     = module.kms_alerts.key_arn
  email_endpoints = ["oncall@example.com"]

  api_id                   = module.api.api_id
  function_name            = module.api.function_name
  function_timeout_seconds = 10
  queue_name               = module.orders_queue.queue_name
  dlq_name                 = module.orders_queue.dlq_name
  eks_cluster_name         = module.eks.cluster_name
}
```

## Why it's built this way

- **Thresholds, and why those.** *Errors* are counted (`Sum`), not averaged: on a quiet API, three failures out of
  ten requests is a 30% error rate and an average hides how few there were, while a count is easy to reason about.
  *Latency and duration* use the 99th percentile: the average hides the slowest request in a hundred, which is the
  one a user remembers. The Lambda duration alarm fires at 80% of the *timeout*, because a function that routinely
  takes 8 of its 10 seconds is about to start failing. *Throttles* alarm at 1: a throttled request is a dropped
  request. For queues the alarm is on the *age of the oldest message*, not depth: a deep queue that drains quickly is
  healthy, and a shallow one that is stuck is not. (Depth of the dead-letter queue is the other way round, since
  anything in a DLQ is a failure; that alarm lives in `modules/queue`.)
- **Two 5-minute periods in a row.** One bad period is often a blip; two is a pattern. That is the trade: roughly 10
  minutes to detect, far fewer false pages. Lower `evaluation_periods` for something customers notice in a minute.
- **Missing data counts as healthy.** A service with no traffic publishes no data, and silence must not page
  anyone. The cost is that a service that is *down* and receiving nothing stays quiet; synthetic checks and the SLO
  alarms of M6.3 cover that.
- **Same topic on `OK`.** Alarms notify when they fire and when they clear, so the person paged also learns it is over.
- **The topic is encrypted and locked down.** SNS server-side encryption with your own key, a policy that lets only
  this account's alarms named `<project>-<environment>-*` publish (confused-deputy protection, as for S3 in
  [`s3-event-queue`](../s3-event-queue/)) and a deny for plain HTTP. Forget the `cloudwatch.amazonaws.com` grant on the
  key and alarms silently fail to deliver, which is the worst way for an alarm to fail, so the example shows it.
- **Subscribers are a deployment choice.** The module only subscribes the emails you pass. An email subscription
  stays "pending confirmation" until the owner clicks the link, so nothing is delivered before then.
- **A dashboard row per workload.** Widgets sit on a 24-column grid, so a row of two charts is 12 wide each. The
  layout is computed from the list of workloads, so adding one adds a row and nothing overlaps (a unit test checks).
- **EKS needs Container Insights.** The node metrics (`ContainerInsights` namespace) are only published when the
  `amazon-cloudwatch-observability` add-on runs in the cluster (not part of [`eks-addons`](../eks-addons/) yet).
  Without it the EKS charts are empty and the alarm never fires, so leave `eks_cluster_name` null until it is installed.
- **Cost.** Alarms are about $0.10 a month each (standard resolution) and a custom dashboard $3 a month, with the first
  three dashboards of an account free. The topic costs nothing until it delivers. The key is about $1 a month.

## How it's tested

- **Unit (mock provider):** names, encryption, the topic policy, all seven alarms with their statistic, threshold and
  actions, the threshold arithmetic, dashboard shape (widget counts, grid bounds, no overlap, DLQ drawn next to the
  queue), leaving workloads out, email subscriptions, and every validation.
- **Moto:** applies the encrypted topic with its policy and an email subscription against the real provider. **Moto
  cannot create CloudWatch alarms** (`PutMetricAlarm` fails) **or dashboards** (the provider's `PutDashboard` uses a
  binary protocol Moto does not understand), so `create_alarms` and `create_dashboard` are turned off there. Those
  parts are covered only by the unit tests plus the live drill (`live/stacks/m6`), which creates a dashboard and alarms
  for real and screenshots them.
