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
  description = "Short name for the dashboard and topic (lowercase letters, digits, hyphens). The dashboard is <project>-<environment>-<name> and the topic <project>-<environment>-<name>-alerts."
  type        = string
  default     = "platform"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.name))
    error_message = "name must be 1-30 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "kms_key_arn" {
  description = "ARN of the customer-managed KMS key that encrypts the alerts topic (see modules/kms). The key must allow cloudwatch.amazonaws.com through service_grants, otherwise alarms cannot publish and the failure is silent."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "email_endpoints" {
  description = "Email addresses subscribed to the alerts topic. Each owner must click the confirmation link AWS emails before anything is delivered. Empty by default, because the topic is the contract; who listens is a deployment choice."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for e in var.email_endpoints : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "Every email_endpoints entry must look like name@example.com."
  }
}

variable "api_id" {
  description = "ID of the API Gateway HTTP API to watch (modules/api-lambda output api_id). null leaves the API out of the dashboard and skips its alarms."
  type        = string
  default     = null
}

variable "function_name" {
  description = "Name of the Lambda function to watch (modules/api-lambda output function_name). null leaves it out."
  type        = string
  default     = null
}

variable "function_timeout_seconds" {
  description = "The function's configured timeout. The duration alarm fires at duration_alarm_ratio of it: a function that routinely takes 80% of its timeout is about to start timing out."
  type        = number
  default     = 10

  validation {
    condition     = var.function_timeout_seconds >= 1 && var.function_timeout_seconds <= 900
    error_message = "function_timeout_seconds must be between 1 and 900."
  }
}

variable "duration_alarm_ratio" {
  description = "Fraction of the function timeout that the p99 duration may reach before the alarm fires (0.1 to 1)."
  type        = number
  default     = 0.8

  validation {
    condition     = var.duration_alarm_ratio >= 0.1 && var.duration_alarm_ratio <= 1
    error_message = "duration_alarm_ratio must be between 0.1 and 1."
  }
}

variable "queue_name" {
  description = "Name of the main SQS queue to watch (modules/queue output queue_name). null leaves queues out."
  type        = string
  default     = null
}

variable "dlq_name" {
  description = "Name of the dead-letter queue, charted next to the main queue (modules/queue output dlq_name). The DLQ alarm itself lives in modules/queue; this only draws it."
  type        = string
  default     = null
}

variable "eks_cluster_name" {
  description = "Name of the EKS cluster to watch (modules/eks output cluster_name). Its charts and alarm read Container Insights metrics, which exist only when the amazon-cloudwatch-observability add-on is installed. null leaves EKS out."
  type        = string
  default     = null
}

variable "api_5xx_threshold" {
  description = "Server errors (HTTP 5xx) in one 5-minute period that raise the API alarm."
  type        = number
  default     = 5

  validation {
    condition     = var.api_5xx_threshold >= 1
    error_message = "api_5xx_threshold must be at least 1."
  }
}

variable "api_latency_p99_ms" {
  description = "p99 end-to-end API latency in milliseconds that raises the alarm. The default is 1000 (one second)."
  type        = number
  default     = 1000

  validation {
    condition     = var.api_latency_p99_ms >= 1
    error_message = "api_latency_p99_ms must be at least 1."
  }
}

variable "lambda_error_threshold" {
  description = "Function errors in one 5-minute period that raise the alarm."
  type        = number
  default     = 3

  validation {
    condition     = var.lambda_error_threshold >= 1
    error_message = "lambda_error_threshold must be at least 1."
  }
}

variable "queue_age_threshold_seconds" {
  description = "Age in seconds of the oldest waiting message that raises the alarm: the queue is not being drained fast enough. Default 300 (5 minutes)."
  type        = number
  default     = 300

  validation {
    condition     = var.queue_age_threshold_seconds >= 1
    error_message = "queue_age_threshold_seconds must be at least 1."
  }
}

variable "eks_failed_node_threshold" {
  description = "Nodes in a failed state that raise the EKS alarm."
  type        = number
  default     = 1

  validation {
    condition     = var.eks_failed_node_threshold >= 1
    error_message = "eks_failed_node_threshold must be at least 1."
  }
}

variable "evaluation_periods" {
  description = "Consecutive 5-minute periods that must breach before an alarm fires (1 to 12). More periods mean fewer false alarms and slower detection."
  type        = number
  default     = 2

  validation {
    condition     = var.evaluation_periods >= 1 && var.evaluation_periods <= 12 && floor(var.evaluation_periods) == var.evaluation_periods
    error_message = "evaluation_periods must be a whole number from 1 to 12."
  }
}

variable "create_alarms" {
  description = "Create the CloudWatch alarms. Leave it true; the switch exists only because Moto cannot answer the provider's PutMetricAlarm call, so the integration test turns it off and the unit tests cover the alarms."
  type        = bool
  default     = true
}

variable "create_dashboard" {
  description = "Create the CloudWatch dashboard. Leave it true; the switch exists only because Moto cannot answer the provider's PutDashboard call (the provider speaks a binary protocol Moto does not), so the integration test turns it off and the unit tests cover the dashboard body."
  type        = bool
  default     = true
}
