# A DynamoDB table. DynamoDB is AWS's managed key-value and document database: you look items up by a key
# instead of writing SQL joins, and AWS handles the servers, replication across three Availability Zones and
# scaling. Settings that cannot be loosened by a variable:
#   - on-demand billing (PAY_PER_REQUEST): no capacity to size, you pay per read and write,
#   - point-in-time recovery (PITR) is on, so any second of the last N days can be restored,
#   - the table is encrypted with a customer-managed KMS key,
#   - items expire on their own through a TTL attribute (unless ttl_attribute_name is set to null).

module "labels" {
  source = "../labels"

  project     = var.project
  environment = var.environment
  owner       = var.owner
  components  = [var.name]
}

locals {
  table_name = module.labels.names[var.name]

  # Every key attribute has to be declared; DynamoDB is schemaless for everything else.
  attributes = merge(
    { (var.hash_key) = var.hash_key_type },
    var.range_key == null ? {} : { (var.range_key) = var.range_key_type },
  )
}

resource "aws_dynamodb_table" "this" {
  name         = local.table_name
  billing_mode = "PAY_PER_REQUEST"

  hash_key  = var.hash_key
  range_key = var.range_key

  dynamic "attribute" {
    for_each = local.attributes

    content {
      name = attribute.key
      type = attribute.value
    }
  }

  point_in_time_recovery {
    enabled                 = true
    recovery_period_in_days = var.pitr_recovery_period_in_days
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = var.kms_key_arn
  }

  # DynamoDB deletes an expired item some time after the timestamp passes (usually within minutes to hours,
  # at most about two days), so reads must still filter on the attribute if expiry has to be exact.
  ttl {
    enabled        = var.ttl_attribute_name != null
    attribute_name = var.ttl_attribute_name == null ? "" : var.ttl_attribute_name
  }

  deletion_protection_enabled = var.deletion_protection_enabled

  tags = merge(module.labels.tags, { Name = local.table_name })
}
