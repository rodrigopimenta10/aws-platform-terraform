# A small serverless API: an HTTP API in API Gateway in front of one Python Lambda function that reads and
# writes a DynamoDB table (modules/table).
#   - Lambda runs a function on demand and bills per invocation; there is no server to patch,
#   - an API Gateway HTTP API turns an HTTPS request into a call to that function,
#   - callers must sign requests with AWS credentials (SigV4, authorization type AWS_IAM), so the API is never open,
#   - the function's role allows GetItem and PutItem on the one table and nothing else,
#   - X-Ray tracing is on, and both log groups keep their logs for a set time, encrypted with a customer-managed key.

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name]
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  name       = module.labels.names[var.name]
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  # Log group names are fixed by convention (/aws/lambda/<function>), and the function would otherwise create
  # its own unencrypted group with no retention on first use. Creating the group first puts the settings on it.
  function_log_group_name = "/aws/lambda/${local.name}"
  access_log_group_name   = "/aws/apigateway/${local.name}"

  # Built from the name, not read from the log group, so the policy below is known at plan time.
  function_log_group_arn = "arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:${local.function_log_group_name}"

  tags = merge(module.labels.tags, { Name = local.name })
}

# ---------------------------------------------------------------------------------------------
# Function code: zipped from src/ at plan time, so a change to app.py changes the hash and redeploys.
# ---------------------------------------------------------------------------------------------
data "archive_file" "function" {
  type        = "zip"
  source_dir  = "${path.module}/src"
  output_path = "${path.module}/.build/${local.name}.zip"
}

# ---------------------------------------------------------------------------------------------
# Logs
# ---------------------------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "function" {
  name              = local.function_log_group_name
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn

  tags = local.tags
}

resource "aws_cloudwatch_log_group" "access" {
  name              = local.access_log_group_name
  retention_in_days = var.log_retention_in_days
  kms_key_id        = var.kms_key_arn

  tags = local.tags
}

# ---------------------------------------------------------------------------------------------
# Execution role: the identity the function runs as. Created through modules/iam-role, so it cannot exist
# without a permissions boundary.
# ---------------------------------------------------------------------------------------------
module "role" {
  source = "../iam-role"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  name        = var.name
  description = "Execution role of the ${local.name} Lambda function"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        # Stops the Lambda service being tricked into acting for another account (the confused-deputy problem).
        StringEquals = { "aws:SourceAccount" = local.account_id }
      }
    }]
  })

  permissions_boundary = var.permissions_boundary
}

locals {
  function_policy = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadAndWriteOneTable"
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:PutItem"]
        Resource = var.table_arn
      },
      {
        # The table is encrypted with a customer-managed key. DynamoDB uses the caller's permissions on the key,
        # and PutItem needs GenerateDataKey as well as Decrypt.
        Sid      = "UseTheTableKey"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource = var.table_kms_key_arn
      },
      {
        # Lambda decrypts the encrypted environment variables with the caller's permissions at cold start.
        Sid      = "DecryptEnvironmentVariables"
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = var.kms_key_arn
      },
      {
        # Only this function's log group, and no CreateLogGroup: Terraform creates the group, with a key.
        Sid      = "WriteOwnLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${local.function_log_group_arn}:*"
      },
      {
        # X-Ray's write actions do not support resource-level permissions, so "*" is the only possible value.
        # They can only add trace data, not read it.
        Sid      = "SendTraces"
        Effect   = "Allow"
        Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
        Resource = "*"
      },
    ]
  }
}

resource "aws_iam_role_policy" "function" {
  name   = "${var.name}-function"
  role   = module.role.role_name
  policy = jsonencode(local.function_policy)
}

# ---------------------------------------------------------------------------------------------
# The function
# ---------------------------------------------------------------------------------------------
resource "aws_lambda_function" "this" {
  #checkov:skip=CKV_AWS_117:The function only calls AWS APIs through public endpoints. Putting it in a VPC would need NAT or endpoints (about $30 a month and more) for no isolation gain here.
  #checkov:skip=CKV_AWS_116:A dead-letter queue only applies to asynchronous invocation. API Gateway calls the function synchronously, and the caller gets the error.
  #checkov:skip=CKV_AWS_272:Code signing needs a signing profile and an AWS Signer setup that is out of scope for this module; the code is built from this repo by Terraform.
  #checkov:skip=CKV_AWS_115:Reserved concurrency is optional (reserved_concurrent_executions). New accounts cannot reserve any, so the API's throttling limits are the always-on cap.
  function_name = local.name
  description   = "HTTP API handler for ${var.table_name}"
  role          = module.role.role_arn

  runtime       = var.runtime
  handler       = "app.handler"
  architectures = ["arm64"] # Graviton: about 20% cheaper per millisecond than x86_64.

  filename         = data.archive_file.function.output_path
  source_code_hash = data.archive_file.function.output_base64sha256

  memory_size                    = var.memory_size
  timeout                        = var.timeout
  reserved_concurrent_executions = coalesce(var.reserved_concurrent_executions, -1)
  kms_key_arn                    = var.kms_key_arn

  environment {
    variables = {
      TABLE_NAME          = var.table_name
      TABLE_HASH_KEY      = var.table_hash_key
      TABLE_TTL_ATTRIBUTE = var.table_ttl_attribute_name == null ? "" : var.table_ttl_attribute_name
      ITEM_TTL_SECONDS    = tostring(var.item_ttl_seconds)
    }
  }

  tracing_config {
    mode = "Active"
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.function.name
  }

  tags = local.tags

  depends_on = [aws_iam_role_policy.function]
}

# ---------------------------------------------------------------------------------------------
# The HTTP API
# ---------------------------------------------------------------------------------------------
resource "aws_apigatewayv2_api" "this" {
  name          = local.name
  description   = "HTTP API in front of ${local.name}"
  protocol_type = "HTTP"

  # The default endpoint is the only one; a custom domain comes later, and the API is not public anyway.
  tags = local.tags
}

resource "aws_apigatewayv2_integration" "function" {
  api_id                 = aws_apigatewayv2_api.this.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.this.invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

locals {
  routes = ["GET /items/{id}", "PUT /items/{id}"]
}

resource "aws_apigatewayv2_route" "this" {
  for_each = toset(local.routes)

  api_id    = aws_apigatewayv2_api.this.id
  route_key = each.value
  target    = "integrations/${aws_apigatewayv2_integration.function.id}"

  # AWS_IAM: the caller signs the request with AWS credentials and IAM decides, so there is no anonymous access.
  authorization_type = "AWS_IAM"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.this.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = var.throttling_burst_limit
    throttling_rate_limit  = var.throttling_rate_limit
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.access.arn
    format = jsonencode({
      requestId        = "$context.requestId"
      requestTime      = "$context.requestTime"
      httpMethod       = "$context.httpMethod"
      routeKey         = "$context.routeKey"
      status           = "$context.status"
      responseLatency  = "$context.responseLatency"
      integrationError = "$context.integrationErrorMessage"
      callerArn        = "$context.identity.userArn"
    })
  }

  tags = local.tags
}

# Lets API Gateway (and only this API) invoke the function.
resource "aws_lambda_permission" "api" {
  statement_id  = "AllowInvokeFromThisApi"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.this.execution_arn}/*/*"
}
