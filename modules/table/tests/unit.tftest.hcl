# Unit tests: mock provider, plan only. No network, no emulator.
mock_provider "aws" {}

variables {
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "items"
  kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
}

run "secure_defaults" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.name == "platform-dev-items" && aws_dynamodb_table.this.tags["Name"] == "platform-dev-items" && aws_dynamodb_table.this.tags["managed-by"] == "terraform"
    error_message = "The name and tags come from the labels module."
  }

  assert {
    condition     = aws_dynamodb_table.this.billing_mode == "PAY_PER_REQUEST"
    error_message = "Billing must be on-demand."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.point_in_time_recovery).enabled && one(aws_dynamodb_table.this.point_in_time_recovery).recovery_period_in_days == 35
    error_message = "Point-in-time recovery must be on, with the longest window by default."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.server_side_encryption).enabled && one(aws_dynamodb_table.this.server_side_encryption).kms_key_arn == var.kms_key_arn
    error_message = "The table must use the customer-managed key."
  }

  assert {
    condition     = one(aws_dynamodb_table.this.ttl).enabled && one(aws_dynamodb_table.this.ttl).attribute_name == "expires_at"
    error_message = "TTL should be on, using expires_at."
  }

  assert {
    condition     = aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "Deletion protection should default to on."
  }
}

run "simple_primary_key_declares_one_attribute" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.hash_key == "id" && aws_dynamodb_table.this.range_key == null && length(aws_dynamodb_table.this.attribute) == 1
    error_message = "Default is a string partition key called id with no sort key."
  }

  assert {
    condition     = output.range_key == null && output.hash_key == "id"
    error_message = "Outputs should report the keys."
  }
}

run "composite_key_declares_both_attributes" {
  command = plan

  variables {
    hash_key       = "customer_id"
    range_key      = "order_ts"
    range_key_type = "N"
  }

  assert {
    condition     = length(aws_dynamodb_table.this.attribute) == 2 && contains([for a in aws_dynamodb_table.this.attribute : "${a.name}:${a.type}"], "order_ts:N") && contains([for a in aws_dynamodb_table.this.attribute : "${a.name}:${a.type}"], "customer_id:S")
    error_message = "Both key attributes must be declared with their types."
  }

  assert {
    condition     = aws_dynamodb_table.this.range_key == "order_ts"
    error_message = "The sort key should reach the table."
  }
}

run "ttl_can_be_turned_off" {
  command = plan

  variables {
    ttl_attribute_name = null
  }

  assert {
    condition     = !one(aws_dynamodb_table.this.ttl).enabled && output.ttl_attribute_name == null
    error_message = "A null ttl_attribute_name must disable TTL."
  }
}

run "drill_style_settings_are_accepted" {
  command = plan

  variables {
    deletion_protection_enabled  = false
    pitr_recovery_period_in_days = 7
  }

  assert {
    condition     = !aws_dynamodb_table.this.deletion_protection_enabled && one(aws_dynamodb_table.this.point_in_time_recovery).recovery_period_in_days == 7
    error_message = "Deletion protection and the PITR window should be adjustable."
  }
}

run "rejects_a_key_alias_instead_of_an_arn" {
  command = plan

  variables {
    kms_key_arn = "alias/my-key"
  }

  expect_failures = [var.kms_key_arn]
}

run "rejects_a_bad_name" {
  command = plan

  variables {
    name = "Items_Table"
  }

  expect_failures = [var.name]
}

run "rejects_an_unknown_key_type" {
  command = plan

  variables {
    hash_key_type = "L"
  }

  expect_failures = [var.hash_key_type]
}

run "rejects_range_key_equal_to_hash_key" {
  command = plan

  variables {
    range_key = "id"
  }

  expect_failures = [var.range_key]
}

run "rejects_a_pitr_window_over_35_days" {
  command = plan

  variables {
    pitr_recovery_period_in_days = 36
  }

  expect_failures = [var.pitr_recovery_period_in_days]
}

run "rejects_a_bad_ttl_attribute_name" {
  command = plan

  variables {
    ttl_attribute_name = "1-bad"
  }

  expect_failures = [var.ttl_attribute_name]
}
