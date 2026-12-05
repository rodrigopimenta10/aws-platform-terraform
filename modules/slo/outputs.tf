output "error_budget_ratio" {
  description = "The error budget as a ratio: 0.001 for a 99.9% SLO. The share of requests allowed to fail over the SLO window."
  value       = local.error_budget
}

output "allowed_downtime_minutes" {
  description = "Minutes of total outage the error budget equals over the SLO window (43.2 for 99.9% over 30 days). Handy for explaining the target to non-engineers."
  value       = local.error_budget * var.slo_window_days * 24 * 60
}

output "tier_thresholds" {
  description = "Per tier: the error ratio (burn_rate times the error budget) both windows must reach, the hours the whole budget would last at that burn rate, and the percentage of the budget spent when the long window just fills."
  value = {
    for k, t in var.tiers : k => {
      error_ratio_threshold = t.burn_rate * local.error_budget
      hours_to_exhaustion   = var.slo_window_days * 24 / t.burn_rate
      budget_spent_percent  = t.burn_rate * (t.long_window_minutes / 60) / (var.slo_window_days * 24) * 100
    }
  }
}

output "alarm_names" {
  description = "Names of the composite (notifying) alarms, one per tier, sorted. Empty when create_alarms is false."
  value       = sort([for a in aws_cloudwatch_composite_alarm.tier : a.alarm_name])
}

output "window_alarm_names" {
  description = "Names of the metric alarms that feed the composites, two per tier (<tier>-long and <tier>-short), sorted."
  value       = sort([for a in aws_cloudwatch_metric_alarm.window : a.alarm_name])
}

output "alarm_arns" {
  description = "ARNs of the composite alarms, keyed by tier name."
  value       = { for k, a in aws_cloudwatch_composite_alarm.tier : k => a.arn }
}
