# Integration test: applies the module against a local Moto server (see ADR 0001). No real AWS.
# Builds a KMS key with modules/kms first, then the topic and dashboard on top of it, the way a root module would.
# Moto cannot create CloudWatch alarms (PutMetricAlarm) or dashboards (PutDashboard), so those switches are off
# here and the unit tests cover them. What Moto does check: the encrypted topic, its policy and a subscription.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  endpoints {
    sns        = "http://127.0.0.1:5000"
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
    purpose     = "alerts"
    description = "Encrypts the platform alerts topic"

    service_grants = {
      CloudWatch = { service = "cloudwatch.amazonaws.com" }
    }
  }
}

run "topic_exists_encrypted_with_policy" {
  command = apply

  variables {
    kms_key_arn      = run.key.key_arn
    create_alarms    = false
    create_dashboard = false
    email_endpoints  = ["oncall@example.com"]
    api_id           = "abc123"
    function_name    = "platform-dev-api"
    queue_name       = "platform-dev-orders"
    dlq_name         = "platform-dev-orders-dlq"
    eks_cluster_name = "platform-dev"
  }

  assert {
    condition     = aws_sns_topic.alerts.name == "platform-dev-platform-alerts" && aws_sns_topic.alerts.kms_master_key_id == run.key.key_arn
    error_message = "Moto should report the alerts topic encrypted with the customer-managed key."
  }

  assert {
    condition     = length(jsondecode(aws_sns_topic_policy.alerts.policy).Statement) == 2
    error_message = "The topic policy should carry the CloudWatch allow and the TLS-only deny."
  }

  assert {
    condition     = length(jsondecode(output.dashboard_body).widgets) == 12
    error_message = "Four workloads should give twelve widgets."
  }

  assert {
    condition     = length(output.alarm_names) == 0
    error_message = "With create_alarms = false there are no alarms."
  }

  assert {
    condition     = length(aws_sns_topic_subscription.email) == 1
    error_message = "The email subscription should be created (pending confirmation)."
  }
}
