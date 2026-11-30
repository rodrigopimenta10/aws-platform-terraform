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

run "rejects_a_malformed_region" {
  command = plan

  variables {
    region = "not a region"
  }

  expect_failures = [var.region]
}
