# queue

**SQS** (Simple Queue Service) is AWS's managed message queue: one part of a system sends messages, another
receives, processes and deletes them, and the two never have to be up at the same time. This module creates a
queue together with a **dead-letter queue** (DLQ): a second queue that collects messages the consumer could not
process. Without one, a "poison" message that always crashes its consumer returns to the queue and is retried
forever, wasting work and hiding the failure.

| Setting | Value | Why |
|---------|-------|-----|
| Encryption | SSE-KMS, your key, on both queues | Messages are encrypted at rest with a customer-managed key ([`modules/kms`](../kms/)), so reading them needs permission on the key too. |
| Redrive | after `max_receive_count` receives (default 5) | A failing message moves to the DLQ instead of looping. |
| Redrive allow policy | `byQueue`, the main queue only | Stops any other queue in the account from using this DLQ as a dumping ground. |
| Queue policy | denies requests without TLS | Messages never travel over plain HTTP. IAM still decides who may send or receive. |
| DLQ alarm | visible messages >= `dlq_alarm_threshold` (default 1) | A message in the DLQ is an unhandled failure, so a person should hear about it. |

Names and tags come from the [`labels`](../labels/) module: `name = "orders"` gives `<project>-<environment>-orders`
and `<project>-<environment>-orders-dlq`.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project` | `string` | n/a (required) | Passed to `labels`. |
| `environment` | `string` | n/a (required) | `dev`, `staging`, `prod` or `live`. |
| `owner` | `string` | n/a (required) | Owner tag value. |
| `name` | `string` | n/a (required) | Lowercase words; must not end in `-dlq`. |
| `kms_key_arn` | `string` | n/a (required) | ARN (not alias) of the KMS key for both queues. |
| `visibility_timeout_seconds` | `number` | `30` | How long a received message is hidden, 0 to 43200. Use at least 6x the consumer's processing time. |
| `message_retention_seconds` | `number` | `345600` (4 days) | How long the main queue keeps a message, 60 to 1209600. |
| `dlq_message_retention_seconds` | `number` | `1209600` (14 days) | DLQ retention; must be at least the main queue's. |
| `max_receive_count` | `number` | `5` | Receives before a message moves to the DLQ, 1 to 1000. |
| `dlq_alarm_threshold` | `number` | `1` | Visible DLQ messages that trigger the alarm. |
| `alarm_actions` | `list(string)` | `[]` | ARNs (for example an SNS topic) notified on ALARM. |
| `ok_actions` | `list(string)` | `[]` | ARNs notified when the alarm clears. |
| `create_dlq_alarm` | `bool` | `true` | Create the DLQ alarm. Leave it `true`; the switch exists only because Moto cannot create the alarm. |
| `restrict_dlq_redrive` | `bool` | `true` | Attach the redrive allow policy. Leave it `true`; the switch exists only for Moto. |
| `s3_source_bucket_arns` | `list(string)` | `[]` | Buckets allowed to send event notifications to the main queue (see [`s3-event-queue`](../s3-event-queue/)). Adds an S3 allow limited by `aws:SourceArn` and `aws:SourceAccount`. The KMS key must also let `s3.amazonaws.com` use it. |

## Outputs

| Name | Description |
|------|-------------|
| `queue_url`, `queue_arn`, `queue_name` | The main queue. |
| `dlq_url`, `dlq_arn`, `dlq_name` | The dead-letter queue. |
| `dlq_alarm_arn`, `dlq_alarm_name` | The CloudWatch alarm on DLQ depth. |
| `queue_policy_json` | The main queue's access policy, for tests and review. |

## Example

```hcl
module "kms_queue" {
  source = "../../modules/kms"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  purpose     = "queue"
  description = "Encrypts platform queues"
}

module "orders_queue" {
  source = "../../modules/queue"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "orders"
  kms_key_arn = module.kms_queue.key_arn

  max_receive_count = 3
  alarm_actions     = [aws_sns_topic.alerts.arn]
}
```

Producers need `sqs:SendMessage` plus `kms:GenerateDataKey` and `kms:Decrypt` on the key; consumers need
`sqs:ReceiveMessage`, `sqs:DeleteMessage` and `kms:Decrypt`. Forgetting the key permissions is the usual cause of
`AccessDenied` on an encrypted queue.

## Why it's built this way

- **Dead-letter queue always on.** A queue without one hides poison messages. There is no switch to turn it off.
- **Customer-managed key, not the SQS-owned one.** SQS can encrypt with its own key at no cost, but then you cannot
  restrict who may use it, rotate it on your schedule or see its use in CloudTrail. The cost is a KMS request charge
  and the extra permission above; `kms_data_key_reuse_period_seconds = 300` lets SQS reuse a data key for five
  minutes, which cuts KMS calls sharply.
- **DLQ retention >= queue retention.** A message keeps its original enqueue time when it moves, so a DLQ that
  retains for less than the main queue can drop a message the moment it arrives. A validation enforces it.
- **Alarm treats missing data as healthy.** SQS stops publishing metrics for an idle queue; that silence must not look
  like a failure. A real failure is a count of 1 or more, which is data.
- **Standard queues only.** FIFO queues (strict ordering, exactly-once) have lower throughput and different naming
  (`.fifo`); add them when something needs ordering.
- **One switch that loosens a default.** `restrict_dlq_redrive` can turn the allow policy off, which no other setting
  here allows. It exists so the Moto test can apply the module; production callers leave it at `true`.
- **`aws_sqs_queue_redrive_policy` as a separate resource.** The provider treats it and the inline `redrive_policy`
  argument as mutually exclusive. The separate resource is used because the inline one never finishes applying
  against Moto (see below).

## Testing

- `tests/unit.tftest.hcl` (mock provider, plan only): names, encryption, redrive count, redrive allow policy, TLS-deny
  statements, alarm settings and every validation. The queue ARNs are supplied with `override_resource` because a mock
  provider leaves them unknown at plan time.
- `tests/integration.tftest.hcl` (Moto): creates a KMS key and both queues, then reads back the encryption, the redrive
  policy, the visibility timeout and the alarm. Moto cannot apply a redrive allow policy (the provider waits for it forever), so the
  integration test sets `restrict_dlq_redrive = false`; Moto also does not enforce the TLS-deny or evaluate the alarm.
  Those are covered by the unit tests only. An SQS create takes about 25 seconds
  against Moto because the provider polls for attribute propagation, so this test file is slow.
