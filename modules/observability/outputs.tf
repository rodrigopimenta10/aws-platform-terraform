output "topic_arn" {
  description = "ARN of the alerts SNS topic. Pass it as alarm_actions to other modules (for example modules/queue) so their alarms notify the same place."
  value       = aws_sns_topic.alerts.arn
}

output "topic_name" {
  description = "Name of the alerts topic, <project>-<environment>-<name>-alerts."
  value       = aws_sns_topic.alerts.name
}

output "dashboard_name" {
  description = "Name of the CloudWatch dashboard, <project>-<environment>-<name> (null when create_dashboard is false)."
  value       = one(aws_cloudwatch_dashboard.this[*].dashboard_name)
}

output "dashboard_body" {
  description = "The dashboard's JSON body, for tests and review (the body is built even when create_dashboard is false)."
  value       = jsonencode({ widgets = local.widgets })
}

output "alarm_names" {
  description = "Names of the alarms this module created, sorted."
  value       = sort([for a in aws_cloudwatch_metric_alarm.this : a.alarm_name])
}

output "alarm_arns" {
  description = "ARNs of the alarms this module created, keyed by alarm key (api_5xx, api_latency_p99, lambda_errors, lambda_throttles, lambda_duration_p99, queue_age, eks_failed_nodes)."
  value       = { for k, a in aws_cloudwatch_metric_alarm.this : k => a.arn }
}
