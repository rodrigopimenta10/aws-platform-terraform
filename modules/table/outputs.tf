output "table_name" {
  description = "Name of the table, <project>-<environment>-<name>. What SDK calls (GetItem, PutItem, Query) take."
  value       = aws_dynamodb_table.this.name
}

output "table_arn" {
  description = "ARN of the table, for IAM policies (grant dynamodb:GetItem and friends on this ARN, and on <arn>/index/* if you add indexes)."
  value       = aws_dynamodb_table.this.arn
}

output "hash_key" {
  description = "Name of the partition (hash) key attribute."
  value       = aws_dynamodb_table.this.hash_key
}

output "range_key" {
  description = "Name of the sort (range) key attribute, or null if the table has none."
  value       = aws_dynamodb_table.this.range_key
}

output "ttl_attribute_name" {
  description = "Attribute DynamoDB reads as the expiry time (a number: Unix epoch seconds), or null if TTL is off."
  value       = var.ttl_attribute_name
}
