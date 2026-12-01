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
  description = "Short API name (lowercase letters, digits, hyphens). The Lambda function and the API are called <project>-<environment>-<name>."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.name))
    error_message = "name must be 1-30 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "table_name" {
  description = "Name of the DynamoDB table the function reads and writes (modules/table output table_name)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{3,255}$", var.table_name))
    error_message = "table_name must be a DynamoDB table name: 3-255 letters, digits, underscores, dots or hyphens."
  }
}

variable "table_arn" {
  description = "ARN of that table (modules/table output table_arn). The function's role may call GetItem and PutItem on exactly this ARN."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:dynamodb:[a-z0-9-]+:[0-9]{12}:table/.+$", var.table_arn))
    error_message = "table_arn must be a DynamoDB table ARN (arn:aws:dynamodb:<region>:<account>:table/<name>)."
  }
}

variable "table_hash_key" {
  description = "Name of the table's partition key attribute (modules/table output hash_key). The function stores the {id} from the URL under this attribute. It must be a string key."
  type        = string
  default     = "id"
}

variable "table_ttl_attribute_name" {
  description = "The table's TTL attribute (modules/table output ttl_attribute_name). Together with item_ttl_seconds it makes the function stamp every stored item with an expiry time. null means items never expire."
  type        = string
  default     = null
}

variable "item_ttl_seconds" {
  description = "How long a stored item lives, in seconds, when table_ttl_attribute_name is set. 0 stores items without an expiry."
  type        = number
  default     = 0

  validation {
    condition     = var.item_ttl_seconds >= 0 && floor(var.item_ttl_seconds) == var.item_ttl_seconds
    error_message = "item_ttl_seconds must be a whole number, 0 or more."
  }
}

variable "table_kms_key_arn" {
  description = "ARN of the customer-managed key that encrypts the table (modules/kms output key_arn). The role gets kms:Decrypt and kms:GenerateDataKey on it: without them every read and write fails with AccessDeniedException even though the DynamoDB permissions look right."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.table_kms_key_arn))
    error_message = "table_kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "kms_key_arn" {
  description = "ARN of a customer-managed key that encrypts the function's environment variables and both log groups. CloudWatch Logs must be allowed to use it (see the README); it may be the same key as table_kms_key_arn."
  type        = string

  validation {
    condition     = can(regex("^arn:[a-z-]+:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN (arn:aws:kms:<region>:<account>:key/<id>), not an alias."
  }
}

variable "permissions_boundary" {
  description = "ARN of the boundary policy that caps the function's role (modules/iam-boundary output policy_arn). Required in practice: the role fails its precondition when this is null."
  type        = string
  default     = null

  validation {
    condition     = var.permissions_boundary == null || can(regex("^arn:[a-z-]+:iam::[0-9]{12}:policy/.+$", coalesce(var.permissions_boundary, "x")))
    error_message = "permissions_boundary must be an IAM policy ARN."
  }
}

variable "runtime" {
  description = "Lambda runtime for the Python function."
  type        = string
  default     = "python3.13"

  validation {
    condition     = can(regex("^python3\\.(1[2-9]|[2-9][0-9])$", var.runtime))
    error_message = "runtime must be a Python 3 runtime such as python3.13."
  }
}

variable "memory_size" {
  description = "Memory in MB, 128 to 10240. Lambda gives CPU in proportion to memory, so a bigger value also runs faster."
  type        = number
  default     = 128

  validation {
    condition     = var.memory_size >= 128 && var.memory_size <= 10240
    error_message = "memory_size must be between 128 and 10240 MB."
  }
}

variable "timeout" {
  description = "Seconds a single invocation may run before Lambda stops it, 1 to 29. The cap is 29 because an HTTP API gives up on the integration after 30 seconds."
  type        = number
  default     = 10

  validation {
    condition     = var.timeout >= 1 && var.timeout <= 29
    error_message = "timeout must be between 1 and 29 seconds."
  }
}

variable "reserved_concurrent_executions" {
  description = "Concurrent executions set aside for (and capped to) this function. null leaves it drawing on the account's shared pool. New accounts have a low account limit, and AWS refuses a reservation that would leave under 100 unreserved, so the default is null; the API's throttling limits are the cap that is always on."
  type        = number
  default     = null

  validation {
    condition     = var.reserved_concurrent_executions == null || coalesce(var.reserved_concurrent_executions, 0) >= 0
    error_message = "reserved_concurrent_executions must be null or 0 or more."
  }
}

variable "log_retention_in_days" {
  description = "Days CloudWatch keeps the function's logs and the API access logs. Must be a value CloudWatch Logs accepts."
  type        = number
  default     = 365

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_in_days)
    error_message = "log_retention_in_days must be one of the values CloudWatch Logs accepts: 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653."
  }
}

variable "throttling_burst_limit" {
  description = "Most requests the API accepts at once before answering 429 Too Many Requests."
  type        = number
  default     = 50

  validation {
    condition     = var.throttling_burst_limit >= 1
    error_message = "throttling_burst_limit must be at least 1."
  }
}

variable "throttling_rate_limit" {
  description = "Steady requests per second the API accepts, per route. Together with the burst limit this caps how hard a caller (or a bug) can hit the function and the table."
  type        = number
  default     = 25

  validation {
    condition     = var.throttling_rate_limit >= 1
    error_message = "throttling_rate_limit must be at least 1."
  }
}
