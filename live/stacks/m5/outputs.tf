# Read by live/evidence.sh and to fill the console URLs in live/screenshots.yml. Names and key IDs are not
# account identifiers, so they may appear in links (never the account ID, which is part of a queue URL).

output "region" {
  description = "Region the stack was applied in."
  value       = var.region
}

output "tags" {
  description = "Tags every resource gets through the provider's default_tags, including live-stack."
  value       = module.labels.tags
}

output "kms_key_id" {
  description = "ID of the drill KMS key."
  value       = module.kms_queue.key_id
}

output "queue_name" {
  description = "Name of the main queue."
  value       = module.queue.queue_name
}

output "dlq_name" {
  description = "Name of the dead-letter queue."
  value       = module.queue.dlq_name
}

output "dlq_alarm_name" {
  description = "Name of the CloudWatch alarm on the dead-letter queue's depth."
  value       = module.queue.dlq_alarm_name
}

output "table_name" {
  description = "Name of the DynamoDB table."
  value       = module.table.table_name
}

output "function_name" {
  description = "Name of the Lambda function behind the API."
  value       = module.api.function_name
}

output "function_role_name" {
  description = "Name of the function's execution role."
  value       = module.api.role_name
}

output "api_id" {
  description = "ID of the HTTP API."
  value       = module.api.api_id
}

output "api_endpoint" {
  description = "Base URL of the HTTP API. It is not secret: every request must be signed with AWS credentials."
  value       = module.api.api_endpoint
}

output "function_log_group_name" {
  description = "CloudWatch log group of the function."
  value       = module.api.function_log_group_name
}

output "uploads_bucket_name" {
  description = "Name of the bucket that sends object-created events to the uploads queue."
  value       = module.uploads.bucket_name
}

output "uploads_queue_name" {
  description = "Name of the queue that receives the uploads bucket's events."
  value       = "platform-live-uploads-events"
}
