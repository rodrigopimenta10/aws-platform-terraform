output "queue_url" {
  description = "URL of the main queue, what SendMessage and ReceiveMessage take."
  value       = aws_sqs_queue.this.url
}

output "queue_arn" {
  description = "ARN of the main queue, for IAM policies and event sources (S3 notifications, Lambda event source mappings)."
  value       = aws_sqs_queue.this.arn
}

output "queue_name" {
  description = "Name of the main queue, <project>-<environment>-<name>."
  value       = aws_sqs_queue.this.name
}

output "dlq_url" {
  description = "URL of the dead-letter queue."
  value       = aws_sqs_queue.dlq.url
}

output "dlq_arn" {
  description = "ARN of the dead-letter queue, for IAM policies that let an operator read or redrive it."
  value       = aws_sqs_queue.dlq.arn
}

output "dlq_name" {
  description = "Name of the dead-letter queue, <project>-<environment>-<name>-dlq."
  value       = aws_sqs_queue.dlq.name
}

output "dlq_alarm_arn" {
  description = "ARN of the CloudWatch alarm on the dead-letter queue's depth (null when create_dlq_alarm is false)."
  value       = one(aws_cloudwatch_metric_alarm.dlq_depth[*].arn)
}

output "dlq_alarm_name" {
  description = "Name of the CloudWatch alarm on the dead-letter queue's depth (null when create_dlq_alarm is false)."
  value       = one(aws_cloudwatch_metric_alarm.dlq_depth[*].alarm_name)
}

output "queue_policy_json" {
  description = "The access policy on the main queue (the TLS-only deny, plus the S3 allow when s3_source_bucket_arns is set), for tests and review."
  value       = aws_sqs_queue_policy.main.policy
}
