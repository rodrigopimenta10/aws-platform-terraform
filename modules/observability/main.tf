# Observability for the platform's workloads: one CloudWatch dashboard, a handful of alarms and the SNS topic the
# alarms notify. CloudWatch is AWS's metrics service: every AWS service publishes numbers (requests, errors,
# latency, queue depth) into it for free, a dashboard draws them, and an alarm watches one number against a
# threshold. SNS (Simple Notification Service) is the fan-out: an alarm publishes to a topic, and the topic
# delivers to whoever subscribed (email, a chat webhook, a pager).
#
# Each workload is optional: pass api_id, function_name, queue_name or eks_cluster_name to include it, leave it
# null to leave it out. Settings that cannot be loosened by a variable:
#   - the topic is encrypted with a customer-managed KMS key,
#   - the topic refuses requests that are not sent over TLS,
#   - only CloudWatch alarms of this account whose names start with <project>-<environment>- may publish to it
#     (so alarms from other modules, such as the queue's DLQ alarm, can use the topic too).

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name, "${var.name}-alerts"]
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  names      = module.labels.names
  region     = data.aws_region.current.region
  period     = 300 # seconds; alarms and charts both use five minutes, the resolution most services publish at
  prefix     = local.names[var.name]
  has_api    = var.api_id != null
  has_lambda = var.function_name != null
  has_queue  = var.queue_name != null
  has_eks    = var.eks_cluster_name != null

  # Names used inside alarm descriptions: a null cannot go into a string, and the alarm is dropped anyway.
  fn_label      = coalesce(var.function_name, "unset")
  queue_label   = coalesce(var.queue_name, "unset")
  cluster_label = coalesce(var.eks_cluster_name, "unset")
}

# --- Alerts topic -------------------------------------------------------------------------------------------

resource "aws_sns_topic" "alerts" {
  name              = local.names["${var.name}-alerts"]
  kms_master_key_id = var.kms_key_arn

  tags = merge(module.labels.tags, { Name = local.names["${var.name}-alerts"] })
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid       = "AllowAlarmsToPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }

    # Confused-deputy protection: only this account's alarms, and only those named <project>-<environment>-*, which
    # is how every module in this repo names its alarms (ADR 0002).
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:cloudwatch:${local.region}:${data.aws_caller_identity.current.account_id}:alarm:${module.labels.prefix}-*"]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["sns:*"] #checkov:skip=CKV_AWS_111:A Deny on every SNS action over plain HTTP is the point; it grants nothing.
    resources = [aws_sns_topic.alerts.arn]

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

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.email_endpoints)

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

# --- Alarms -------------------------------------------------------------------------------------------------
# Every alarm: five-minute periods, var.evaluation_periods in a row, and missing data is "not breaching". A
# service with no traffic publishes no data, and silence must not page anyone. (A dead service is caught by the
# latency and error alarms of whatever calls it, and by synthetic checks, which this repo does not have yet.)
# Rules of thumb behind the thresholds:
#   - errors are counted, not averaged, so a handful of failures on a quiet API still shows,
#   - latency and duration use the 99th percentile: the average hides the slowest one request in a hundred,
#   - queue age, not depth, because a deep queue that drains quickly is healthy and a shallow one that is stuck is not.

locals {
  # Every definition carries the same attributes (null where unused) so Terraform can treat them as one type; the
  # enabled flag drops the workloads that were not passed in.
  alarm_all = {
    api_5xx = {
      enabled            = local.has_api
      description        = "The API returned ${var.api_5xx_threshold} or more server errors (HTTP 5xx) in ${var.evaluation_periods} consecutive 5-minute periods. Look at the function's logs first: API Gateway reports 5xx when the integration fails."
      namespace          = "AWS/ApiGateway"
      metric_name        = "5xx"
      statistic          = "Sum"
      extended_statistic = null
      threshold          = var.api_5xx_threshold
      dimensions         = tomap({ ApiId = var.api_id })
    }
    api_latency_p99 = {
      enabled            = local.has_api
      description        = "p99 end-to-end latency of the API stayed above ${var.api_latency_p99_ms} ms for ${var.evaluation_periods} consecutive 5-minute periods."
      namespace          = "AWS/ApiGateway"
      metric_name        = "Latency"
      statistic          = null
      extended_statistic = "p99"
      threshold          = var.api_latency_p99_ms
      dimensions         = tomap({ ApiId = var.api_id })
    }
    lambda_errors = {
      enabled            = local.has_lambda
      description        = "Function ${local.fn_label} failed ${var.lambda_error_threshold} or more times in ${var.evaluation_periods} consecutive 5-minute periods (unhandled exception, timeout or out-of-memory)."
      namespace          = "AWS/Lambda"
      metric_name        = "Errors"
      statistic          = "Sum"
      extended_statistic = null
      threshold          = var.lambda_error_threshold
      dimensions         = tomap({ FunctionName = var.function_name })
    }
    lambda_throttles = {
      enabled            = local.has_lambda
      description        = "Lambda refused to run function ${local.fn_label} (concurrency limit reached) in ${var.evaluation_periods} consecutive 5-minute periods. Any throttle is a dropped request, so the threshold is 1."
      namespace          = "AWS/Lambda"
      metric_name        = "Throttles"
      statistic          = "Sum"
      extended_statistic = null
      threshold          = 1
      dimensions         = tomap({ FunctionName = var.function_name })
    }
    lambda_duration_p99 = {
      enabled            = local.has_lambda
      description        = "p99 duration of ${local.fn_label} reached ${var.duration_alarm_ratio * 100}% of its ${var.function_timeout_seconds}s timeout for ${var.evaluation_periods} consecutive 5-minute periods: it is close to timing out."
      namespace          = "AWS/Lambda"
      metric_name        = "Duration"
      statistic          = null
      extended_statistic = "p99"
      threshold          = var.function_timeout_seconds * 1000 * var.duration_alarm_ratio
      dimensions         = tomap({ FunctionName = var.function_name })
    }
    queue_age = {
      enabled            = local.has_queue
      description        = "The oldest message in ${local.queue_label} has waited ${var.queue_age_threshold_seconds}s or more for ${var.evaluation_periods} consecutive 5-minute periods: consumers are down or too slow."
      namespace          = "AWS/SQS"
      metric_name        = "ApproximateAgeOfOldestMessage"
      statistic          = "Maximum"
      extended_statistic = null
      threshold          = var.queue_age_threshold_seconds
      dimensions         = tomap({ QueueName = var.queue_name })
    }
    eks_failed_nodes = {
      enabled            = local.has_eks
      description        = "${var.eks_failed_node_threshold} or more worker nodes of cluster ${local.cluster_label} are in a failed state. Needs Container Insights (the amazon-cloudwatch-observability add-on)."
      namespace          = "ContainerInsights"
      metric_name        = "cluster_failed_node_count"
      statistic          = "Maximum"
      extended_statistic = null
      threshold          = var.eks_failed_node_threshold
      dimensions         = tomap({ ClusterName = var.eks_cluster_name })
    }
  }

  alarm_defs = { for k, v in local.alarm_all : k => v if v.enabled }
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = var.create_alarms ? local.alarm_defs : {}

  alarm_name          = "${local.prefix}-${replace(each.key, "_", "-")}"
  alarm_description   = each.value.description
  namespace           = each.value.namespace
  metric_name         = each.value.metric_name
  statistic           = each.value.statistic
  extended_statistic  = each.value.extended_statistic
  period              = local.period
  evaluation_periods  = var.evaluation_periods
  threshold           = each.value.threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = each.value.dimensions

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]

  tags = module.labels.tags
}

# --- Dashboard ----------------------------------------------------------------------------------------------
# One row per workload: a title, then equal-width charts. A dashboard body is JSON: a list of widgets, each with a
# position on a 24-column grid (x, y, width, height) and what to draw.

locals {
  metric_widget = {
    for k, v in {
      api_traffic = {
        title   = "API requests and errors"
        metrics = [["AWS/ApiGateway", "Count", "ApiId", var.api_id], [".", "4xx", ".", "."], [".", "5xx", ".", "."]]
        stat    = "Sum"
      }
      api_latency = {
        title   = "API latency (p50, p99) in ms"
        metrics = [["AWS/ApiGateway", "Latency", "ApiId", var.api_id, { stat = "p50", label = "p50" }], ["...", { stat = "p99", label = "p99" }]]
        stat    = "Average"
      }
      lambda_invocations = {
        title   = "Invocations, errors, throttles"
        metrics = [["AWS/Lambda", "Invocations", "FunctionName", var.function_name], [".", "Errors", ".", "."], [".", "Throttles", ".", "."]]
        stat    = "Sum"
      }
      lambda_duration = {
        title   = "Duration (p50, p99) in ms"
        metrics = [["AWS/Lambda", "Duration", "FunctionName", var.function_name, { stat = "p50", label = "p50" }], ["...", { stat = "p99", label = "p99" }]]
        stat    = "Average"
      }
      queue_depth = {
        title   = "Messages waiting (queue and dead-letter queue)"
        metrics = concat([["AWS/SQS", "ApproximateNumberOfMessagesVisible", "QueueName", var.queue_name]], var.dlq_name == null ? [] : [[".", ".", ".", var.dlq_name]])
        stat    = "Maximum"
      }
      queue_age = {
        title   = "Age of the oldest message (s)"
        metrics = [["AWS/SQS", "ApproximateAgeOfOldestMessage", "QueueName", var.queue_name]]
        stat    = "Maximum"
      }
      eks_nodes = {
        title   = "Worker nodes (total and failed)"
        metrics = [["ContainerInsights", "cluster_node_count", "ClusterName", var.eks_cluster_name], [".", "cluster_failed_node_count", ".", "."]]
        stat    = "Maximum"
      }
      eks_cpu = {
        title   = "Node CPU utilization (%)"
        metrics = [["ContainerInsights", "node_cpu_utilization", "ClusterName", var.eks_cluster_name]]
        stat    = "Average"
      }
    } : k => v
  }

  sections = concat(
    local.has_api ? [{ title = "API (${var.api_id})", charts = ["api_traffic", "api_latency"] }] : [],
    local.has_lambda ? [{ title = "Lambda (${var.function_name})", charts = ["lambda_invocations", "lambda_duration"] }] : [],
    local.has_queue ? [{ title = "Queue (${var.queue_name})", charts = ["queue_depth", "queue_age"] }] : [],
    local.has_eks ? [{ title = "EKS (${var.eks_cluster_name})", charts = ["eks_nodes", "eks_cpu"] }] : [],
  )

  # Each section is 7 grid rows tall: 1 for the title, 6 for the charts.
  widgets = flatten([
    for i, s in local.sections : concat(
      [{
        type   = "text"
        x      = 0
        y      = i * 7
        width  = 24
        height = 1
        properties = {
          markdown = "## ${s.title}"
        }
      }],
      [
        for j, c in s.charts : {
          type   = "metric"
          x      = j * (24 / length(s.charts))
          y      = i * 7 + 1
          width  = 24 / length(s.charts)
          height = 6
          properties = {
            title   = local.metric_widget[c].title
            region  = local.region
            view    = "timeSeries"
            stacked = false
            stat    = local.metric_widget[c].stat
            period  = local.period
            metrics = local.metric_widget[c].metrics
          }
        }
      ]
    )
  ])
}

resource "aws_cloudwatch_dashboard" "this" {
  count = var.create_dashboard ? 1 : 0

  dashboard_name = local.prefix
  dashboard_body = jsonencode({ widgets = local.widgets })
}
