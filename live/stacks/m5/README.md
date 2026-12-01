# live/stacks/m5

The **milestone 5 live-drill stack**: applies [`modules/queue`](../../../modules/queue/) (and a
[`modules/kms`](../../../modules/kms/) key for it) and [`modules/table`](../../../modules/table/) (with its own key) into the real AWS account for the length of a drill, then gets
destroyed. Nobody runs `terraform apply` here by hand. Later M5 items add to this stack.

What it creates in `us-east-1`: a KMS key with alias `platform-live-queue`, the queue `platform-live-orders`, its
dead-letter queue `platform-live-orders-dlq` (a message moves there after 3 failed receives) and the CloudWatch
alarm `platform-live-orders-dlq-depth`, which goes to ALARM when the DLQ holds one or more messages. The alarm has
no actions, so a drill never pages anyone. It also creates the DynamoDB table `platform-live-items` (string key
`id`, on-demand billing, point-in-time recovery, TTL on `expires_at`, encrypted with a second key, alias
`platform-live-table`). Deletion protection is off for the drill only, so `terraform destroy` can delete it.

M5.3 adds [`modules/api-lambda`](../../../modules/api-lambda/): the HTTP API `platform-live-api` (`GET` and `PUT
/items/{id}`, signed requests only), the Python Lambda function `platform-live-api` that reads and writes the table
above, its execution role (carrying the drill's permissions boundary), two log groups kept 1 day, and a third KMS
key (alias `platform-live-api`) for the function's environment and those log groups.

**Cost:** well under a cent. SQS, DynamoDB, Lambda and API Gateway bill per request and the drill sends none; the
alarm and the three keys are prorated by the hour.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `region` | `string` | `"us-east-1"` | Region to apply into. The drill role denies all others. |
| `owner` | `string` | `"platform-team"` | Owner tag. No email addresses. |
| `permissions_boundary_arn` | `string` | `null` | Boundary every role must carry. The workflow sets it through `TF_VAR_permissions_boundary_arn`. |

## Outputs

`region`, `tags`, `kms_key_id`, `queue_name`, `dlq_name`, `dlq_alarm_name`, `table_name`, `function_name`,
`function_role_name`, `api_id`, `api_endpoint`, `function_log_group_name`. The console links in
`live/screenshots.yml` use them. The queue URL is deliberately not an output: it contains the account ID.
