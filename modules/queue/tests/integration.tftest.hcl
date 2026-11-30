# Integration test: applies the module against a local Moto server (see ADR 0001). No real AWS.
# Builds a KMS key with modules/kms first, then the queues on top of it, the way a root module would.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  endpoints {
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
    purpose     = "queue"
    description = "Encrypts platform queues"
  }
}

run "queues_alarm_and_redrive_exist" {
  command = apply

  variables {
    name                       = "orders"
    kms_key_arn                = run.key.key_arn
    max_receive_count          = 3
    restrict_dlq_redrive       = false # Moto cannot apply a redrive allow policy; the unit tests cover it
    create_dlq_alarm           = false # Moto 5.2.5 cannot answer the provider's PutMetricAlarm; the unit tests cover it
    visibility_timeout_seconds = 60
  }

  assert {
    condition     = aws_sqs_queue.this.name == "platform-dev-orders" && aws_sqs_queue.dlq.name == "platform-dev-orders-dlq"
    error_message = "Both queues should exist under their labels names."
  }

  assert {
    condition     = aws_sqs_queue.this.kms_master_key_id == run.key.key_arn && aws_sqs_queue.dlq.kms_master_key_id == run.key.key_arn
    error_message = "Moto should report the customer-managed key on both queues."
  }

  assert {
    condition     = jsondecode(aws_sqs_queue_redrive_policy.this.redrive_policy).maxReceiveCount == 3 && jsondecode(aws_sqs_queue_redrive_policy.this.redrive_policy).deadLetterTargetArn == aws_sqs_queue.dlq.arn
    error_message = "The redrive policy should point at the DLQ with max_receive_count 3."
  }

  assert {
    condition     = aws_sqs_queue.this.visibility_timeout_seconds == 60
    error_message = "The visibility timeout variable should reach the queue."
  }

  assert {
    condition     = output.dlq_alarm_name == null
    error_message = "With create_dlq_alarm = false the alarm outputs should be null."
  }
}
