# Integration test against a local Moto server (see ADR 0001). No real AWS.
# Moto cannot create CloudWatch alarms that use metric math or composite alarms, so this module has no applied
# resources to check here: with create_alarms = false the apply must succeed and create nothing, which proves the
# provider wiring and the labels module. The unit tests carry the real assertions.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  endpoints {
    cloudwatch = "http://127.0.0.1:5000"
    sts        = "http://127.0.0.1:5000"
  }
}

variables {
  project       = "platform"
  environment   = "dev"
  owner         = "platform-team"
  api_id        = "abc123"
  create_alarms = false
}

run "applies_cleanly_without_alarms" {
  command = apply

  assert {
    condition     = length(output.alarm_names) == 0 && length(output.window_alarm_names) == 0 && abs(output.error_budget_ratio - 0.001) < 0.0000001
    error_message = "With create_alarms = false nothing is created, and the budget math still comes out."
  }
}
