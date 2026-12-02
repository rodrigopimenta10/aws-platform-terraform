output "bucket_name" {
  description = "Name of the bucket that sends the notifications."
  value       = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  description = "ARN of the bucket, for IAM policies that let producers write to it."
  value       = aws_s3_bucket.this.arn
}

output "queue_url" {
  description = "URL of the queue that receives the notifications, what ReceiveMessage takes."
  value       = module.queue.queue_url
}

output "queue_arn" {
  description = "ARN of the queue that receives the notifications, for the consumer's IAM policy."
  value       = module.queue.queue_arn
}

output "dlq_arn" {
  description = "ARN of the dead-letter queue behind the notification queue."
  value       = module.queue.dlq_arn
}

output "dlq_alarm_name" {
  description = "Name of the dead-letter queue depth alarm (null when create_dlq_alarm is false)."
  value       = module.queue.dlq_alarm_name
}

output "queue_policy_json" {
  description = "The access policy on the notification queue: TLS only, plus S3 allowed to send from this bucket."
  value       = module.queue.queue_policy_json
}
