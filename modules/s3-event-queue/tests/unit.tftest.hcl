# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}

override_data {
  target = module.queue.data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}

override_data {
  target = data.aws_region.current
  values = { region = "us-east-1" }
}

override_data {
  target = data.aws_partition.current
  values = { partition = "aws" }
}

# The ARN AWS would assign, so the queue name can be asserted at plan time.
override_resource {
  target          = module.queue.aws_sqs_queue.this
  override_during = plan
  values = {
    arn = "arn:aws:sqs:us-east-1:123456789012:platform-dev-uploads-events"
    id  = "https://sqs.us-east-1.amazonaws.com/123456789012/platform-dev-uploads-events"
  }
}

override_resource {
  target          = module.queue.aws_sqs_queue.dlq
  override_during = plan
  values = {
    arn = "arn:aws:sqs:us-east-1:123456789012:platform-dev-uploads-events-dlq"
    id  = "https://sqs.us-east-1.amazonaws.com/123456789012/platform-dev-uploads-events-dlq"
  }
}

variables {
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "uploads"
  kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
}

run "bucket_is_named_encrypted_and_private" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this.bucket == "platform-dev-uploads-123456789012-us-east-1"
    error_message = "Bucket name is <labels name>-<account>-<region>."
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default[0].kms_master_key_id == var.kms_key_arn
    error_message = "The bucket must use the customer-managed key."
  }

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.this.block_public_acls,
      aws_s3_bucket_public_access_block.this.block_public_policy,
      aws_s3_bucket_public_access_block.this.ignore_public_acls,
      aws_s3_bucket_public_access_block.this.restrict_public_buckets,
    ])
    error_message = "All four public access blocks must be on."
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.this.rule).object_ownership == "BucketOwnerEnforced"
    error_message = "ACLs must be disabled."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false"
    error_message = "The bucket policy must deny plain HTTP."
  }

  assert {
    condition     = aws_s3_bucket.this.force_destroy == false
    error_message = "force_destroy defaults to false."
  }
}

run "queue_is_named_for_the_bucket" {
  command = plan

  assert {
    condition     = endswith(output.queue_arn, "platform-dev-uploads-events")
    error_message = "The queue is <name>-events."
  }
}

run "notification_defaults_and_filters" {
  command = plan

  assert {
    condition     = one(aws_s3_bucket_notification.this.queue).events == toset(["s3:ObjectCreated:*"])
    error_message = "Default event is object creation."
  }

  assert {
    condition     = one(aws_s3_bucket_notification.this.queue).filter_prefix == null && one(aws_s3_bucket_notification.this.queue).filter_suffix == null
    error_message = "No filters by default."
  }
}

run "filters_reach_the_notification" {
  command = plan

  variables {
    events        = ["s3:ObjectCreated:Put", "s3:ObjectRemoved:*"]
    filter_prefix = "incoming/"
    filter_suffix = ".csv"
  }

  assert {
    condition     = one(aws_s3_bucket_notification.this.queue).filter_prefix == "incoming/" && one(aws_s3_bucket_notification.this.queue).filter_suffix == ".csv"
    error_message = "Filters should reach the notification."
  }

  assert {
    condition     = length(one(aws_s3_bucket_notification.this.queue).events) == 2
    error_message = "Both events should be set."
  }
}

run "name_too_long_is_rejected" {
  command = plan

  variables {
    project     = "a-very-long-project"
    environment = "staging"
    name        = "much-too-long-a-name"
  }

  expect_failures = [var.name]
}

run "bad_event_is_rejected" {
  command = plan

  variables {
    events = ["ObjectCreated"]
  }

  expect_failures = [var.events]
}

run "alias_instead_of_key_arn_is_rejected" {
  command = plan

  variables {
    kms_key_arn = "alias/queue"
  }

  expect_failures = [var.kms_key_arn]
}

run "tls_policy_can_be_switched_off_for_the_emulator" {
  command = plan

  variables {
    enforce_tls = false
  }

  assert {
    condition     = length(aws_s3_bucket_policy.this) == 0
    error_message = "enforce_tls = false should drop the bucket policy."
  }
}
