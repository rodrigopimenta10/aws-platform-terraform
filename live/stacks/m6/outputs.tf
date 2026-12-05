# Read by live/evidence.sh and to fill the console URLs in live/screenshots.yml. Names and key IDs are not
# account identifiers, so they may appear in links (never the account ID, which is part of a topic ARN).

output "region" {
  description = "Region the stack was applied in."
  value       = var.region
}

output "tags" {
  description = "Tags every resource gets through the provider's default_tags, including live-stack."
  value       = module.labels.tags
}

output "kms_key_id" {
  description = "ID of the drill KMS key that encrypts the queues."
  value       = module.kms_queue.key_id
}

output "queue_name" {
  description = "Name of the watched queue."
  value       = module.queue.queue_name
}

output "dashboard_name" {
  description = "Name of the CloudWatch dashboard."
  value       = module.observability.dashboard_name
}

output "topic_name" {
  description = "Name of the alerts SNS topic."
  value       = module.observability.topic_name
}

output "queue_age_alarm_name" {
  description = "Name of the alarm on the age of the oldest message."
  value       = module.observability.alarm_names[0]
}

output "dlq_alarm_name" {
  description = "Name of the DLQ depth alarm from modules/queue, which notifies the shared topic."
  value       = module.queue.dlq_alarm_name
}

output "budget_name" {
  description = "Name of the monthly budget."
  value       = module.budget.budget_name
}

output "budget_topic_name" {
  description = "Name of the SNS topic the budget alerts go to."
  value       = aws_sns_topic.budget.name
}

output "slo_alarm_names" {
  description = "Names of the SLO composite alarms (fast, medium, slow)."
  value       = module.slo.alarm_names
}

output "slo_fast_alarm_name" {
  description = "Name of the fast-burn composite alarm, which the console screenshot searches for."
  value       = module.slo.alarm_names[0]
}
