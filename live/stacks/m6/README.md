# live/stacks/m6

The **milestone 6 live-drill stack**: applies [`modules/observability`](../../../modules/observability/) (a
CloudWatch dashboard, an encrypted SNS alerts topic and alarms) next to a [`modules/queue`](../../../modules/queue/)
for it to watch, into the real AWS account for the length of a drill, then gets destroyed. Nobody runs
`terraform apply` here by hand. Later M6 items add to this stack.

What it creates in `us-east-1`: the queue `platform-live-orders` with its dead-letter queue (encrypted with a KMS key,
alias `platform-live-queue`), the topic `platform-live-platform-alerts` (encrypted with a second key, alias
`platform-live-alerts`, which lets CloudWatch use it), the dashboard `platform-live-platform` with a Queue row, the
alarm `platform-live-platform-queue-age` and the queue module's own alarm `platform-live-orders-dlq-depth`, now
notifying the same topic. M6.2 adds the budget `platform-live-monthly` ($10 a month, forecast alerts at 80% and 100%) and
its own topic `platform-live-budget-alerts` (the Budgets service may publish to it; it shares the alerts key). Nothing
subscribes to either topic, so a drill never pages anyone. M6.3 adds [`modules/slo`](../../../modules/slo/): a 99.9% availability
SLO with the alarms `platform-live-api-availability-{fast,medium,slow}` (composite, notifying the alerts topic) and six
`...-{tier}-{long,short}` window alarms. They watch a made-up API ID, so they sit in OK; the drill proves CloudWatch
accepts the metric math and composite rules.

The module's API, Lambda and EKS parts are not created here: they need the M5 and M3 stacks' resources, and the
module's unit tests cover them.

**Cost:** well under a cent. The dashboard is prorated by the hour (and an account's first three are free), the two
alarms and two keys likewise, and SQS and SNS bill per request.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `region` | `string` | `"us-east-1"` | Region to apply into. The drill role denies all others. |
| `owner` | `string` | `"platform-team"` | Owner tag. No email addresses. |

This stack creates no IAM roles, so it has no `permissions_boundary_arn` (the workflow's `TF_VAR_` for it is ignored).

## Outputs

`region`, `tags`, `kms_key_id`, `queue_name`, `dashboard_name`, `topic_name`, `queue_age_alarm_name`,
`dlq_alarm_name`, `budget_name`, `budget_topic_name`. `live/evidence.sh` and the console screenshots read them.
