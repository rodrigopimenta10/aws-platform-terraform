# s3-event-queue

An **S3 event notification** makes a bucket announce what happens to its objects: each upload, delete or restore
produces a small JSON message. Sending that message to an **SQS** queue (see [`queue`](../queue/)) decouples the
two sides: a consumer reads uploads at its own pace, a crash loses nothing (the message returns to the queue, and
after `max_receive_count` failures lands in the dead-letter queue and raises an alarm), and nobody has to poll the
bucket. This module creates the bucket, the queue pair and the notification that joins them.

| Setting | Value | Why |
|---------|-------|-----|
| Bucket encryption | SSE-KMS, your key, bucket key on | Same customer-managed key as the queue; bucket keys cut KMS request cost. |
| Public access | all four blocks on, ACLs disabled | Access is IAM and bucket policy only. |
| Bucket policy | denies requests without TLS | Objects never travel over plain HTTP (`enforce_tls`, see below). |
| Versioning | on | An overwritten input can be recovered. |
| Queue policy | S3 may `sqs:SendMessage`, only from this bucket and this account | Stops another account's bucket using S3 to write into this queue (the "confused deputy" problem). |
| Events | `s3:ObjectCreated:*` by default | Change with `events`; narrow with `filter_prefix` / `filter_suffix`. |

Bucket name: `<project>-<environment>-<name>-<account id>-<region>` (bucket names are global). Queue:
`<project>-<environment>-<name>-events` and `...-events-dlq`.

**The KMS key must allow S3.** S3 encrypts each message it sends with the queue's key, so the key policy needs a
grant for the service. With [`modules/kms`](../kms/): `service_grants = { S3 = { service = "s3.amazonaws.com" } }`.
Without it the notification is created but messages are silently never delivered.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project`, `environment`, `owner` | `string` | n/a (required) | Passed to `labels`. |
| `name` | `string` | n/a (required) | Lowercase words, up to 20 characters; project-environment-name must fit in 35. |
| `kms_key_arn` | `string` | n/a (required) | ARN (not alias) of the key for the bucket and both queues. |
| `events` | `list(string)` | `["s3:ObjectCreated:*"]` | S3 event types that send a message. |
| `filter_prefix` | `string` | `""` | Only keys starting with this send a message. |
| `filter_suffix` | `string` | `""` | Only keys ending with this send a message. |
| `force_destroy` | `bool` | `false` | Allow destroy to delete a non-empty bucket (drills only). |
| `max_receive_count` | `number` | `5` | Receives before a message moves to the DLQ. |
| `visibility_timeout_seconds` | `number` | `30` | How long a received message is hidden. |
| `alarm_actions` | `list(string)` | `[]` | ARNs notified when the DLQ alarm fires. |
| `enforce_tls` | `bool` | `true` | Attach the TLS-only bucket policy. Leave it `true`; the switch exists only because Moto enforces that policy and the integration test talks to it over HTTP. |
| `restrict_dlq_redrive`, `create_dlq_alarm` | `bool` | `true` | Passed to `queue`; Moto-only switches. |

## Outputs

| Name | Description |
|------|-------------|
| `bucket_name`, `bucket_arn` | The bucket. |
| `queue_url`, `queue_arn` | The notification queue; `queue_arn` goes in the consumer's IAM policy. |
| `dlq_arn`, `dlq_alarm_name` | The dead-letter queue and its alarm. |
| `queue_policy_json` | The queue's access policy, for tests and review. |

## Example

```hcl
module "kms_uploads" {
  source = "../../modules/kms"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  purpose     = "uploads"
  description = "Encrypts the uploads bucket and its event queue"

  service_grants = { S3 = { service = "s3.amazonaws.com" } }
}

module "uploads" {
  source = "../../modules/s3-event-queue"

  project       = "platform"
  environment   = "dev"
  owner         = "platform-team"
  name          = "uploads"
  kms_key_arn   = module.kms_uploads.key_arn
  filter_prefix = "incoming/"
}
```

A consumer reads `module.uploads.queue_url`. Note that S3 URL-encodes keys in the payload
(`incoming/a b.txt` arrives as `incoming%2Fa+b.txt`), so decode them.

## Why it's built this way

- **Queue, not Lambda or SNS, as the target.** A queue buffers and retries; it adds a dead-letter queue for free.
  S3 can notify Lambda or SNS directly, but a Lambda failure is retried only twice, and SNS needs a subscriber
  online. Fan-out to several consumers is a later step: S3 to SNS to several queues.
- **The module owns the queue.** The notification and the queue policy must agree (S3 tests it can send when the
  notification is created), so one module builds both and orders them with `depends_on`.
- **Notification instead of EventBridge.** Direct notifications are free and simple. EventBridge adds filtering and
  many targets but costs per event; it is the better choice once several teams consume the same events.
- **One `aws_s3_bucket_notification` per bucket.** The API replaces the whole configuration, so two Terraform
  resources on one bucket overwrite each other. Add more targets inside this one block, not elsewhere.
- **Checkov skips** are inline with reasons: no access-log bucket yet, no cross-region replication, and no lifecycle
  rule (what to do with old inputs is the consumer's decision).

## Testing

Unit tests (mock provider) cover the names, encryption, public access block, the TLS policy and its switch, the
filters and every `validation`. The queue policy JSON is built by a data source the mock replaces, so its S3
statement is covered in [`queue`](../queue/tests/unit.tftest.hcl) (inputs) and in the Moto test (final JSON).

The Moto test applies everything, then a helper (`tests/helper`, boto3 against Moto) **drops an object and waits for
the S3 event message to arrive** in the queue. It runs because `terraform test` cannot call SQS itself. Moto also
sends an `s3:TestEvent` when the notification is created, as S3 does. Moto does not check the queue policy or KMS
grants, so those are verified by reading the JSON, not by delivery.
