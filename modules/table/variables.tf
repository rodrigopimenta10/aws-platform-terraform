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
  description = "Short table name (lowercase letters, digits, hyphens). The table is called <project>-<environment>-<name>."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.name))
    error_message = "name must be 1-30 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "kms_key_arn" {
  description = "ARN of the customer-managed KMS key that encrypts the table (see modules/kms). Required: the module offers no AWS-owned-key option. Callers need kms:Decrypt and kms:GenerateDataKey on this key, or reads and writes fail with AccessDenied."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "hash_key" {
  description = "Name of the partition key attribute. DynamoDB hashes it to choose the partition that stores the item, so pick something with many distinct values (a user ID, not a status)."
  type        = string
  default     = "id"

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9_]{0,254}$", var.hash_key))
    error_message = "hash_key must start with a letter and contain only letters, digits and underscores (up to 255 characters)."
  }
}

variable "hash_key_type" {
  description = "Type of the partition key: S (string), N (number) or B (binary)."
  type        = string
  default     = "S"

  validation {
    condition     = contains(["S", "N", "B"], var.hash_key_type)
    error_message = "hash_key_type must be S, N or B."
  }
}

variable "range_key" {
  description = "Name of the optional sort key attribute. With one, many items can share a partition key and are stored sorted by it, which allows range queries. null means a simple primary key."
  type        = string
  default     = null

  validation {
    condition     = var.range_key == null || can(regex("^[A-Za-z][A-Za-z0-9_]{0,254}$", var.range_key))
    error_message = "range_key must be null or start with a letter and contain only letters, digits and underscores (up to 255 characters)."
  }

  validation {
    condition     = var.range_key != var.hash_key
    error_message = "range_key must differ from hash_key."
  }
}

variable "range_key_type" {
  description = "Type of the sort key: S (string), N (number) or B (binary). Ignored when range_key is null."
  type        = string
  default     = "S"

  validation {
    condition     = contains(["S", "N", "B"], var.range_key_type)
    error_message = "range_key_type must be S, N or B."
  }
}

variable "ttl_attribute_name" {
  description = "Attribute holding each item's expiry time as a number of Unix epoch seconds. Items past that time are deleted for free in the background. null turns TTL off."
  type        = string
  default     = "expires_at"

  validation {
    condition     = var.ttl_attribute_name == null || can(regex("^[A-Za-z][A-Za-z0-9_]{0,254}$", var.ttl_attribute_name))
    error_message = "ttl_attribute_name must be null or start with a letter and contain only letters, digits and underscores (up to 255 characters)."
  }
}

variable "pitr_recovery_period_in_days" {
  description = "How far back point-in-time recovery can restore, 1 to 35 days. PITR itself cannot be turned off; the default is the longest window."
  type        = number
  default     = 35

  validation {
    condition     = var.pitr_recovery_period_in_days >= 1 && var.pitr_recovery_period_in_days <= 35 && floor(var.pitr_recovery_period_in_days) == var.pitr_recovery_period_in_days
    error_message = "pitr_recovery_period_in_days must be a whole number from 1 to 35."
  }
}

variable "deletion_protection_enabled" {
  description = "Refuse DeleteTable (and so terraform destroy) until this is set back to false. Leave it true for real data. Throwaway stacks such as the live drill set it to false so they can be destroyed."
  type        = bool
  default     = true
}
