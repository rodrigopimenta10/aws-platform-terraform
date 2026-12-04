# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {}

variables {
  project           = "platform"
  environment       = "dev"
  owner             = "platform-team"
  limit_amount      = 50
  subscriber_emails = ["finops@example.com"]
}

run "budget_is_monthly_cost_in_dollars" {
  command = plan

  assert {
    condition = (
      aws_budgets_budget.this.name == "platform-dev-monthly"
      && aws_budgets_budget.this.budget_type == "COST"
      && aws_budgets_budget.this.time_unit == "MONTHLY"
      && aws_budgets_budget.this.limit_unit == "USD"
      && aws_budgets_budget.this.limit_amount == "50"
    )
    error_message = "A monthly COST budget in USD, named from the labels module, with the limit as a string."
  }

  assert {
    condition     = aws_budgets_budget.this.tags["managed-by"] == "terraform" && aws_budgets_budget.this.tags["Name"] == "platform-dev-monthly"
    error_message = "The budget carries the standard tags and a Name tag."
  }
}

run "default_alerts_are_forecasts_at_80_and_100" {
  command = plan

  assert {
    condition     = length(aws_budgets_budget.this.notification) == 2
    error_message = "Two notifications by default."
  }

  assert {
    condition = alltrue([
      for n in aws_budgets_budget.this.notification :
      n.notification_type == "FORECASTED" && n.comparison_operator == "GREATER_THAN" && n.threshold_type == "PERCENTAGE"
    ])
    error_message = "Default alerts are FORECASTED, GREATER_THAN, in percent."
  }

  assert {
    condition     = toset([for n in aws_budgets_budget.this.notification : n.threshold]) == toset([80, 100])
    error_message = "Thresholds are 80 and 100 percent."
  }

  assert {
    condition     = output.notifications == [{ type = "FORECASTED", threshold = 80 }, { type = "FORECASTED", threshold = 100 }]
    error_message = "The notifications output lists forecast alerts in order."
  }
}

run "every_alert_reaches_every_subscriber" {
  command = plan

  variables {
    subscriber_emails         = ["finops@example.com", "oncall@example.com"]
    subscriber_sns_topic_arns = ["arn:aws:sns:us-east-1:123456789012:platform-dev-budget-alerts"]
  }

  assert {
    condition = alltrue([
      for n in aws_budgets_budget.this.notification :
      length(n.subscriber_email_addresses) == 2 && length(n.subscriber_sns_topic_arns) == 1
    ])
    error_message = "Each notification carries both emails and the topic."
  }
}

run "actual_alerts_can_be_added" {
  command = plan

  variables {
    actual_thresholds = [100]
  }

  assert {
    condition     = length(aws_budgets_budget.this.notification) == 3
    error_message = "Two forecast alerts plus one actual alert."
  }

  assert {
    condition     = length([for n in aws_budgets_budget.this.notification : n if n.notification_type == "ACTUAL" && n.threshold == 100]) == 1
    error_message = "One ACTUAL alert at 100 percent."
  }
}

run "custom_forecast_thresholds" {
  command = plan

  variables {
    forecast_thresholds = [50, 90, 110]
  }

  assert {
    condition     = toset([for n in aws_budgets_budget.this.notification : n.threshold]) == toset([50, 90, 110])
    error_message = "Custom thresholds replace the defaults, and may exceed 100."
  }
}

run "no_tag_filter_means_whole_account" {
  command = plan

  assert {
    condition     = length(aws_budgets_budget.this.cost_filter) == 0
    error_message = "No cost filter unless tags are given."
  }
}

run "tag_filter_uses_the_api_format" {
  command = plan

  variables {
    cost_filter_tags = { project = "platform" }
  }

  assert {
    condition     = one(aws_budgets_budget.this.cost_filter).name == "TagKeyValue" && contains(one(aws_budgets_budget.this.cost_filter).values, "user:project$platform")
    error_message = "Tag filters are sent as TagKeyValue with user:<key>$<value>."
  }
}

run "credits_are_excluded_by_default" {
  command = plan

  assert {
    condition     = one(aws_budgets_budget.this.cost_types).include_credit == false && one(aws_budgets_budget.this.cost_types).include_refund == false
    error_message = "Credits and refunds do not reduce the budgeted spend unless asked."
  }
}

run "credits_can_be_included" {
  command = plan

  variables {
    include_credits_and_refunds = true
  }

  assert {
    condition     = one(aws_budgets_budget.this.cost_types).include_credit == true && one(aws_budgets_budget.this.cost_types).include_refund == true
    error_message = "The switch turns both on."
  }
}

run "sns_topic_alone_is_enough" {
  command = plan

  variables {
    subscriber_emails         = []
    subscriber_sns_topic_arns = ["arn:aws:sns:us-east-1:123456789012:platform-dev-budget-alerts"]
  }

  assert {
    condition     = length(aws_budgets_budget.this.notification) == 2
    error_message = "A topic without emails is a valid recipient."
  }
}

run "no_subscriber_is_refused" {
  command = plan

  variables {
    subscriber_emails = []
  }

  expect_failures = [aws_budgets_budget.this]
}

run "zero_limit_is_refused" {
  command = plan

  variables {
    limit_amount = 0
  }

  expect_failures = [var.limit_amount]
}

run "empty_forecast_list_is_refused" {
  command = plan

  variables {
    forecast_thresholds = []
  }

  expect_failures = [var.forecast_thresholds]
}

run "duplicate_thresholds_are_refused" {
  command = plan

  variables {
    actual_thresholds = [100, 100]
  }

  expect_failures = [var.actual_thresholds]
}

run "bad_email_is_refused" {
  command = plan

  variables {
    subscriber_emails = ["not-an-email"]
  }

  expect_failures = [var.subscriber_emails]
}

run "bad_topic_arn_is_refused" {
  command = plan

  variables {
    subscriber_sns_topic_arns = ["platform-dev-budget-alerts"]
  }

  expect_failures = [var.subscriber_sns_topic_arns]
}
