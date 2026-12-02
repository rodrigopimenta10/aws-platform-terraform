# An S3 bucket that announces what happens to its objects by sending a message to an SQS queue. Event
# notifications let other code react to an upload (resize an image, load a file) without polling the bucket:
# S3 writes a small JSON message per event, and a consumer reads it from the queue at its own pace. Putting a
# queue between the two means a slow or broken consumer loses nothing, and failures end up in the dead-letter
# queue of modules/queue. Settings that cannot be loosened by a variable:
#   - the bucket is encrypted with the customer-managed key, public access is blocked, ACLs are off, TLS only,
#   - only this bucket (and only from this account) may send to the queue.

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name]
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  # Bucket names are global across all AWS accounts, so the account ID and region keep it unique (same scheme as
  # modules/state-backend). Built from known values so the queue policy can name the bucket before it exists.
  bucket_name = "${module.labels.names[var.name]}-${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}"
  bucket_arn  = "arn:${data.aws_partition.current.partition}:s3:::${local.bucket_name}"
}

data "aws_partition" "current" {}

# The queue is named <name>-events. Resource-level dependencies keep the order right: the bucket does not need the
# queue, the queue's policy needs only the bucket's ARN, and the notification below needs both.
module "queue" {
  source = "../queue"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  name        = "${var.name}-events"
  kms_key_arn = var.kms_key_arn

  max_receive_count          = var.max_receive_count
  visibility_timeout_seconds = var.visibility_timeout_seconds
  alarm_actions              = var.alarm_actions
  restrict_dlq_redrive       = var.restrict_dlq_redrive
  create_dlq_alarm           = var.create_dlq_alarm
  s3_source_bucket_arns      = [local.bucket_arn]
}

resource "aws_s3_bucket" "this" {
  #checkov:skip=CKV_AWS_18:Access logging needs a second log bucket; planned with the logging work
  #checkov:skip=CKV_AWS_144:Cross-region replication doubles cost and is out of scope for a single-region learning platform
  #checkov:skip=CKV2_AWS_61:Objects here are transient inputs to a consumer; a lifecycle rule is the consumer's decision, not this module's
  bucket        = local.bucket_name
  force_destroy = var.force_destroy

  tags = merge(module.labels.tags, { Name = local.bucket_name })
}

# Versioning keeps overwritten objects, so an accidental overwrite of an input can be undone.
resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_policy" "this" {
  count = var.enforce_tls ? 1 : 0

  bucket     = aws_s3_bucket.this.id
  depends_on = [aws_s3_bucket_public_access_block.this]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })
}

# S3 checks when this is created that it can send to the queue (it sends a test message), so the queue module,
# which holds the policy that allows it, must be complete first.
resource "aws_s3_bucket_notification" "this" {
  bucket     = aws_s3_bucket.this.id
  depends_on = [module.queue]

  queue {
    queue_arn     = module.queue.queue_arn
    events        = var.events
    filter_prefix = var.filter_prefix == "" ? null : var.filter_prefix
    filter_suffix = var.filter_suffix == "" ? null : var.filter_suffix
  }
}
