# An AWS Budget: a monthly dollar limit with email or SNS alerts. AWS Budgets watches the account's cost data (which
# lags the real usage by hours) and notifies when spend, or the month-end spend AWS predicts, crosses a percentage
# of the limit. Unlike a CloudWatch alarm it works on money, not metrics, and it never stops anything: it only tells
# a human. Settings that cannot be loosened by a variable:
#   - the budget is monthly and in US dollars,
#   - there is always at least one forecast alert, and at least one place for alerts to go.

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = ["monthly"]
}

locals {
  name = module.labels.names["monthly"]

  # One notification per (type, threshold). Forecast ones come first so the plan reads in the order people think.
  notifications = concat(
    [for t in var.forecast_thresholds : { type = "FORECASTED", threshold = t }],
    [for t in var.actual_thresholds : { type = "ACTUAL", threshold = t }],
  )
}

resource "aws_budgets_budget" "this" {
  name         = local.name
  budget_type  = "COST"
  limit_amount = tostring(var.limit_amount)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_types {
    include_credit  = var.include_credits_and_refunds
    include_refund  = var.include_credits_and_refunds
    include_support = true
    include_tax     = true
  }

  dynamic "cost_filter" {
    for_each = length(var.cost_filter_tags) > 0 ? [1] : []

    content {
      name = "TagKeyValue"
      # The API wants "user:<key>$<value>" for each tag; several values for the filter are ANDed across tag keys.
      values = [for k, v in var.cost_filter_tags : format("user:%s$%s", k, v)]
    }
  }

  dynamic "notification" {
    for_each = local.notifications

    content {
      comparison_operator        = "GREATER_THAN"
      notification_type          = notification.value.type
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      subscriber_email_addresses = var.subscriber_emails
      subscriber_sns_topic_arns  = var.subscriber_sns_topic_arns
    }
  }

  tags = merge(module.labels.tags, { Name = local.name })

  lifecycle {
    precondition {
      condition     = length(var.subscriber_emails) + length(var.subscriber_sns_topic_arns) > 0
      error_message = "Give at least one subscriber_emails address or subscriber_sns_topic_arns topic: a budget alert with no recipient is silent."
    }
  }
}
