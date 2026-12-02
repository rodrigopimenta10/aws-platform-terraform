# An SQS (Simple Queue Service) queue paired with a dead-letter queue (DLQ). SQS is AWS's managed message
# queue: producers send messages, consumers receive, process and delete them. When a consumer keeps failing
# on one message, SQS moves it to the DLQ after max_receive_count attempts instead of retrying forever, and an
# alarm tells a human it is there. Settings that cannot be loosened by a variable:
#   - both queues are encrypted with a customer-managed KMS key,
#   - both queues refuse requests that are not sent over TLS,
#   - only the main queue may use the DLQ as its redrive target (unless restrict_dlq_redrive is turned off,
#     which exists only because Moto cannot apply that policy).

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name, "${var.name}-dlq"]
}

locals {
  names = module.labels.names
}

resource "aws_sqs_queue" "dlq" {
  name                      = local.names["${var.name}-dlq"]
  message_retention_seconds = var.dlq_message_retention_seconds

  kms_master_key_id                 = var.kms_key_arn
  kms_data_key_reuse_period_seconds = 300

  tags = merge(module.labels.tags, { Name = local.names["${var.name}-dlq"] })
}

resource "aws_sqs_queue" "this" {
  name                       = local.names[var.name]
  visibility_timeout_seconds = var.visibility_timeout_seconds
  message_retention_seconds  = var.message_retention_seconds

  kms_master_key_id                 = var.kms_key_arn
  kms_data_key_reuse_period_seconds = 300

  tags = merge(module.labels.tags, { Name = local.names[var.name] })
}

# After max_receive_count receives without a delete, SQS moves the message to the DLQ. This is the standalone
# resource rather than the redrive_policy argument of aws_sqs_queue: the provider documents the two as
# mutually exclusive, and the inline argument never finishes applying against Moto (the provider waits for
# the attribute to read back in the form it sent, which Moto's JSON formatting prevents).
resource "aws_sqs_queue_redrive_policy" "this" {
  queue_url = aws_sqs_queue.this.id

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = var.max_receive_count
  })
}

# Without this, any queue in the account could name this DLQ as its own target and fill it with unrelated
# messages. "byQueue" lists the one source queue allowed.
resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  count = var.restrict_dlq_redrive ? 1 : 0

  queue_url = aws_sqs_queue.dlq.id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.this.arn]
  })
}

# Deny any request that does not use HTTPS. IAM still decides who may send or receive; this statement only
# adds a "never over plain HTTP" rule on top. The queue's own default policy (owner account only) is kept.
data "aws_iam_policy_document" "tls_only" {
  for_each = {
    main = aws_sqs_queue.this.arn
    dlq  = aws_sqs_queue.dlq.arn
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["sqs:*"] #checkov:skip=CKV_AWS_111:A Deny on every SQS action over plain HTTP is the point; it grants nothing.
    resources = [each.value]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

data "aws_caller_identity" "current" {}

# Optional: let S3 buckets publish event notifications to the main queue. S3 is an AWS service, not an IAM user, so
# the queue's own policy has to name it. Two conditions stop the "confused deputy" problem (another account's
# bucket tricking S3 into writing to this queue): aws:SourceArn pins the bucket and aws:SourceAccount pins its owner.
data "aws_iam_policy_document" "main" {
  source_policy_documents = [data.aws_iam_policy_document.tls_only["main"].json]

  dynamic "statement" {
    for_each = length(var.s3_source_bucket_arns) > 0 ? [1] : []

    content {
      sid       = "AllowS3EventNotifications"
      effect    = "Allow"
      actions   = ["sqs:SendMessage"]
      resources = [aws_sqs_queue.this.arn]

      principals {
        type        = "Service"
        identifiers = ["s3.amazonaws.com"]
      }

      condition {
        test     = "ArnEquals"
        variable = "aws:SourceArn"
        values   = var.s3_source_bucket_arns
      }

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }
}

resource "aws_sqs_queue_policy" "main" {
  queue_url = aws_sqs_queue.this.id
  policy    = data.aws_iam_policy_document.main.json
}

resource "aws_sqs_queue_policy" "dlq" {
  queue_url = aws_sqs_queue.dlq.id
  policy    = data.aws_iam_policy_document.tls_only["dlq"].json
}

# SQS publishes ApproximateNumberOfMessagesVisible every minute. Messages in a DLQ are failures nobody has
# handled, so by default one message is enough to alarm. Missing data is "not breaching": SQS stops
# reporting for a queue that has been idle for a while, which must not look like a failure.
resource "aws_cloudwatch_metric_alarm" "dlq_depth" {
  count = var.create_dlq_alarm ? 1 : 0

  alarm_name          = "${local.names["${var.name}-dlq"]}-depth"
  alarm_description   = "Messages are waiting in ${local.names["${var.name}-dlq"]}: ${local.names[var.name]} consumers failed ${var.max_receive_count} times on them. Inspect and redrive or delete."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = var.dlq_alarm_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.dlq.name
  }

  alarm_actions = var.alarm_actions
  ok_actions    = var.ok_actions

  tags = module.labels.tags
}
