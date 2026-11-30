# table

**DynamoDB** is AWS's managed key-value and document database. Instead of SQL joins you fetch an item by its
key, and AWS runs the servers, copies the data across three Availability Zones and scales for you. This module
creates one table with the settings a production table needs and no way to switch them off.

| Setting | Value | Why |
|---------|-------|-----|
| Billing | on-demand (`PAY_PER_REQUEST`) | No read/write capacity to size or forecast; you pay per request. An idle table costs close to nothing. |
| Point-in-time recovery (PITR) | on, 35-day window by default | Lets you restore the table to any second in the window, which is the answer to "someone deleted or overwrote the wrong items". |
| Encryption | SSE-KMS, your key | Items are encrypted at rest with a customer-managed key ([`modules/kms`](../kms/)), so reading them needs permission on the key too. |
| TTL (time to live) | on, attribute `expires_at` | Items carry an expiry time and DynamoDB deletes them for free in the background. Set `ttl_attribute_name = null` to turn it off. |
| Deletion protection | on | `DeleteTable` (and `terraform destroy`) is refused until it is set back to `false`. |

Names and tags come from the [`labels`](../labels/) module: `name = "items"` gives `<project>-<environment>-items`.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project` | `string` | n/a (required) | Passed to `labels`. |
| `environment` | `string` | n/a (required) | `dev`, `staging`, `prod` or `live`. |
| `owner` | `string` | n/a (required) | Owner tag value. |
| `name` | `string` | n/a (required) | Lowercase words. |
| `kms_key_arn` | `string` | n/a (required) | ARN (not alias) of the KMS key. |
| `hash_key` | `string` | `"id"` | Partition key attribute name. |
| `hash_key_type` | `string` | `"S"` | `S`, `N` or `B`. |
| `range_key` | `string` | `null` | Optional sort key attribute name; must differ from `hash_key`. |
| `range_key_type` | `string` | `"S"` | `S`, `N` or `B`; ignored without a `range_key`. |
| `ttl_attribute_name` | `string` | `"expires_at"` | Number attribute holding the expiry time (Unix epoch seconds). `null` turns TTL off. |
| `pitr_recovery_period_in_days` | `number` | `35` | PITR window, 1 to 35. |
| `deletion_protection_enabled` | `bool` | `true` | Refuse deletes. Throwaway stacks set it to `false`. |

## Outputs

| Name | Description |
|------|-------------|
| `table_name` | `<project>-<environment>-<name>`, what SDK calls take. |
| `table_arn` | For IAM policies (add `/index/*` for secondary indexes). |
| `hash_key`, `range_key` | The key attribute names (`range_key` is `null` without one). |
| `ttl_attribute_name` | The expiry attribute, or `null`. |

## Example

```hcl
module "kms_table" {
  source = "../../modules/kms"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  purpose     = "table"
  description = "Encrypts platform tables"
}

module "orders_table" {
  source = "../../modules/table"

  project     = "platform"
  environment = "dev"
  owner       = "platform-team"
  name        = "orders"
  kms_key_arn = module.kms_table.key_arn

  hash_key       = "customer_id"
  range_key      = "order_ts"
  range_key_type = "N"
}
```

A client of this table needs `dynamodb:GetItem`, `PutItem` and so on on `table_arn`, **and** `kms:Decrypt` plus
`kms:GenerateDataKey` on the key. Missing the key permissions shows up as `AccessDeniedException` even though the
DynamoDB permissions look right.

## Why it's built this way
- **On-demand, not provisioned.** Provisioned capacity is cheaper at steady, predictable load but throttles when
  you under-guess and wastes money when you over-guess. A platform starter should not need capacity planning;
  switch a hot table to provisioned with auto scaling later, from real numbers.
- **PITR is not optional.** Without it, an accidental `DeleteItem` loop or a bad deploy is unrecoverable (on-demand
  backups only cover the moments you remembered to take them). It costs a per-GB-month fee on stored data.
- **Customer-managed key.** DynamoDB always encrypts; the choice is who owns the key. With your own key you can
  restrict, audit (CloudTrail logs every use) and revoke access. The cost is a KMS key and the extra permission
  above.
- **TTL on by default.** Most application tables hold sessions, tokens or cached data that should not live
  forever, and TTL deletes them at no cost. Expiry is not instant (it can lag by up to about two days), so a reader
  that must never see an expired item should also filter on the attribute.
- **Deletion protection on by default.** Terraform will happily replace or destroy a table when a key attribute
  changes; the protection turns that into an error you have to acknowledge.
- **One key schema, no secondary indexes yet.** Add global or local secondary indexes when an access pattern needs
  them, not before.

## Tests
- `tests/unit.tftest.hcl` (mock provider, plan only): names and tags, on-demand billing, PITR, encryption, TTL,
  deletion protection, simple and composite keys, and every `validation` block.
- `tests/integration.tftest.hcl` (Moto): applies a KMS key and a table with a composite key and reads back the keys,
  TTL, PITR and billing mode, then switches deletion protection off so the test can tear the table down (Moto
  enforces the protection, like AWS). Moto does not check that callers hold permission on the KMS key; the live
  drill covers real encryption.
