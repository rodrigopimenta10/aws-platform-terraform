# Integration test: applies the module against a local Moto server (see ADR 0001). No real AWS.
# Builds a KMS key with modules/kms first, applies the bucket, queue and notification, then drops an object in the
# bucket and checks that the S3 event message arrives in the queue (tests/helper, using boto3 against Moto).
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  s3_use_path_style           = true

  endpoints {
    s3         = "http://127.0.0.1:5000"
    sqs        = "http://127.0.0.1:5000"
    kms        = "http://127.0.0.1:5000"
    sts        = "http://127.0.0.1:5000"
    cloudwatch = "http://127.0.0.1:5000"
    iam        = "http://127.0.0.1:5000"
  }
}

variables {
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
}

run "key" {
  command = apply

  module {
    source = "../kms"
  }

  variables {
    purpose     = "uploads"
    description = "Encrypts the uploads bucket and its event queue"
    service_grants = {
      S3 = { service = "s3.amazonaws.com" }
    }
  }
}

run "bucket_notifies_queue" {
  command = apply

  variables {
    name                 = "uploads"
    kms_key_arn          = run.key.key_arn
    filter_prefix        = "incoming/"
    force_destroy        = true
    enforce_tls          = false # Moto enforces the TLS-only policy and this test talks to it over HTTP; the unit tests cover it
    restrict_dlq_redrive = false # Moto cannot apply a redrive allow policy; the queue unit tests cover it
    create_dlq_alarm     = false # Moto 5.2.5 cannot answer the provider's PutMetricAlarm; the queue unit tests cover it
  }

  assert {
    condition     = output.bucket_name == "platform-dev-uploads-123456789012-us-east-1"
    error_message = "Moto reports account 123456789012, so the bucket name should carry it."
  }

  assert {
    condition     = one(aws_s3_bucket_notification.this.queue).queue_arn == output.queue_arn
    error_message = "The notification should target the module's queue."
  }

  # The policy JSON is only known after apply, so it is checked here rather than in the unit tests.
  assert {
    condition     = [for s in jsondecode(output.queue_policy_json).Statement : s if s.Sid == "AllowS3EventNotifications"][0].Principal.Service == "s3.amazonaws.com"
    error_message = "The queue policy must let S3 send."
  }

  assert {
    condition     = [for s in jsondecode(output.queue_policy_json).Statement : s if s.Sid == "AllowS3EventNotifications"][0].Condition.ArnEquals["aws:SourceArn"] == "arn:aws:s3:::platform-dev-uploads-123456789012-us-east-1"
    error_message = "Only this bucket may send."
  }

  assert {
    condition     = [for s in jsondecode(output.queue_policy_json).Statement : s if s.Sid == "AllowS3EventNotifications"][0].Condition.StringEquals["aws:SourceAccount"] == "123456789012"
    error_message = "Only this account's buckets may send."
  }

  assert {
    condition     = one(aws_s3_bucket_notification.this.queue).filter_prefix == "incoming/"
    error_message = "The prefix filter should be stored."
  }
}

run "object_drop_sends_a_message" {
  command = apply

  module {
    source = "./tests/helper"
  }

  variables {
    bucket_name = run.bucket_notifies_queue.bucket_name
    queue_url   = run.bucket_notifies_queue.queue_url
    key         = "incoming/hello.txt"
    endpoint    = "http://127.0.0.1:5000"
    python      = "${pathexpand("~")}/.local/aws-platform-tools/venv/bin/python"
  }
}
