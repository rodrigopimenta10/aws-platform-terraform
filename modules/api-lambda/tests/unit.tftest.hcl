# Unit tests: mock AWS provider, plan only. No network, no emulator. The archive provider is real: it zips src/.
mock_provider "aws" {}

variables {
  project              = "platform"
  environment          = "dev"
  owner                = "platform-team"
  name                 = "api"
  table_name           = "platform-dev-items"
  table_arn            = "arn:aws:dynamodb:us-east-1:123456789012:table/platform-dev-items"
  table_kms_key_arn    = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  kms_key_arn          = "arn:aws:kms:us-east-1:123456789012:key/66666666-7777-8888-9999-000000000000"
  permissions_boundary = "arn:aws:iam::123456789012:policy/platform-dev-boundary"
}

run "function_defaults" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.function_name == "platform-dev-api" && aws_lambda_function.this.tags["managed-by"] == "terraform"
    error_message = "The function name and tags come from the labels module."
  }

  assert {
    condition     = aws_lambda_function.this.runtime == "python3.13" && aws_lambda_function.this.handler == "app.handler" && aws_lambda_function.this.architectures == tolist(["arm64"])
    error_message = "The function should run app.handler on Python 3.13 and arm64."
  }

  assert {
    condition     = one(aws_lambda_function.this.tracing_config).mode == "Active"
    error_message = "X-Ray tracing must be active."
  }

  assert {
    condition     = aws_lambda_function.this.kms_key_arn == var.kms_key_arn
    error_message = "Environment variables must be encrypted with the customer-managed key."
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["TABLE_NAME"] == "platform-dev-items" && aws_lambda_function.this.environment[0].variables["TABLE_HASH_KEY"] == "id"
    error_message = "The function gets the table name and key through its environment."
  }

  assert {
    condition     = aws_lambda_function.this.reserved_concurrent_executions == -1 && aws_lambda_function.this.timeout == 10 && aws_lambda_function.this.memory_size == 128
    error_message = "Default: no reserved concurrency, 10 second timeout, 128 MB."
  }

  assert {
    condition     = one(aws_lambda_function.this.logging_config).log_format == "JSON" && one(aws_lambda_function.this.logging_config).log_group == "/aws/lambda/platform-dev-api"
    error_message = "The function should write JSON logs to the log group the module creates."
  }
}

run "logs_are_encrypted_and_expire" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_group.function.name == "/aws/lambda/platform-dev-api" && aws_cloudwatch_log_group.function.retention_in_days == 365 && aws_cloudwatch_log_group.function.kms_key_id == var.kms_key_arn
    error_message = "The function log group needs the conventional name, 365 days of retention and the key."
  }

  assert {
    condition     = aws_cloudwatch_log_group.access.name == "/aws/apigateway/platform-dev-api" && aws_cloudwatch_log_group.access.retention_in_days == 365 && aws_cloudwatch_log_group.access.kms_key_id == var.kms_key_arn
    error_message = "The access log group needs its own name, 365 days of retention and the key."
  }
}

run "role_is_least_privilege_and_bounded" {
  command = plan

  assert {
    condition     = module.role.permissions_boundary == var.permissions_boundary
    error_message = "The execution role must carry the permissions boundary."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.function.policy).Statement[0].Action == ["dynamodb:GetItem", "dynamodb:PutItem"] && jsondecode(aws_iam_role_policy.function.policy).Statement[0].Resource == var.table_arn
    error_message = "The role may only GetItem and PutItem on the one table."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.function.policy).Statement[1].Resource == var.table_kms_key_arn && jsondecode(aws_iam_role_policy.function.policy).Statement[1].Action == ["kms:Decrypt", "kms:GenerateDataKey"]
    error_message = "The role needs Decrypt and GenerateDataKey on the table's key."
  }

  assert {
    condition     = length([for s in jsondecode(aws_iam_role_policy.function.policy).Statement : s if s.Resource == "*"]) == 1 && [for s in jsondecode(aws_iam_role_policy.function.policy).Statement : s if s.Resource == "*"][0].Sid == "SendTraces"
    error_message = "Only the X-Ray statement may use Resource *."
  }

  assert {
    condition     = !anytrue([for s in jsondecode(aws_iam_role_policy.function.policy).Statement : contains(flatten([s.Action]), "dynamodb:*") || contains(flatten([s.Action]), "dynamodb:DeleteItem") || contains(flatten([s.Action]), "logs:CreateLogGroup")])
    error_message = "No wildcard DynamoDB actions, no DeleteItem, no CreateLogGroup."
  }
}

run "api_requires_iam_auth_and_is_throttled" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_api.this.protocol_type == "HTTP" && aws_apigatewayv2_api.this.name == "platform-dev-api"
    error_message = "It must be an HTTP API named from the labels module."
  }

  assert {
    condition     = length(aws_apigatewayv2_route.this) == 2 && alltrue([for r in aws_apigatewayv2_route.this : r.authorization_type == "AWS_IAM"])
    error_message = "Both routes must require AWS_IAM authorization."
  }

  assert {
    condition     = toset(keys(aws_apigatewayv2_route.this)) == toset(["GET /items/{id}", "PUT /items/{id}"])
    error_message = "Routes should be GET and PUT /items/{id}."
  }

  assert {
    condition     = one(aws_apigatewayv2_stage.default.default_route_settings).throttling_burst_limit == 50 && one(aws_apigatewayv2_stage.default.default_route_settings).throttling_rate_limit == 25
    error_message = "The stage should throttle by default."
  }

  assert {
    condition     = aws_apigatewayv2_stage.default.name == "$default" && aws_apigatewayv2_stage.default.auto_deploy && length(aws_apigatewayv2_stage.default.access_log_settings) == 1
    error_message = "The $default stage should auto-deploy and log access."
  }

  assert {
    condition     = aws_apigatewayv2_integration.function.payload_format_version == "2.0" && aws_apigatewayv2_integration.function.integration_type == "AWS_PROXY"
    error_message = "The integration should be an AWS_PROXY with payload format 2.0."
  }

  assert {
    condition     = aws_lambda_permission.api.principal == "apigateway.amazonaws.com" && aws_lambda_permission.api.action == "lambda:InvokeFunction"
    error_message = "Only API Gateway may invoke the function."
  }
}

run "ttl_is_passed_through" {
  command = plan

  variables {
    table_ttl_attribute_name = "expires_at"
    item_ttl_seconds         = 3600
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["TABLE_TTL_ATTRIBUTE"] == "expires_at" && aws_lambda_function.this.environment[0].variables["ITEM_TTL_SECONDS"] == "3600"
    error_message = "The TTL settings should reach the function."
  }
}

run "reserved_concurrency_and_sizing_can_change" {
  command = plan

  variables {
    reserved_concurrent_executions = 5
    memory_size                    = 256
    timeout                        = 20
  }

  assert {
    condition     = aws_lambda_function.this.reserved_concurrent_executions == 5 && aws_lambda_function.this.memory_size == 256 && aws_lambda_function.this.timeout == 20
    error_message = "The sizing variables should reach the function."
  }
}

run "bad_name_is_rejected" {
  command = plan

  variables {
    name = "Bad_Name"
  }

  expect_failures = [var.name]
}

run "key_alias_instead_of_arn_is_rejected" {
  command = plan

  variables {
    kms_key_arn = "alias/platform"
  }

  expect_failures = [var.kms_key_arn]
}

run "table_key_alias_is_rejected" {
  command = plan

  variables {
    table_kms_key_arn = "alias/platform"
  }

  expect_failures = [var.table_kms_key_arn]
}

run "bad_table_arn_is_rejected" {
  command = plan

  variables {
    table_arn = "platform-dev-items"
  }

  expect_failures = [var.table_arn]
}

run "bad_retention_is_rejected" {
  command = plan

  variables {
    log_retention_in_days = 45
  }

  expect_failures = [var.log_retention_in_days]
}

run "timeout_over_29_is_rejected" {
  command = plan

  variables {
    timeout = 30
  }

  expect_failures = [var.timeout]
}

run "bad_runtime_is_rejected" {
  command = plan

  variables {
    runtime = "nodejs22.x"
  }

  expect_failures = [var.runtime]
}

run "bad_memory_is_rejected" {
  command = plan

  variables {
    memory_size = 64
  }

  expect_failures = [var.memory_size]
}

run "bad_boundary_arn_is_rejected" {
  command = plan

  variables {
    permissions_boundary = "boundary"
  }

  expect_failures = [var.permissions_boundary]
}

run "negative_ttl_seconds_is_rejected" {
  command = plan

  variables {
    item_ttl_seconds = -1
  }

  expect_failures = [var.item_ttl_seconds]
}
