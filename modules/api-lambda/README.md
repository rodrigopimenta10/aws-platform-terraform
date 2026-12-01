# api-lambda

A small serverless API. **Lambda** runs a function on demand and bills per invocation, so there is no server to
patch. An **API Gateway HTTP API** is the front door: it turns an HTTPS request into a call to that function.
The function (Python) stores and fetches JSON items in a DynamoDB table ([`modules/table`](../table/)).

| Route | What it does |
|-------|--------------|
| `GET /items/{id}` | Returns the item with that id as JSON, or `404`. |
| `PUT /items/{id}` | Stores the JSON object in the body under that id (the id in the URL wins over any `id` in the body). |

| Setting | Value | Why |
|---------|-------|-----|
| Authorization | `AWS_IAM` on every route | Callers sign requests with AWS credentials (SigV4) and IAM decides. There is no anonymous access, and no authorizer to build. |
| Execution role | `GetItem` and `PutItem` on one table, plus its key | The function cannot delete items, scan the table or touch anything else. The role is made with [`iam-role`](../iam-role/), so it must carry a permissions boundary. |
| Tracing | X-Ray `Active` | Every request leaves a trace showing time spent in Lambda and DynamoDB. |
| Logs | JSON, KMS-encrypted, retention `log_retention_in_days` (365) | Terraform creates the log groups first. Otherwise Lambda creates its own on first run, unencrypted and kept forever. |
| Throttling | 50 burst, 25 requests/second per route | A runaway client or a retry loop gets `429` instead of a large bill. |
| Architecture | `arm64` (Graviton) | About 20% cheaper per millisecond than x86 for the same Python. |

Names and tags come from the [`labels`](../labels/) module: `name = "api"` gives the function and API
`<project>-<environment>-api`.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project` | `string` | n/a (required) | Passed to `labels`. |
| `environment` | `string` | n/a (required) | `dev`, `staging`, `prod` or `live`. |
| `owner` | `string` | n/a (required) | Owner tag value. |
| `name` | `string` | n/a (required) | Lowercase words. |
| `table_name` | `string` | n/a (required) | Table the function uses (`modules/table` output `table_name`). |
| `table_arn` | `string` | n/a (required) | Its ARN, the only resource the role may touch. |
| `table_hash_key` | `string` | `"id"` | Partition key attribute. Must be a string key. |
| `table_ttl_attribute_name` | `string` | `null` | The table's TTL attribute. With `item_ttl_seconds` it makes every stored item expire. |
| `item_ttl_seconds` | `number` | `0` | Item lifetime in seconds; `0` stores items with no expiry. |
| `table_kms_key_arn` | `string` | n/a (required) | Key that encrypts the table. The role gets `kms:Decrypt` and `kms:GenerateDataKey` on it. |
| `kms_key_arn` | `string` | n/a (required) | Key for the environment variables and both log groups. May be the same key. |
| `permissions_boundary` | `string` | `null` | Boundary policy ARN. Required in practice: the role fails its precondition without it. |
| `runtime` | `string` | `"python3.13"` | A Python 3 runtime. |
| `memory_size` | `number` | `128` | MB, 128 to 10240. |
| `timeout` | `number` | `10` | Seconds, 1 to 29 (the HTTP API gives up after 30). |
| `reserved_concurrent_executions` | `number` | `null` | Concurrency reserved for this function. `null` shares the account pool. |
| `log_retention_in_days` | `number` | `365` | A value CloudWatch Logs accepts. |
| `throttling_burst_limit` | `number` | `50` | Requests accepted at once. |
| `throttling_rate_limit` | `number` | `25` | Steady requests per second, per route. |

## Outputs

| Name | Description |
|------|-------------|
| `function_name`, `function_arn` | The Lambda function. |
| `role_arn`, `role_name` | Its execution role. |
| `api_id`, `api_endpoint` | The HTTP API and its base URL (`https://<id>.execute-api.<region>.amazonaws.com`). |
| `api_execution_arn` | To let a role call the API, allow `execute-api:Invoke` on `<api_execution_arn>/*/GET/items/*`. |
| `function_log_group_name`, `access_log_group_name` | The two CloudWatch log groups. |

## Example

```hcl
module "key" {
  source      = "../kms"
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  purpose     = "api"
  description = "Encrypts the items table, the API's logs and environment"

  # CloudWatch Logs must be allowed to use the key, one statement per log group (see the README of modules/kms).
  service_grants = {
    FunctionLogs = {
      service            = "logs.us-east-1.amazonaws.com"
      encryption_context = { "aws:logs:arn" = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/lambda/platform-dev-api" }
    }
    AccessLogs = {
      service            = "logs.us-east-1.amazonaws.com"
      encryption_context = { "aws:logs:arn" = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/apigateway/platform-dev-api" }
    }
  }
}

module "table" {
  source      = "../table"
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "items"
  kms_key_arn = module.key.key_arn
}

module "api" {
  source      = "../api-lambda"
  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "api"

  table_name               = module.table.table_name
  table_arn                = module.table.table_arn
  table_hash_key           = module.table.hash_key
  table_ttl_attribute_name = module.table.ttl_attribute_name
  item_ttl_seconds         = 86400
  table_kms_key_arn        = module.key.key_arn
  kms_key_arn              = module.key.key_arn
  permissions_boundary     = module.boundary.policy_arn
}
```

Calling it: the request must be signed, for example `curl --aws-sigv4 "aws:amz:us-east-1:execute-api" --user "$AWS_ACCESS_KEY_ID:$AWS_SECRET_ACCESS_KEY" -X PUT -d '{"note":"hi"}' "$(terraform output -raw api_endpoint)/items/42"`. An unsigned request gets `403`.

## Why it's built this way

- **IAM authorization, not an open API.** An API with no authorizer is public. A JWT or Lambda authorizer needs an identity provider, which this platform does not have yet. `AWS_IAM` needs nothing extra and works with the roles the platform already creates. The cost is that browsers and third parties cannot call it directly; add a Cognito JWT authorizer when they must.
- **HTTP API, not REST API.** An HTTP API is roughly 70% cheaper per request and has lower latency. A REST API adds API keys, usage plans, request validation and WAF. None of those are needed here.
- **The role is written by hand, not `AWSLambdaBasicExecutionRole`.** That managed policy allows `logs:CreateLogGroup` on `*`, which would let the function recreate an unencrypted log group. The inline policy has five statements; the only `Resource: "*"` is X-Ray's write actions, which do not support resource-level permissions.
- **Two keys on the role.** Encryption turns up twice. The table's key needs `Decrypt` and `GenerateDataKey` (a missing one fails every call with `AccessDeniedException` even when DynamoDB permissions look right). The environment-variable key needs `Decrypt` at cold start. They may be the same key.
- **No VPC.** The function only talks to AWS APIs over their public endpoints, with TLS and IAM. A VPC would need NAT or endpoints (tens of dollars a month) and adds cold-start time, for no isolation benefit here. Put it in one when it must reach a private database.
- **No reserved concurrency by default.** New AWS accounts have a low concurrency quota and AWS refuses a reservation that would leave under 100 unreserved. The API's throttling is the always-on cap; set `reserved_concurrent_executions` once the quota is raised.
- **`archive_file` at plan time.** The zip is built from `src/` on every plan and its hash is the `source_code_hash`, so editing `app.py` redeploys the function. The trade-off is that the zip is built wherever Terraform runs, so a dependency with compiled code (needing a Linux build) would need a separate build step. This function uses only `boto3`, which the Lambda runtime already ships.
- **`checkov` skips.** `CKV_AWS_117` (VPC), `CKV_AWS_116` (dead-letter queue, which applies only to asynchronous invocation), `CKV_AWS_272` (code signing) and `CKV_AWS_115` (reserved concurrency) are skipped inline, each with its reason.

## How it's tested

- **Unit (`tests/unit.tftest.hcl`, mock provider, plan only):** function settings (runtime, arm64, active tracing, key, environment), log groups (names, retention, key), the role's boundary and policy statements (exactly `GetItem` and `PutItem` on the table, the table key, only X-Ray on `*`, no `DeleteItem`, no `CreateLogGroup`), both routes require `AWS_IAM`, throttling, the stage and permission for API Gateway, and every `validation` block.
- **Integration (`tests/integration.tftest.hcl`, Moto):** builds a key, a table and a permissions boundary, then applies the module and reads back the function, the role's boundary, retention, the routes and the stage.
- **What Moto does not cover:** it never invokes the function (that needs Docker) and it does not check IAM, so the policy's correctness and a real request through the API are checked by the live drill and by reading the policy in the unit test. The Python in `src/app.py` has no automated test yet.
