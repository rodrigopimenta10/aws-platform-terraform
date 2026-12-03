# Live-drill stack "m6": the milestone 6 observability modules, applied for real for the length of a drill, then
# destroyed. Started only by .github/workflows/live-drill.yml. It grows with each M6 roadmap item;
# M6.1 adds the CloudWatch dashboard, the alerts topic and the alarms of modules/observability, watching one SQS
# queue (the API, Lambda and EKS parts of the module are covered by its unit tests; the drill keeps the bill and the
# apply time small by watching only what is cheap to create).
#
# Cost: a custom dashboard bills $3 a month prorated by the hour (the first three dashboards of an account are
# free), each alarm about $0.10 a month, SQS bills per request and the drill sends none, an SNS topic with no
# deliveries is free, and the two KMS keys bill about $1 a month each, scheduled for deletion after 7 days.
# A drill costs well under a cent.

locals {
  stack = "m6"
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

module "kms_alerts" {
  source = "../../../modules/kms"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  purpose     = "alerts"
  description = "Drill key: encrypts the platform-live-platform-alerts SNS topic"

  # CloudWatch alarms publish to an encrypted topic, so the alarm service needs the key.
  service_grants = {
    CloudWatch = { service = "cloudwatch.amazonaws.com" }
  }

  deletion_window_in_days = 7
}

# The topic, one dashboard and the queue alarm of modules/observability. No email subscription: nobody should be
# paged by a drill.
module "observability" {
  source = "../../../modules/observability"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  kms_key_arn = module.kms_alerts.key_arn

  queue_name = module.queue.queue_name
  dlq_name   = module.queue.dlq_name
}

# The queue's own DLQ alarm now notifies the shared topic too (modules/queue's alarm_actions), which proves the topic
# policy accepts alarms from other modules.
module "queue" {
  source = "../../../modules/queue"

  project     = "platform"
  environment = "live"
  owner       = var.owner
  name        = "orders"
  kms_key_arn = module.kms_queue.key_arn

  max_receive_count = 3
  alarm_actions     = [module.observability.topic_arn]
}
