# Integration test: applies the module against a local Moto server (see ADR 0001). No real AWS.
# Builds a KMS key with modules/kms first, then the table on top of it, the way a root module would.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  endpoints {
    dynamodb = "http://127.0.0.1:5000"
    kms      = "http://127.0.0.1:5000"
    sts      = "http://127.0.0.1:5000"
    iam      = "http://127.0.0.1:5000"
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
    purpose     = "table"
    description = "Encrypts platform tables"
  }
}

run "table_exists_with_ttl_and_composite_key" {
  command = apply

  variables {
    name           = "orders"
    kms_key_arn    = run.key.key_arn
    hash_key       = "customer_id"
    range_key      = "order_ts"
    range_key_type = "N"
  }

  assert {
    condition     = aws_dynamodb_table.this.name == "platform-dev-orders" && aws_dynamodb_table.this.billing_mode == "PAY_PER_REQUEST"
    error_message = "The table should exist under its labels name with on-demand billing."
  }

  assert {
    condition     = aws_dynamodb_table.this.hash_key == "customer_id" && aws_dynamodb_table.this.range_key == "order_ts"
    error_message = "Moto should report both keys."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.ttl).enabled && one(aws_dynamodb_table.this.ttl).attribute_name == "expires_at"
    error_message = "TTL should be enabled on expires_at."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.point_in_time_recovery).enabled
    error_message = "Point-in-time recovery should be enabled."
  }

  assert {
    condition     = output.table_arn == aws_dynamodb_table.this.arn && aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "The ARN output should match and deletion protection should default to on."
  }
}

# Deletion protection is on by default, so the test has to turn it off before its own teardown can delete the
# table (Moto enforces the protection, like AWS). The run also proves the switch works as an in-place update.
run "protection_can_be_switched_off" {
  command = apply

  variables {
    name                        = "orders"
    kms_key_arn                 = run.key.key_arn
    hash_key                    = "customer_id"
    range_key                   = "order_ts"
    range_key_type              = "N"
    deletion_protection_enabled = false
  }

  assert {
    condition     = !aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "Setting deletion_protection_enabled = false should update the table in place."
  }
}
