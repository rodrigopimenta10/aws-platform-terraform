variable "project" {
  description = "Short project name, passed to the labels module (see modules/labels)."
  type        = string
}

variable "environment" {
  description = "Deployment environment: dev, staging, prod or live. Validated by the labels module."
  type        = string
}

variable "owner" {
  description = "Team or person responsible, used for the owner tag. Validated by the labels module."
  type        = string
}

variable "limit_amount" {
  description = "Monthly spending limit in US dollars, for example 50 for $50. Alerts are percentages of this number."
  type        = number

  validation {
    condition     = var.limit_amount > 0 && var.limit_amount <= 1000000
    error_message = "limit_amount must be greater than 0 and at most 1000000 (dollars per month)."
  }
}

variable "forecast_thresholds" {
  description = "Percentages of the limit at which to alert when AWS FORECASTS the month's total spend will reach them. Default 80 and 100: a warning with time to react, then a \"you are going to overspend\" alert. Forecast alerts need some usage history in the account (AWS asks for about five weeks), so a brand-new account stays quiet at first."
  type        = list(number)
  default     = [80, 100]

  validation {
    condition     = length(var.forecast_thresholds) > 0 && alltrue([for t in var.forecast_thresholds : t > 0 && t <= 1000]) && length(distinct(var.forecast_thresholds)) == length(var.forecast_thresholds)
    error_message = "forecast_thresholds needs at least one percentage, each above 0 and at most 1000, with no duplicates."
  }
}

variable "actual_thresholds" {
  description = "Percentages of the limit at which to alert once ACTUAL spend so far has reached them. Empty by default (the roadmap asks for forecast alerts); add [100] to also hear when the money is really gone. Actual alerts work from day one, unlike forecasts."
  type        = list(number)
  default     = []

  validation {
    condition     = alltrue([for t in var.actual_thresholds : t > 0 && t <= 1000]) && length(distinct(var.actual_thresholds)) == length(var.actual_thresholds)
    error_message = "actual_thresholds must be percentages above 0 and at most 1000, with no duplicates."
  }
}

variable "subscriber_emails" {
  description = "Email addresses that receive each alert. AWS Budgets sends these directly, with no confirmation step. At least one email or one SNS topic is required, otherwise the alert would go nowhere."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.subscriber_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))]) && length(var.subscriber_emails) <= 10
    error_message = "subscriber_emails must be valid email addresses, at most 10 per notification."
  }
}

variable "subscriber_sns_topic_arns" {
  description = "ARNs of SNS topics that receive each alert. The topic's policy must allow budgets.amazonaws.com to sns:Publish, and if the topic is encrypted its KMS key must allow budgets.amazonaws.com to use it (see the README)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.subscriber_sns_topic_arns : can(regex("^arn:[a-z-]+:sns:[a-z0-9-]+:[0-9]{12}:[A-Za-z0-9_-]+$", a))]) && length(var.subscriber_sns_topic_arns) <= 10
    error_message = "subscriber_sns_topic_arns must be SNS topic ARNs (arn:aws:sns:<region>:<account>:<name>), at most 10."
  }
}

variable "cost_filter_tags" {
  description = "Optional: count only resources carrying all of these tags toward the budget, as tag key to value, for example { project = \"platform\" }. Empty means the whole account. The tag keys must be activated as cost allocation tags in the billing console before AWS reports spend by them."
  type        = map(string)
  default     = {}
}

variable "include_credits_and_refunds" {
  description = "Whether credits and refunds reduce the spend the budget sees. Off by default so the budget tracks what the platform would cost at list price, and you notice even while credits hide the bill."
  type        = bool
  default     = false
}
