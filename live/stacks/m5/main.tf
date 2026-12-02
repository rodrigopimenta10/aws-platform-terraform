# Live-drill stack "m5": the milestone 5 application modules, applied for real for the length of a drill, then
# destroyed. Started only by .github/workflows/live-drill.yml. It grows with each M5 roadmap item;
# M5.1 adds one SQS queue with its dead-letter queue and depth alarm, encrypted with a drill KMS key;
# M5.2 adds one DynamoDB table with its own drill key;
# M5.3 adds the HTTP API and the Lambda function in front of that table, with a third drill key and an IAM role;
# M5.4 adds an S3 bucket that sends object-created events to its own queue, with a fourth drill key.
#
# Cost: SQS charges per request (the first million a month are free) and the drill sends none. A CloudWatch
# alarm is about $0.10 a month prorated by the hour. The KMS key bills about $1 a month prorated by the hour
# (a fraction of a cent for a drill) and is scheduled for deletion after 7 days. The DynamoDB table is on-demand:
# it bills per request and per GB stored, and the drill sends no requests. Point-in-time recovery adds a
# per-GB charge on an empty table, so nothing. Lambda and API Gateway HTTP APIs bill per request and the drill
# sends none; the two log groups store nothing. The bucket bills per GB stored and per request and the drill puts nothing in it. Four keys are about $4 a month prorated. A drill costs well under a cent.

locals {
  stack = "m5"

  # The names modules/api-lambda gives its log groups, built here because the key policy has to name them and the
  # module needs the key, so reading them back from the module would be a dependency cycle.
  api_name            = "platform-live-api"
  function_log_group  = "/aws/lambda/${local.api_name}"
  access_log_group    = "/aws/apigateway/${local.api_name}"
  log_group_arn_start = "arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:"
}

data "aws_caller_identity" "current" {}

module "labels" {
  source = "../../../modules/labels"

  project     = "platform"
  environment = "live"
  owner       = var.owner

  # live-stack lets the workflow find anything this stack left behind with one tag lookup after destroy.
  extra_tags = { "live-stack" = local.stack }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = module.labels.tags
  }
}

module "kms_queue" {
  source = "../../../modules/kms"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  purpose     = "queue"
  description = "Drill key: encrypts the platform-live-orders queue and its dead-letter queue"

  deletion_window_in_days = 7
}

# After 3 failed receives a message moves to platform-live-orders-dlq, and one message there raises the alarm.
# No alarm actions: nobody should be paged by a drill.
module "queue" {
  source = "../../../modules/queue"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  name        = "orders"
  kms_key_arn = module.kms_queue.key_arn

  max_receive_count = 3
}

module "kms_table" {
  source = "../../../modules/kms"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  purpose     = "table"
  description = "Drill key: encrypts the platform-live-items DynamoDB table"

  deletion_window_in_days = 7
}

# On-demand billing, PITR and TTL come from the module. Deletion protection is off only because a drill must be
# able to destroy the table; the module default is on.
module "table" {
  source = "../../../modules/table"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  name        = "items"
  kms_key_arn = module.kms_table.key_arn

  deletion_protection_enabled = false
}

module "kms_api" {
  source = "../../../modules/kms"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  purpose     = "api"
  description = "Drill key: encrypts the platform-live-api function's environment and its two log groups"

  # CloudWatch Logs may use the key only for the two log groups below, one statement each because an encryption
  # context key can hold one value.
  service_grants = {
    FunctionLogs = {
      service            = "logs.${var.region}.amazonaws.com"
      encryption_context = { "aws:logs:arn" = "${local.log_group_arn_start}${local.function_log_group}" }
    }
    AccessLogs = {
      service            = "logs.${var.region}.amazonaws.com"
      encryption_context = { "aws:logs:arn" = "${local.log_group_arn_start}${local.access_log_group}" }
    }
  }

  deletion_window_in_days = 7
}

# An HTTP API (GET and PUT /items/{id}, signed requests only) and the Lambda function behind it. The function's
# role carries the drill's permissions boundary, otherwise the drill role cannot create it. kms_api encrypts the
# function's environment and the logs; the table has its own key (kms_table), so the role is given both. Logs are
# kept 1 day: a drill leaves nothing worth keeping.
module "api" {
  source = "../../../modules/api-lambda"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  name        = "api"

  table_name               = module.table.table_name
  table_arn                = module.table.table_arn
  table_hash_key           = module.table.hash_key
  table_ttl_attribute_name = module.table.ttl_attribute_name
  item_ttl_seconds         = 3600
  table_kms_key_arn        = module.kms_table.key_arn
  kms_key_arn              = module.kms_api.key_arn
  permissions_boundary     = var.permissions_boundary_arn

  log_retention_in_days = 1
}

module "kms_uploads" {
  source = "../../../modules/kms"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  purpose     = "uploads"
  description = "Drill key: encrypts the platform-live-uploads bucket and its event queue"

  # S3 encrypts every notification message it sends with the queue's key.
  service_grants = {
    S3 = { service = "s3.amazonaws.com" }
  }

  deletion_window_in_days = 7
}

# A bucket that sends a message to platform-live-uploads-events for every object created under incoming/.
# force_destroy lets the drill remove the bucket; nothing is uploaded.
module "uploads" {
  source = "../../../modules/s3-event-queue"

  project       = "platform"
  environment   = "live"
  owner         = var.owner
  name          = "uploads"
  kms_key_arn   = module.kms_uploads.key_arn
  filter_prefix = "incoming/"

  force_destroy     = true
  max_receive_count = 3
}
