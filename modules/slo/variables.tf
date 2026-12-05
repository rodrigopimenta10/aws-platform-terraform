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

variable "name" {
  description = "Name of the objective, used in alarm names: <project>-<environment>-<name>-<tier>. Lowercase letters, digits and hyphens."
  type        = string
  default     = "api-availability"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "name must be 3 to 32 characters: lowercase letters, digits and hyphens, starting with a letter and not ending in a hyphen."
  }
}

variable "api_id" {
  description = "ID of the API Gateway HTTP API whose availability is measured (modules/api-lambda output api_id)."
  type        = string

  validation {
    condition     = length(var.api_id) > 0
    error_message = "api_id must not be empty."
  }
}

variable "slo_target_percent" {
  description = "Availability objective as a percentage of requests that must succeed over the SLO window, for example 99.9. The error budget is 100 minus this."
  type        = number
  default     = 99.9

  validation {
    condition     = var.slo_target_percent >= 90 && var.slo_target_percent < 100
    error_message = "slo_target_percent must be at least 90 and below 100: 100 leaves no error budget, so every alarm threshold would be zero."
  }
}

variable "slo_window_days" {
  description = "Length of the SLO window in days. Burn rates in the tiers are relative to it: a burn rate of 1 spends exactly the whole budget in this many days. Used for the documentation in alarm descriptions and the budget_consumed output; the thresholds themselves depend only on the target and the burn rate."
  type        = number
  default     = 30

  validation {
    condition     = var.slo_window_days >= 1 && var.slo_window_days <= 90 && floor(var.slo_window_days) == var.slo_window_days
    error_message = "slo_window_days must be a whole number from 1 to 90."
  }
}

variable "tiers" {
  description = <<-EOT
    Burn-rate alarm tiers, keyed by a short name (used in the alarm name). Each tier fires only when the error
    ratio is above burn_rate times the error budget over BOTH its long and its short window (a composite alarm
    ANDs two metric alarms). The long window proves the problem is big enough to matter, the short one proves it is
    still happening. The defaults are the page-and-ticket set from Google's SRE Workbook: 14.4x over 1h/5m (2% of a
    30-day budget gone in an hour), 6x over 6h/30m (5% in six hours) and 3x over 1d/2h (10% in a day).
    Windows are in minutes; CloudWatch alarms accept periods of 1 to 1440 minutes, in whole minutes.
  EOT
  type = map(object({
    burn_rate            = number
    long_window_minutes  = number
    short_window_minutes = number
  }))
  default = {
    fast   = { burn_rate = 14.4, long_window_minutes = 60, short_window_minutes = 5 }
    medium = { burn_rate = 6, long_window_minutes = 360, short_window_minutes = 30 }
    slow   = { burn_rate = 3, long_window_minutes = 1440, short_window_minutes = 120 }
  }

  validation {
    condition     = length(var.tiers) > 0 && alltrue([for k, t in var.tiers : can(regex("^[a-z][a-z0-9]{0,15}$", k))])
    error_message = "tiers needs at least one entry, and each key must be 1 to 16 lowercase letters or digits."
  }

  validation {
    condition = alltrue([
      for k, t in var.tiers : t.burn_rate > 1
      && floor(t.long_window_minutes) == t.long_window_minutes && floor(t.short_window_minutes) == t.short_window_minutes
      && t.short_window_minutes >= 1 && t.long_window_minutes <= 1440
      && t.short_window_minutes < t.long_window_minutes
    ])
    error_message = "Each tier needs burn_rate above 1, whole-minute windows between 1 and 1440, and a short window shorter than the long one."
  }

  validation {
    condition     = alltrue([for k, t in var.tiers : t.burn_rate * (100 - var.slo_target_percent) / 100 < 1])
    error_message = "A tier's threshold (burn_rate times the error budget) must stay below 1, or the alarm could never fire. Lower its burn_rate or raise slo_target_percent."
  }
}

variable "alarm_actions" {
  description = "ARNs (usually SNS topics, such as modules/observability's topic_arn) notified when a tier fires and again when it clears. Empty creates silent alarms you can only see in the console."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.alarm_actions) <= 5 && alltrue([for a in var.alarm_actions : can(regex("^arn:", a))])
    error_message = "alarm_actions takes at most 5 ARNs, each starting with arn:."
  }
}

variable "create_alarms" {
  description = "Set false to skip every alarm. Moto cannot create CloudWatch alarms, so its integration test passes false."
  type        = bool
  default     = true
}
