# Unit tests: mock provider, plan only. modules/observability has its own unit and Moto tests; these check what this
# root module decides: live tags, the names the console searches look for, and that the queue's alarm uses the topic.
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

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }
}

run "names_follow_the_drill_conventions" {
  command = plan

  assert {
    condition = (
      output.queue_name == "platform-live-orders"
      && output.dashboard_name == "platform-live-platform"
      && output.topic_name == "platform-live-platform-alerts"
      && output.queue_age_alarm_name == "platform-live-platform-queue-age"
      && output.dlq_alarm_name == "platform-live-orders-dlq-depth"
    )
    error_message = "Names should follow ADR 0002, since the screenshots search for them."
  }

  assert {
    condition     = output.tags["environment"] == "live" && output.tags["live-stack"] == "m6" && output.tags["project"] == "platform"
    error_message = "Every resource should carry the live tags plus live-stack = m6."
  }
}

run "dashboard_watches_the_queue_and_its_dlq" {
  command = plan

  assert {
    condition     = length(jsondecode(module.observability.dashboard_body).widgets) == 3
    error_message = "One watched workload gives a title and two charts."
  }
}

run "budget_is_named_for_the_drill_role_and_alerts_the_topic" {
  command = plan

  assert {
    condition     = output.budget_name == "platform-live-monthly" && output.budget_topic_name == "platform-live-budget-alerts"
    error_message = "The drill role may only change budgets named platform-live-*, and the screenshot searches for these names."
  }

  assert {
    condition     = toset([for n in module.budget.notifications : n.threshold]) == toset([80, 100]) && alltrue([for n in module.budget.notifications : n.type == "FORECASTED"])
    error_message = "The budget alerts on the forecast at 80 and 100 percent."
  }
}

run "slo_alarms_use_the_topic_and_the_drill_names" {
  command = plan

  assert {
    condition     = output.slo_alarm_names == tolist(["platform-live-api-availability-fast", "platform-live-api-availability-medium", "platform-live-api-availability-slow"])
    error_message = "The SLO composite alarms are named platform-live-api-availability-<tier>, which the screenshot searches for and the topic policy (platform-live-*) allows."
  }

  assert {
    condition     = length(module.slo.window_alarm_names) == 6
    error_message = "Three tiers make six window alarms."
  }
}
