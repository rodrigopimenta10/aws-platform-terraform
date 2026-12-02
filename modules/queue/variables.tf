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
  description = "Short queue name (lowercase letters, digits, hyphens). The queue is called <project>-<environment>-<name> and its dead-letter queue <project>-<environment>-<name>-dlq."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.name)) && !endswith(var.name, "-dlq")
    error_message = "name must be 1-30 characters: lowercase letters, digits and hyphens, starting with a letter, and must not end in -dlq (the module adds that suffix)."
  }
}

variable "kms_key_arn" {
  description = "ARN of the customer-managed KMS key that encrypts both queues (see modules/kms). Required: the module offers no unencrypted or AWS-owned-key option. Producers need kms:GenerateDataKey and consumers kms:Decrypt on this key."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "visibility_timeout_seconds" {
  description = "How long a received message stays hidden from other consumers (0 to 43200). Set it to at least six times your consumer's processing time; for a Lambda consumer AWS recommends six times the function timeout."
  type        = number
  default     = 30

  validation {
    condition     = var.visibility_timeout_seconds >= 0 && var.visibility_timeout_seconds <= 43200 && floor(var.visibility_timeout_seconds) == var.visibility_timeout_seconds
    error_message = "visibility_timeout_seconds must be a whole number from 0 to 43200 (12 hours)."
  }
}

variable "message_retention_seconds" {
  description = "How long the main queue keeps a message nobody deleted (60 to 1209600, default 4 days)."
  type        = number
  default     = 345600

  validation {
    condition     = var.message_retention_seconds >= 60 && var.message_retention_seconds <= 1209600 && floor(var.message_retention_seconds) == var.message_retention_seconds
    error_message = "message_retention_seconds must be a whole number from 60 to 1209600 (14 days)."
  }
}

variable "dlq_message_retention_seconds" {
  description = "How long the dead-letter queue keeps a message (60 to 1209600, default 14 days). Keep it at least as long as message_retention_seconds: the retention clock does not restart when a message moves."
  type        = number
  default     = 1209600

  validation {
    condition     = var.dlq_message_retention_seconds >= 60 && var.dlq_message_retention_seconds <= 1209600 && floor(var.dlq_message_retention_seconds) == var.dlq_message_retention_seconds
    error_message = "dlq_message_retention_seconds must be a whole number from 60 to 1209600 (14 days)."
  }

  validation {
    condition     = var.dlq_message_retention_seconds >= var.message_retention_seconds
    error_message = "dlq_message_retention_seconds must be at least message_retention_seconds, or messages could expire the moment they reach the dead-letter queue."
  }
}

variable "max_receive_count" {
  description = "How many times a message may be received before SQS moves it to the dead-letter queue (1 to 1000). 1 sends a message to the DLQ after its first failure; 3 to 5 tolerates transient errors."
  type        = number
  default     = 5

  validation {
    condition     = var.max_receive_count >= 1 && var.max_receive_count <= 1000 && floor(var.max_receive_count) == var.max_receive_count
    error_message = "max_receive_count must be a whole number from 1 to 1000."
  }
}

variable "dlq_alarm_threshold" {
  description = "The alarm fires when the dead-letter queue holds at least this many visible messages (1 or more). The default of 1 means any failed message pages someone."
  type        = number
  default     = 1

  validation {
    condition     = var.dlq_alarm_threshold >= 1 && floor(var.dlq_alarm_threshold) == var.dlq_alarm_threshold
    error_message = "dlq_alarm_threshold must be a whole number of at least 1."
  }
}

variable "alarm_actions" {
  description = "ARNs notified (for example an SNS topic) when the DLQ alarm goes to ALARM. Empty means the alarm only changes state."
  type        = list(string)
  default     = []
}

variable "ok_actions" {
  description = "ARNs notified when the DLQ alarm returns to OK."
  type        = list(string)
  default     = []
}

variable "restrict_dlq_redrive" {
  description = "Attach a redrive allow policy so only the main queue may use the dead-letter queue as its target. Leave it true. It exists as a switch only because Moto, the local emulator the integration tests use, cannot apply that policy; the unit tests cover it."
  type        = bool
  default     = true
}

variable "create_dlq_alarm" {
  description = "Create the CloudWatch alarm on the dead-letter queue's depth. Leave it true. It exists as a switch only because Moto 5.2.5, the local emulator the integration tests use, cannot answer the AWS provider's PutMetricAlarm call; the unit tests cover the alarm."
  type        = bool
  default     = true
}

variable "s3_source_bucket_arns" {
  description = "ARNs of S3 buckets allowed to send event notifications to the main queue (see modules/s3-event-queue). Empty means no service may send. The KMS key must also let s3.amazonaws.com use it (kms_key service_grants), or S3 cannot write encrypted messages."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.s3_source_bucket_arns : can(regex("^arn:[a-z-]+:s3:::[a-z0-9][a-z0-9.-]{2,62}$", a))])
    error_message = "Each s3_source_bucket_arns entry must be a bucket ARN (arn:aws:s3:::bucket-name), without a /key suffix."
  }
}
