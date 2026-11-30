## Live drill: `m5` applied

- Commit: `14b8b545f0258fa4adff9fd8c2df323ea6ec6614`
- Region: `us-east-1`
- Apply took 71s and created 12 resources.
- Hold: 0 minutes. The destroy job starts its hold when it is approved, so destroy begins
  0 minutes after that approval: 01:56 UTC at the earliest.

### Resources by type

| Type | Count |
|---|---|
| `aws_cloudwatch_metric_alarm` | 1 |
| `aws_dynamodb_table` | 1 |
| `aws_kms_alias` | 2 |
| `aws_kms_key` | 2 |
| `aws_sqs_queue` | 2 |
| `aws_sqs_queue_policy` | 2 |
| `aws_sqs_queue_redrive_allow_policy` | 1 |
| `aws_sqs_queue_redrive_policy` | 1 |

### Console (what each screenshot should prove)

- [sqs-queues](https://us-east-1.console.aws.amazon.com/sqs/v3/home?region=us-east-1#/queues): Two standard queues: platform-live-orders and platform-live-orders-dlq, both with encryption enabled
- [dlq-alarm](https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#alarmsV2:?search=platform-live-orders-dlq-depth): Alarm platform-live-orders-dlq-depth on the DLQ's ApproximateNumberOfMessagesVisible, threshold 1 or more
- [dynamodb-table](https://us-east-1.console.aws.amazon.com/dynamodbv2/home?region=us-east-1#table?name=platform-live-items&tab=overview): Table platform-live-items: partition key id (String), on-demand capacity mode, deletion protection off for the drill
- [dynamodb-backups-and-ttl](https://us-east-1.console.aws.amazon.com/dynamodbv2/home?region=us-east-1#table?name=platform-live-items&tab=backups): Point-in-time recovery is on for platform-live-items
