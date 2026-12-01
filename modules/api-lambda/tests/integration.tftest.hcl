# Integration test: applies the module against a local Moto server (see ADR 0001). No real AWS.
# Builds the pieces a root module would pass in (a KMS key, a table, the permissions boundary), then the API.
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  s3_use_path_style           = true

  endpoints {
    apigatewayv2   = "http://127.0.0.1:5000"
    cloudwatchlogs = "http://127.0.0.1:5000"
    dynamodb       = "http://127.0.0.1:5000"
    iam            = "http://127.0.0.1:5000"
    kms            = "http://127.0.0.1:5000"
    lambda         = "http://127.0.0.1:5000"
    sts            = "http://127.0.0.1:5000"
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
    purpose     = "api"
    description = "Encrypts the API's table, logs and environment"
  }
}

run "table" {
  command = apply

  module {
    source = "../table"
  }

  variables {
    name                        = "items"
    kms_key_arn                 = run.key.key_arn
    deletion_protection_enabled = false
  }
}

run "boundary" {
  command = apply

  module {
    source = "../iam-boundary"
  }

  variables {
    allowed_services = ["apigateway", "dynamodb", "kms", "lambda", "logs", "xray"]
  }
}

run "api" {
  command = apply

  variables {
    name                     = "api"
    table_name               = run.table.table_name
    table_arn                = run.table.table_arn
    table_hash_key           = run.table.hash_key
    table_ttl_attribute_name = run.table.ttl_attribute_name
    item_ttl_seconds         = 86400
    table_kms_key_arn        = run.key.key_arn
    kms_key_arn              = run.key.key_arn
    permissions_boundary     = run.boundary.policy_arn
    log_retention_in_days    = 30
  }

  assert {
    condition     = aws_lambda_function.this.function_name == "platform-dev-api" && aws_lambda_function.this.runtime == "python3.13"
    error_message = "The function should exist under its labels name on Python 3.13."
  }

  assert {
    condition     = one(aws_lambda_function.this.tracing_config).mode == "Active"
    error_message = "Moto should report active tracing."
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["TABLE_NAME"] == "platform-dev-items" && aws_lambda_function.this.environment[0].variables["ITEM_TTL_SECONDS"] == "86400"
    error_message = "The table settings should reach the function's environment."
  }

  assert {
    condition     = aws_lambda_function.this.source_code_hash == data.archive_file.function.output_base64sha256
    error_message = "The deployed code should be the zip built from src/."
  }

  assert {
    condition     = module.role.permissions_boundary == run.boundary.policy_arn
    error_message = "The role should carry the boundary."
  }

  assert {
    condition     = aws_cloudwatch_log_group.function.retention_in_days == 30 && aws_cloudwatch_log_group.access.retention_in_days == 30
    error_message = "Both log groups should keep logs for 30 days."
  }

  assert {
    condition     = length(aws_apigatewayv2_route.this) == 2 && alltrue([for r in aws_apigatewayv2_route.this : r.authorization_type == "AWS_IAM"])
    error_message = "Both routes should exist and require AWS_IAM."
  }

  assert {
    condition     = startswith(output.api_endpoint, "https://") || startswith(output.api_endpoint, "http://")
    error_message = "The API should have an endpoint URL."
  }

  assert {
    condition     = aws_apigatewayv2_stage.default.name == "$default" && one(aws_apigatewayv2_stage.default.default_route_settings).throttling_rate_limit == 25
    error_message = "The default stage should exist with throttling."
  }
}
