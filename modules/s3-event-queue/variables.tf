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
  description = "Short name (lowercase letters, digits, hyphens). The bucket is <project>-<environment>-<name>-<account id>-<region> and the queue <project>-<environment>-<name>-events."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,19}$", var.name)) && !endswith(var.name, "-")
    error_message = "name must be 1-20 characters: lowercase letters, digits and hyphens, starting with a letter and not ending with a hyphen."
  }

  # Bucket names are capped at 63 characters and the module appends a 12-digit account ID, the region and hyphens.
  validation {
    condition     = length("${var.project}-${var.environment}-${var.name}") <= 35
    error_message = "project, environment and name together (joined by hyphens) must fit in 35 characters, so the full bucket name stays under S3's 63-character limit."
  }
}

variable "kms_key_arn" {
  description = "ARN of the customer-managed KMS key that encrypts the bucket and both queues (see modules/kms). The key must let s3.amazonaws.com use it (service_grants = { S3 = { service = \"s3.amazonaws.com\" } }), because S3 encrypts every message it sends."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "events" {
  description = "S3 event types that send a message, for example s3:ObjectCreated:* or s3:ObjectRemoved:*."
  type        = list(string)
  default     = ["s3:ObjectCreated:*"]

  validation {
    condition     = length(var.events) > 0 && alltrue([for e in var.events : can(regex("^s3:[A-Za-z]+:[A-Za-z*]+$", e))])
    error_message = "events must be a non-empty list of S3 event types such as s3:ObjectCreated:*."
  }
}

variable "filter_prefix" {
  description = "Only keys that start with this prefix send a message (for example uploads/). Empty means every key."
  type        = string
  default     = ""
}

variable "filter_suffix" {
  description = "Only keys that end with this suffix send a message (for example .csv). Empty means every key."
  type        = string
  default     = ""
}

variable "force_destroy" {
  description = "Allow terraform destroy to delete the bucket even when it holds objects. Leave false; drill stacks turn it on so they can be destroyed."
  type        = bool
  default     = false
}

variable "max_receive_count" {
  description = "How many times a message may be received before it moves to the dead-letter queue (see modules/queue)."
  type        = number
  default     = 5
}

variable "visibility_timeout_seconds" {
  description = "How long a received message stays hidden from other consumers (see modules/queue)."
  type        = number
  default     = 30
}

variable "alarm_actions" {
  description = "ARNs notified when the dead-letter queue alarm fires (see modules/queue)."
  type        = list(string)
  default     = []
}

variable "restrict_dlq_redrive" {
  description = "Passed to modules/queue. Leave true; false exists only for Moto."
  type        = bool
  default     = true
}

variable "create_dlq_alarm" {
  description = "Passed to modules/queue. Leave true; false exists only for Moto."
  type        = bool
  default     = true
}

variable "enforce_tls" {
  description = "Attach a bucket policy that denies requests not sent over HTTPS. Leave it true. It exists as a switch only because Moto, the local emulator the integration test uses, enforces that policy and the test talks to it over plain HTTP; the unit tests cover the policy."
  type        = bool
  default     = true
}
