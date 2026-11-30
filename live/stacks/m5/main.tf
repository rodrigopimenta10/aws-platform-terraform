# Live-drill stack "m5": the milestone 5 application modules, applied for real for the length of a drill, then
# destroyed. Started only by .github/workflows/live-drill.yml. It grows with each M5 roadmap item;
# M5.1 adds one SQS queue with its dead-letter queue and depth alarm, encrypted with a drill KMS key;
# M5.2 adds one DynamoDB table with its own drill key.
#
# Cost: SQS charges per request (the first million a month are free) and the drill sends none. A CloudWatch
# alarm is about $0.10 a month prorated by the hour. The KMS key bills about $1 a month prorated by the hour
# (a fraction of a cent for a drill) and is scheduled for deletion after 7 days. The DynamoDB table is on-demand:
# it bills per request and per GB stored, and the drill sends no requests. Point-in-time recovery adds a
# per-GB charge on an empty table, so nothing. Two keys are about $2 a month prorated. A drill costs well under a cent.

locals {
  stack = "m5"
}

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
