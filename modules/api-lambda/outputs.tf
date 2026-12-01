output "function_name" {
  description = "Name of the Lambda function, <project>-<environment>-<name>."
  value       = aws_lambda_function.this.function_name
}

output "function_arn" {
  description = "ARN of the Lambda function."
  value       = aws_lambda_function.this.arn
}

output "role_arn" {
  description = "ARN of the function's execution role."
  value       = module.role.role_arn
}

output "role_name" {
  description = "Name of the function's execution role."
  value       = module.role.role_name
}

output "api_id" {
  description = "ID of the HTTP API."
  value       = aws_apigatewayv2_api.this.id
}

output "api_endpoint" {
  description = "Base URL of the API, https://<id>.execute-api.<region>.amazonaws.com. Callers must sign requests with SigV4 (AWS_IAM); an unsigned request gets 403."
  value       = aws_apigatewayv2_api.this.api_endpoint
}

output "api_execution_arn" {
  description = "Execution ARN of the API. To let a role call it, allow execute-api:Invoke on <this>/*/GET/items/* (or PUT)."
  value       = aws_apigatewayv2_api.this.execution_arn
}

output "function_log_group_name" {
  description = "CloudWatch log group of the function, /aws/lambda/<function name>."
  value       = aws_cloudwatch_log_group.function.name
}

output "access_log_group_name" {
  description = "CloudWatch log group that receives the API's access logs."
  value       = aws_cloudwatch_log_group.access.name
}
