# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
}

override_resource {
  target          = aws_sns_topic.alerts
  override_during = plan
  values = {
    arn = "arn:aws:sns:us-east-1:123456789012:platform-dev-platform-alerts"
  }
}

variables {
  project          = "platform"
  environment      = "dev"
  owner            = "platform-team"
  kms_key_arn      = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  api_id           = "abc123"
  function_name    = "platform-dev-api"
  queue_name       = "platform-dev-orders"
  dlq_name         = "platform-dev-orders-dlq"
  eks_cluster_name = "platform-dev"
}

run "topic_is_named_encrypted_and_locked_down" {
  command = plan

  assert {
    condition     = aws_sns_topic.alerts.name == "platform-dev-platform-alerts" && aws_sns_topic.alerts.kms_master_key_id == var.kms_key_arn
    error_message = "The topic is <project>-<environment>-<name>-alerts and uses the customer-managed key."
  }

  assert {
    condition = (
      length(data.aws_iam_policy_document.alerts.statement) == 2
      && contains(one(one([for s in data.aws_iam_policy_document.alerts.statement : s if s.sid == "AllowAlarmsToPublish"]).principals).identifiers, "cloudwatch.amazonaws.com")
      && one([for s in data.aws_iam_policy_document.alerts.statement : s if s.sid == "DenyInsecureTransport"]).effect == "Deny"
    )
    error_message = "The topic policy allows only CloudWatch to publish and denies plain HTTP."
  }

  assert {
    condition = contains(
      flatten([for c in one([for s in data.aws_iam_policy_document.alerts.statement : s if s.sid == "AllowAlarmsToPublish"]).condition : c.values]),
      "arn:aws:cloudwatch:us-east-1:123456789012:alarm:platform-dev-*"
    )
    error_message = "Publishing is limited by SourceArn to this account's alarms named <project>-<environment>-*."
  }
}

run "every_workload_gets_its_alarms" {
  command = plan

  assert {
    condition = output.alarm_names == tolist([
      "platform-dev-platform-api-5xx",
      "platform-dev-platform-api-latency-p99",
      "platform-dev-platform-eks-failed-nodes",
      "platform-dev-platform-lambda-duration-p99",
      "platform-dev-platform-lambda-errors",
      "platform-dev-platform-lambda-throttles",
      "platform-dev-platform-queue-age",
    ])
    error_message = "Seven alarms: two for the API, three for Lambda, one for the queue, one for EKS."
  }

  assert {
    condition = alltrue([
      for a in aws_cloudwatch_metric_alarm.this :
      a.treat_missing_data == "notBreaching" && a.period == 300 && a.evaluation_periods == 2 && a.comparison_operator == "GreaterThanOrEqualToThreshold"
    ])
    error_message = "Alarms use five-minute periods, two in a row, and treat missing data as healthy."
  }

  assert {
    condition = alltrue([
      for a in aws_cloudwatch_metric_alarm.this :
      length(a.alarm_actions) == 1 && length(a.ok_actions) == 1
    ])
    error_message = "Every alarm notifies the topic when it fires and when it clears."
  }
}

run "latency_and_duration_alarms_use_p99" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.this["api_latency_p99"].extended_statistic == "p99"
      && aws_cloudwatch_metric_alarm.this["lambda_duration_p99"].extended_statistic == "p99"
      && aws_cloudwatch_metric_alarm.this["api_latency_p99"].statistic == null
    )
    error_message = "Latency and duration alarms use the 99th percentile, not the average."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.this["lambda_duration_p99"].threshold == 8000
    error_message = "Default: 80% of a 10 second timeout is 8000 ms."
  }
}

run "thresholds_follow_variables" {
  command = plan

  variables {
    function_timeout_seconds    = 20
    duration_alarm_ratio        = 0.5
    api_5xx_threshold           = 10
    queue_age_threshold_seconds = 60
    evaluation_periods          = 3
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.this["lambda_duration_p99"].threshold == 10000
      && aws_cloudwatch_metric_alarm.this["api_5xx"].threshold == 10
      && aws_cloudwatch_metric_alarm.this["queue_age"].threshold == 60
      && aws_cloudwatch_metric_alarm.this["queue_age"].evaluation_periods == 3
    )
    error_message = "Thresholds and evaluation periods come from the variables."
  }
}

run "dashboard_has_a_row_per_workload" {
  command = plan

  assert {
    condition     = length(jsondecode(output.dashboard_body).widgets) == 12
    error_message = "Four workloads: four title widgets and two charts each is twelve widgets."
  }

  assert {
    condition = alltrue([
      for w in jsondecode(output.dashboard_body).widgets :
      w.x >= 0 && w.x + w.width <= 24
    ])
    error_message = "Every widget fits inside the 24-column grid."
  }

  assert {
    condition     = length(distinct([for w in jsondecode(output.dashboard_body).widgets : "${w.x},${w.y}"])) == 12
    error_message = "No two widgets share a position."
  }

  assert {
    condition = alltrue([
      for w in jsondecode(output.dashboard_body).widgets : w.type == "text" || w.properties.region == "us-east-1"
    ])
    error_message = "Charts read the region the module is applied in."
  }

  assert {
    condition     = output.dashboard_name == "platform-dev-platform"
    error_message = "The dashboard is <project>-<environment>-<name>."
  }
}

run "dlq_is_charted_next_to_the_queue" {
  command = plan

  assert {
    condition = anytrue([
      for w in jsondecode(output.dashboard_body).widgets :
      try(w.properties.metrics[1][3] == "platform-dev-orders-dlq", false)
    ])
    error_message = "The depth chart draws both the queue and its dead-letter queue."
  }
}

run "only_named_workloads_are_included" {
  command = plan

  variables {
    function_name    = null
    queue_name       = null
    dlq_name         = null
    eks_cluster_name = null
  }

  assert {
    condition     = output.alarm_names == tolist(["platform-dev-platform-api-5xx", "platform-dev-platform-api-latency-p99"])
    error_message = "With only api_id set, only the two API alarms exist."
  }

  assert {
    condition     = length(jsondecode(output.dashboard_body).widgets) == 3
    error_message = "One workload gives a title and two charts."
  }
}

run "nothing_to_watch_still_gives_a_topic" {
  command = plan

  variables {
    api_id           = null
    function_name    = null
    queue_name       = null
    dlq_name         = null
    eks_cluster_name = null
  }

  assert {
    condition     = length(output.alarm_names) == 0 && length(jsondecode(output.dashboard_body).widgets) == 0
    error_message = "With no workloads there are no alarms and an empty dashboard, but the topic exists for other modules to use."
  }
}

run "email_subscriptions" {
  command = plan

  variables {
    email_endpoints = ["oncall@example.com", "team@example.com"]
  }

  assert {
    condition     = length(aws_sns_topic_subscription.email) == 2 && alltrue([for s in aws_sns_topic_subscription.email : s.protocol == "email"])
    error_message = "One email subscription per address."
  }
}

run "rejects_alias_instead_of_key_arn" {
  command = plan

  variables {
    kms_key_arn = "arn:aws:kms:us-east-1:123456789012:alias/platform"
  }

  expect_failures = [var.kms_key_arn]
}

run "rejects_bad_email" {
  command = plan

  variables {
    email_endpoints = ["not-an-email"]
  }

  expect_failures = [var.email_endpoints]
}

run "rejects_bad_ratio" {
  command = plan

  variables {
    duration_alarm_ratio = 1.5
  }

  expect_failures = [var.duration_alarm_ratio]
}

run "rejects_fractional_evaluation_periods" {
  command = plan

  variables {
    evaluation_periods = 2.5
  }

  expect_failures = [var.evaluation_periods]
}

run "alarms_can_be_switched_off" {
  command = plan

  variables {
    create_alarms = false
  }

  assert {
    condition     = length(output.alarm_names) == 0 && length(aws_cloudwatch_dashboard.this) == 1
    error_message = "create_alarms = false removes the alarms and keeps the dashboard."
  }
}

run "dashboard_can_be_switched_off" {
  command = plan

  variables {
    create_dashboard = false
  }

  assert {
    condition     = length(aws_cloudwatch_dashboard.this) == 0 && output.dashboard_name == null && length(output.alarm_names) == 7
    error_message = "create_dashboard = false removes only the dashboard."
  }
}
