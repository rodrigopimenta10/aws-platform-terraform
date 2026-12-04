output "budget_name" {
  description = "Name of the budget, <project>-<environment>-monthly."
  value       = aws_budgets_budget.this.name
}

output "budget_arn" {
  description = "ARN of the budget."
  value       = aws_budgets_budget.this.arn
}

output "limit_amount" {
  description = "Monthly limit in US dollars, as a string (the form AWS stores it in)."
  value       = aws_budgets_budget.this.limit_amount
}

output "notifications" {
  description = "The alerts the budget sends, as a list of { type, threshold } where type is FORECASTED or ACTUAL and threshold is a percentage of the limit."
  value       = local.notifications
}
