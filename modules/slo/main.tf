# An availability SLO for an API, watched with multi-window burn-rate alarms.
#
# Vocabulary (Google's SRE books use the same words):
#   - SLI (service level indicator): a measurement of what users feel. Here: the share of API requests that did NOT
#     fail with a 5xx status, from the API Gateway metrics `Count` (all requests) and `5xx` (server errors).
#   - SLO (service level objective): the target for the SLI over a window, for example 99.9% over 30 days.
#   - Error budget: 100% minus the SLO. At 99.9% one request in a thousand may fail, which over 30 days is about
#     43 minutes of total outage.
#   - Burn rate: how fast the budget is being spent. 1 means "exactly on track to use it all by the end of the
#     window"; 14.4 means 14.4 times faster. burn rate = observed error ratio / error budget.
#
# Why not just alarm on "error ratio above X for 5 minutes"? Too noisy for a small blip, too slow for a quiet
# leak. A burn-rate alarm says how much of the budget an incident is costing, so urgency follows cost: a fast
# burn pages, a slow one opens a ticket. Each alarm also needs two windows to agree (a long one to prove it
# matters and a short one to prove it has not already stopped), so it resets minutes after the errors end instead
# of after the whole long window drains.
#
# Per tier this module makes: one metric alarm per window (metric math: error ratio over that window) and one
# composite alarm that is ALARM only while both are. Only the composite notifies anyone.

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name]
}

locals {
  prefix = module.labels.names[var.name]

  error_budget = (100 - var.slo_target_percent) / 100 # 0.001 for 99.9%

  # One entry per metric alarm: <tier>-<long|short>.
  windows = merge([
    for k, t in var.tiers : {
      "${k}-long"  = { tier = k, minutes = t.long_window_minutes, burn_rate = t.burn_rate, label = "long" }
      "${k}-short" = { tier = k, minutes = t.short_window_minutes, burn_rate = t.burn_rate, label = "short" }
    }
  ]...)
}

# Metric alarm for one window. Metric math: "total" and "errors" are the API's own request and 5xx counts summed over
# one period that is as long as the window, and the alarm's expression divides them. IF(total > 0, ..., 0) keeps a
# window with no traffic at an error ratio of 0 instead of dividing by zero: no requests means nobody was failed,
# and a silent API must not page (a dead API is for a synthetic check, not for an SLO built on its own traffic).
resource "aws_cloudwatch_metric_alarm" "window" {
  for_each = var.create_alarms ? local.windows : {}

  alarm_name          = "${local.prefix}-${each.key}"
  alarm_description   = "Error ratio of API ${var.api_id} over the last ${each.value.minutes} minutes is at least ${each.value.burn_rate}x the ${local.error_budget * 100}% error budget of a ${var.slo_target_percent}% SLO (${each.value.label} window of tier ${each.value.tier}). Only the composite alarm ${local.prefix}-${each.value.tier} notifies."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = floor(each.value.burn_rate * local.error_budget * 1e9 + 0.5) / 1e9 # rounded: 99.9 / 100 is not exact in floating point
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "ratio"
    expression  = "IF(total > 0, errors / total, 0)"
    label       = "5xx error ratio"
    return_data = true
  }

  metric_query {
    id = "total"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "Count"
      period      = each.value.minutes * 60
      stat        = "Sum"
      dimensions  = { ApiId = var.api_id }
    }
  }

  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "5xx"
      period      = each.value.minutes * 60
      stat        = "Sum"
      dimensions  = { ApiId = var.api_id }
    }
  }

  tags = module.labels.tags
}

# The tier's alarm: ALARM only while its long and short window alarms both are.
resource "aws_cloudwatch_composite_alarm" "tier" {
  for_each = var.create_alarms ? var.tiers : {}

  alarm_name        = "${local.prefix}-${each.key}"
  alarm_description = "${var.name} SLO (${var.slo_target_percent}% over ${var.slo_window_days} days) is burning its error budget ${each.value.burn_rate}x too fast: at this rate it is gone in ${format("%.1f", var.slo_window_days * 24 / each.value.burn_rate)} hours. Fires when both the ${each.value.long_window_minutes}-minute and ${each.value.short_window_minutes}-minute windows are over the threshold."

  alarm_rule = "ALARM(${aws_cloudwatch_metric_alarm.window["${each.key}-long"].alarm_name}) AND ALARM(${aws_cloudwatch_metric_alarm.window["${each.key}-short"].alarm_name})"

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions

  tags = module.labels.tags
}
