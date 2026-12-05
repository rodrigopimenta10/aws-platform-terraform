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

  # CloudWatch alarms and AWS Budgets publish to an encrypted topic, so those services need the key.
  service_grants = {
    CloudWatch = { service = "cloudwatch.amazonaws.com" }
    Budgets    = { service = "budgets.amazonaws.com" }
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

data "aws_caller_identity" "current" {}

# A second, plain topic for the budget: modules/observability's topic only accepts CloudWatch alarms, and a budget
# alert must come from the Budgets service. Same drill key (it now lets Budgets use it); nothing subscribes.
resource "aws_sns_topic" "budget" {
  name              = "${module.labels.prefix}-budget-alerts"
  kms_master_key_id = module.kms_alerts.key_arn
}

resource "aws_sns_topic_policy" "budget" {
  arn = aws_sns_topic.budget.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowBudgetsToPublish"
      Effect    = "Allow"
      Principal = { Service = "budgets.amazonaws.com" }
      Action    = "SNS:Publish"
      Resource  = aws_sns_topic.budget.arn
      Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
    }]
  })
}

# M6.2: a $10 monthly budget with forecast alerts at 80% and 100%, named platform-live-monthly (the drill role may only
# change budgets named platform-live-*).
module "budget" {
  source = "../../../modules/budget"

  project     = "platform"
  environment = "live"
  owner       = var.owner

  limit_amount              = 10
  subscriber_sns_topic_arns = [aws_sns_topic.budget.arn]

  depends_on = [aws_sns_topic_policy.budget]
}

# M6.3: an availability SLO (99.9% over 30 days) with three burn-rate tiers, six metric alarms and three composite
# alarms, all notifying the shared topic. The drill has no API (that is the M5 stack), so the alarms watch a made-up
# API ID that never publishes metrics: they sit in OK (no traffic reads as an error ratio of 0), which is enough to
# prove CloudWatch accepts the metric math and composite rules and that the topic policy accepts the composite names.
module "slo" {
  source = "../../../modules/slo"

  project     = "platform"
  environment = "live"
  owner       = var.owner

  api_id        = "drillslo000"
  alarm_actions = [module.observability.topic_arn]
}
