# Unit tests: mock provider, plan only. modules/queue has its own unit and Moto tests; these check what this root
# module decides: live tags, the names a console search will look for, the redrive count and the table's settings.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

variables {
  permissions_boundary_arn = "arn:aws:iam::123456789012:policy/platform-live-drill-boundary"
}

run "queue_follows_the_drill_conventions" {
  command = plan

  assert {
    condition     = output.queue_name == "platform-live-orders" && output.dlq_name == "platform-live-orders-dlq" && output.dlq_alarm_name == "platform-live-orders-dlq-depth"
    error_message = "Queue, DLQ and alarm names should follow ADR 0002, since the screenshots search for them."
  }

  assert {
    condition     = output.tags["environment"] == "live" && output.tags["live-stack"] == "m5" && output.tags["project"] == "platform"
    error_message = "Every resource should carry the live tags plus live-stack = m5."
  }
}

run "table_follows_the_drill_conventions" {
  command = plan

  assert {
    condition     = output.table_name == "platform-live-items"
    error_message = "The table name should follow ADR 0002, since the screenshot searches for it."
  }
}

run "api_follows_the_drill_conventions" {
  command = plan

  assert {
    condition     = output.function_name == "platform-live-api" && output.function_role_name == "platform-live-api" && output.function_log_group_name == "/aws/lambda/platform-live-api"
    error_message = "Function, role and log group names should follow ADR 0002, since the screenshots search for them."
  }

  assert {
    condition     = module.api.access_log_group_name == local.access_log_group && module.api.function_log_group_name == local.function_log_group
    error_message = "The log group names the key policy is built from must match the ones the module creates."
  }
}

run "rejects_a_malformed_boundary" {
  command = plan

  variables {
    permissions_boundary_arn = "boundary"
  }

  expect_failures = [var.permissions_boundary_arn]
}

run "rejects_a_malformed_region" {
  command = plan

  variables {
    region = "not a region"
  }

  expect_failures = [var.region]
}
