## Live drill: `m5` applied

- Commit: `97b27e59e88302b4f06661dcc3c3eec77a49e71a`
- Region: `us-east-1`
- Apply took 67s and created 25 resources.
- Hold: 0 minutes. The destroy job starts its hold when it is approved, so destroy begins
  0 minutes after that approval: 02:03 UTC at the earliest.

### Resources by type

| Type | Count |
|---|---|
| `aws_apigatewayv2_api` | 1 |
| `aws_apigatewayv2_integration` | 1 |
| `aws_apigatewayv2_route` | 2 |
| `aws_apigatewayv2_stage` | 1 |
| `aws_cloudwatch_log_group` | 2 |
| `aws_cloudwatch_metric_alarm` | 1 |
| `aws_dynamodb_table` | 1 |
| `aws_iam_role` | 1 |
| `aws_iam_role_policy` | 1 |
| `aws_kms_alias` | 3 |
| `aws_kms_key` | 3 |
| `aws_lambda_function` | 1 |
| `aws_lambda_permission` | 1 |
| `aws_sqs_queue` | 2 |
| `aws_sqs_queue_policy` | 2 |
| `aws_sqs_queue_redrive_allow_policy` | 1 |
| `aws_sqs_queue_redrive_policy` | 1 |

### Console (what each screenshot should prove)

- [sqs-queues](https://us-east-1.console.aws.amazon.com/sqs/v3/home?region=us-east-1#/queues): Two standard queues: platform-live-orders and platform-live-orders-dlq, both with encryption enabled
- [dlq-alarm](https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#alarmsV2:?search=platform-live-orders-dlq-depth): Alarm platform-live-orders-dlq-depth on the DLQ's ApproximateNumberOfMessagesVisible, threshold 1 or more
- [dynamodb-table](https://us-east-1.console.aws.amazon.com/dynamodbv2/home?region=us-east-1#table?name=platform-live-items&tab=overview): Table platform-live-items: partition key id (String), on-demand capacity mode, deletion protection off for the drill
- [dynamodb-backups-and-ttl](https://us-east-1.console.aws.amazon.com/dynamodbv2/home?region=us-east-1#table?name=platform-live-items&tab=backups): Point-in-time recovery is on for platform-live-items
- [lambda-function](https://us-east-1.console.aws.amazon.com/lambda/home?region=us-east-1#/functions/platform-live-api?tab=configure): Function platform-live-api: Python 3.13 on arm64, with the X-Ray active tracing setting under Monitoring and operations tools
- [lambda-role](https://us-east-1.console.aws.amazon.com/iam/home?region=us-east-1#/roles/details/platform-live-api?section=permissions): Role platform-live-api has one inline policy (GetItem and PutItem on the table, key use, own logs, X-Ray) and the permissions boundary platform-live-drill-boundary
- [http-api-routes](https://us-east-1.console.aws.amazon.com/apigateway/main/apis/we3u1mguc3/routes?api=we3u1mguc3&region=us-east-1): HTTP API platform-live-api with GET and PUT /items/{id}, each integrated with the Lambda function and showing AWS_IAM authorization
- [function-log-group](https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#logsV2:log-groups$3FlogGroupNameFilter$3D/aws/lambda/platform-live-api): Log group /aws/lambda/platform-live-api with 1 day retention and the drill KMS key ID shown
