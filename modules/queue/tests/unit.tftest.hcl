# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {}

# Plan-time values that AWS would assign: the queue ARNs, which feed the redrive and TLS policies.
override_resource {
  target          = aws_sqs_queue.this
  override_during = plan
  values = {
    arn = "arn:aws:sqs:us-east-1:123456789012:platform-dev-orders"
    id  = "https://sqs.us-east-1.amazonaws.com/123456789012/platform-dev-orders"
  }
}

override_resource {
  target          = aws_sqs_queue.dlq
  override_during = plan
  values = {
    arn = "arn:aws:sqs:us-east-1:123456789012:platform-dev-orders-dlq"
    id  = "https://sqs.us-east-1.amazonaws.com/123456789012/platform-dev-orders-dlq"
  }
}

variables {
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "orders"
  kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
}

run "both_queues_are_named_and_kms_encrypted" {
  command = plan

  assert {
    condition     = aws_sqs_queue.this.name == "platform-dev-orders" && aws_sqs_queue.dlq.name == "platform-dev-orders-dlq"
    error_message = "Queue names come from the labels module, with -dlq on the dead-letter queue."
  }

  assert {
    condition = alltrue([
      for q in [aws_sqs_queue.this, aws_sqs_queue.dlq] :
      q.kms_master_key_id == "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    ])
    error_message = "Both queues must use the customer-managed key."
  }

  assert {
    condition     = aws_sqs_queue.this.tags["managed-by"] == "terraform" && aws_sqs_queue.dlq.tags["Name"] == "platform-dev-orders-dlq"
    error_message = "Standard tags and a Name tag are expected."
  }
}

run "redrive_sends_failures_to_the_dlq_and_only_from_this_queue" {
  command = plan

  assert {
    condition     = jsondecode(aws_sqs_queue_redrive_policy.this.redrive_policy).maxReceiveCount == 5
    error_message = "The default max_receive_count is 5."
  }

  assert {
    condition     = jsondecode(aws_sqs_queue_redrive_allow_policy.dlq[0].redrive_allow_policy).redrivePermission == "byQueue" && jsondecode(aws_sqs_queue_redrive_allow_policy.dlq[0].redrive_allow_policy).sourceQueueArns == ["arn:aws:sqs:us-east-1:123456789012:platform-dev-orders"]
    error_message = "The DLQ must accept redrives only from the main queue."
  }

  assert {
    condition     = aws_sqs_queue.this.visibility_timeout_seconds == 30 && aws_sqs_queue.this.message_retention_seconds == 345600 && aws_sqs_queue.dlq.message_retention_seconds == 1209600
    error_message = "Defaults: 30 s visibility, 4 days retention, 14 days on the DLQ."
  }
}

run "queue_policies_deny_plain_http" {
  command = plan

  # The policy JSON is built by a data source, which the mock provider replaces, so check its inputs.
  assert {
    condition = alltrue([
      for d in values(data.aws_iam_policy_document.tls_only) :
      d.statement[0].effect == "Deny" &&
      tolist(d.statement[0].condition)[0].variable == "aws:SecureTransport" &&
      contains(tolist(d.statement[0].condition)[0].values, "false")
    ])
    error_message = "Both queue policies need a Deny for requests that do not use TLS."
  }

  assert {
    condition     = data.aws_iam_policy_document.tls_only["main"].statement[0].resources == toset(["arn:aws:sqs:us-east-1:123456789012:platform-dev-orders"]) && data.aws_iam_policy_document.tls_only["dlq"].statement[0].resources == toset(["arn:aws:sqs:us-east-1:123456789012:platform-dev-orders-dlq"])
    error_message = "Each policy applies to its own queue."
  }
}

run "alarm_watches_the_dlq_depth" {
  command = plan

  variables {
    dlq_alarm_threshold = 3
    alarm_actions       = ["arn:aws:sns:us-east-1:123456789012:alerts"]
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.dlq_depth[0].metric_name == "ApproximateNumberOfMessagesVisible" && aws_cloudwatch_metric_alarm.dlq_depth[0].namespace == "AWS/SQS"
    error_message = "The alarm must watch the visible-message count in the SQS namespace."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.dlq_depth[0].threshold == 3 && aws_cloudwatch_metric_alarm.dlq_depth[0].comparison_operator == "GreaterThanOrEqualToThreshold"
    error_message = "The threshold variable should reach the alarm."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.dlq_depth[0].treat_missing_data == "notBreaching" && aws_cloudwatch_metric_alarm.dlq_depth[0].alarm_name == "platform-dev-orders-dlq-depth"
    error_message = "Missing data must not count as a failure; the alarm is named after the DLQ."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.dlq_depth[0].alarm_actions) == 1
    error_message = "alarm_actions should be passed through."
  }
}

run "rejects_a_name_that_ends_in_dlq" {
  command = plan

  variables {
    name = "orders-dlq"
  }

  expect_failures = [var.name]
}

run "rejects_a_key_alias" {
  command = plan

  variables {
    kms_key_arn = "arn:aws:kms:us-east-1:123456789012:alias/orders"
  }

  expect_failures = [var.kms_key_arn]
}

run "rejects_dlq_retention_shorter_than_the_queue" {
  command = plan

  variables {
    message_retention_seconds     = 604800
    dlq_message_retention_seconds = 86400
  }

  expect_failures = [var.dlq_message_retention_seconds]
}

run "rejects_zero_max_receive_count" {
  command = plan

  variables {
    max_receive_count = 0
  }

  expect_failures = [var.max_receive_count]
}

run "rejects_a_zero_alarm_threshold" {
  command = plan

  variables {
    dlq_alarm_threshold = 0
  }

  expect_failures = [var.dlq_alarm_threshold]
}

run "redrive_restriction_can_be_switched_off_for_the_emulator" {
  command = plan

  variables {
    restrict_dlq_redrive = false
  }

  assert {
    condition     = length(aws_sqs_queue_redrive_allow_policy.dlq) == 0
    error_message = "With restrict_dlq_redrive = false no allow policy should be created."
  }
}

run "s3_statement_only_when_buckets_are_listed" {
  command = plan

  variables {
    s3_source_bucket_arns = ["arn:aws:s3:::platform-dev-uploads-123456789012-us-east-1"]
  }

  # The policy JSON comes from a mocked data source, so check its inputs.
  assert {
    condition     = length([for s in data.aws_iam_policy_document.main.statement : s if s.sid == "AllowS3EventNotifications"]) == 1
    error_message = "Listing a bucket should add one S3 allow statement."
  }

  assert {
    condition     = one([for s in data.aws_iam_policy_document.main.statement : s if s.sid == "AllowS3EventNotifications"]).actions == toset(["sqs:SendMessage"])
    error_message = "S3 may only send messages, nothing else."
  }
}

run "no_s3_statement_by_default" {
  command = plan

  assert {
    condition     = length([for s in data.aws_iam_policy_document.main.statement : s if s.sid == "AllowS3EventNotifications"]) == 0
    error_message = "With no buckets listed no service may send."
  }
}

run "rejects_an_object_arn_as_source" {
  command = plan

  variables {
    s3_source_bucket_arns = ["arn:aws:s3:::bucket-name/key"]
  }

  expect_failures = [var.s3_source_bucket_arns]
}
