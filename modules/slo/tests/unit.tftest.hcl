# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {}

variables {
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  api_id      = "abc123"
}

run "default_budget_math" {
  command = plan

  assert {
    condition     = abs(output.error_budget_ratio - 0.001) < 0.0000001
    error_message = "A 99.9% SLO leaves an error budget of 0.001."
  }

  assert {
    condition     = abs(output.allowed_downtime_minutes - 43.2) < 0.001
    error_message = "0.1% of 30 days is 43.2 minutes."
  }

  assert {
    condition = (
      abs(output.tier_thresholds["fast"].error_ratio_threshold - 0.0144) < 0.0000001
      && abs(output.tier_thresholds["fast"].budget_spent_percent - 2) < 0.0001
      && abs(output.tier_thresholds["medium"].budget_spent_percent - 5) < 0.0001
      && abs(output.tier_thresholds["slow"].budget_spent_percent - 10) < 0.0001
    )
    error_message = "The default tiers should spend 2%, 5% and 10% of the budget (14.4x for 1h, 6x for 6h, 3x for 1d), and 14.4 x 0.001 = 0.0144."
  }
}

run "three_tiers_make_six_window_alarms_and_three_composites" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.window) == 6 && length(aws_cloudwatch_composite_alarm.tier) == 3
    error_message = "Each tier needs a long and a short metric alarm and one composite."
  }

  assert {
    condition     = output.alarm_names == tolist(["platform-dev-api-availability-fast", "platform-dev-api-availability-medium", "platform-dev-api-availability-slow"])
    error_message = "Composite alarm names follow ADR 0002: <project>-<environment>-<name>-<tier>."
  }
}

run "window_alarm_uses_ratio_over_the_window" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.window["fast-long"].threshold == 0.0144
      && aws_cloudwatch_metric_alarm.window["fast-short"].threshold == 0.0144
      && aws_cloudwatch_metric_alarm.window["fast-long"].comparison_operator == "GreaterThanOrEqualToThreshold"
      && aws_cloudwatch_metric_alarm.window["fast-long"].treat_missing_data == "notBreaching"
    )
    error_message = "Both windows of a tier share one threshold, burn rate times error budget, and silence is not a breach."
  }

  assert {
    condition = (
      one([for q in aws_cloudwatch_metric_alarm.window["fast-long"].metric_query : q.metric[0].period if q.id == "total"]) == 3600
      && one([for q in aws_cloudwatch_metric_alarm.window["fast-short"].metric_query : q.metric[0].period if q.id == "errors"]) == 300
      && one([for q in aws_cloudwatch_metric_alarm.window["slow-long"].metric_query : q.metric[0].period if q.id == "total"]) == 86400
    )
    error_message = "A window's period is its length in seconds, so one datapoint covers the whole window (1h = 3600, 5m = 300, 1d = 86400)."
  }

  assert {
    condition = (
      one([for q in aws_cloudwatch_metric_alarm.window["fast-long"].metric_query : q.expression if q.id == "ratio"]) == "IF(total > 0, errors / total, 0)"
      && one([for q in aws_cloudwatch_metric_alarm.window["fast-long"].metric_query : q.metric[0].metric_name if q.id == "errors"]) == "5xx"
      && one([for q in aws_cloudwatch_metric_alarm.window["fast-long"].metric_query : q.metric[0].metric_name if q.id == "total"]) == "Count"
    )
    error_message = "The SLI is 5xx / Count from AWS/ApiGateway, guarded against a window with no requests."
  }
}

run "composite_needs_both_windows_and_notifies" {
  command = plan

  variables {
    alarm_actions = ["arn:aws:sns:us-east-1:123456789012:platform-dev-platform-alerts"]
  }

  assert {
    condition     = aws_cloudwatch_composite_alarm.tier["fast"].alarm_rule == "ALARM(platform-dev-api-availability-fast-long) AND ALARM(platform-dev-api-availability-fast-short)"
    error_message = "A tier fires only while both its windows are in ALARM."
  }

  assert {
    condition     = length(aws_cloudwatch_composite_alarm.tier["fast"].alarm_actions) == 1 && length(aws_cloudwatch_composite_alarm.tier["fast"].ok_actions) == 1
    error_message = "The composite notifies on ALARM and on OK."
  }

  assert {
    condition     = alltrue([for a in aws_cloudwatch_metric_alarm.window : a.alarm_actions == null || length(a.alarm_actions) == 0])
    error_message = "The window alarms stay silent: only the composite should page, or one incident would send two messages per tier."
  }
}

run "stricter_target_lowers_thresholds" {
  command = plan

  variables {
    slo_target_percent = 99.99
    tiers = {
      page = { burn_rate = 10, long_window_minutes = 60, short_window_minutes = 5 }
    }
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.window) == 2 && abs(aws_cloudwatch_metric_alarm.window["page-long"].threshold - 0.001) < 0.0000001
    error_message = "99.99% leaves a 0.0001 budget, so a 10x burn is an error ratio of 0.001."
  }
}

run "create_alarms_false_makes_none" {
  command = plan

  variables {
    create_alarms = false
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.window) == 0 && length(aws_cloudwatch_composite_alarm.tier) == 0
    error_message = "create_alarms = false should create nothing."
  }
}

run "target_of_100_is_refused" {
  command = plan

  variables {
    slo_target_percent = 100
  }

  expect_failures = [var.slo_target_percent]
}

run "short_window_must_be_shorter" {
  command = plan

  variables {
    tiers = {
      bad = { burn_rate = 10, long_window_minutes = 5, short_window_minutes = 60 }
    }
  }

  expect_failures = [var.tiers]
}

run "threshold_above_one_is_refused" {
  command = plan

  variables {
    slo_target_percent = 90
    tiers = {
      bad = { burn_rate = 14.4, long_window_minutes = 60, short_window_minutes = 5 }
    }
  }

  expect_failures = [var.tiers]
}

run "window_over_a_day_is_refused" {
  command = plan

  variables {
    tiers = {
      bad = { burn_rate = 2, long_window_minutes = 4320, short_window_minutes = 360 }
    }
  }

  expect_failures = [var.tiers]
}

run "bad_name_is_refused" {
  command = plan

  variables {
    name = "API Availability"
  }

  expect_failures = [var.name]
}

run "bad_alarm_action_is_refused" {
  command = plan

  variables {
    alarm_actions = ["not-an-arn"]
  }

  expect_failures = [var.alarm_actions]
}
