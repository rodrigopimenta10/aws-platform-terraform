# budget

**AWS Budgets** watches the cost data of an AWS account and sends an alert when spending crosses a line you
drew. This module creates one **monthly cost budget** with a dollar limit and **forecast alerts** at 80% and 100%
of it. A *forecast* alert fires when AWS predicts, from this month's usage so far, that the month will end at or
above the threshold, so it can warn you on day 10 about a bill you would otherwise discover on day 30. A budget
never stops or deletes anything: it only tells a human.

| Setting | Value | Why |
|---------|-------|-----|
| Type, period, unit | `COST`, `MONTHLY`, USD | The bill is monthly; usage budgets (GB, hours) are a different tool. |
| Forecast alerts | at `forecast_thresholds` (default 80 and 100 percent) | A warning with time to react, then "you are going to overspend". |
| Actual alerts | at `actual_thresholds` (default none) | Add `[100]` to also hear when the money is really spent. Unlike forecasts they work from day one. |
| Recipients | emails and/or SNS topics, required | An alert with no recipient is silent, so a plan with neither is refused. |
| Credits and refunds | not subtracted (`include_credits_and_refunds = false`) | The budget tracks what the platform would cost at list price, so credits cannot hide a runaway bill. |
| Support and tax | included | The number should match the invoice. |

Names and tags come from the [`labels`](../labels/) module: the budget is called `<project>-<environment>-monthly`.

## Inputs

| Name | Type | Default | Description |
|------|------|---------|-------------|
| `project` | `string` | n/a (required) | Passed to `labels`. |
| `environment` | `string` | n/a (required) | `dev`, `staging`, `prod` or `live`. |
| `owner` | `string` | n/a (required) | Owner tag value. |
| `limit_amount` | `number` | n/a (required) | Monthly limit in US dollars, above 0. |
| `forecast_thresholds` | `list(number)` | `[80, 100]` | Percentages of the limit; alert when the *forecast* reaches one. At least one, no duplicates. |
| `actual_thresholds` | `list(number)` | `[]` | Percentages of the limit; alert when *actual* spend reaches one. |
| `subscriber_emails` | `list(string)` | `[]` | Emails that get every alert (at most 10). |
| `subscriber_sns_topic_arns` | `list(string)` | `[]` | SNS topics that get every alert (at most 10). At least one email or topic is required. |
| `cost_filter_tags` | `map(string)` | `{}` | Count only resources with all these tags. Empty means the whole account. |
| `include_credits_and_refunds` | `bool` | `false` | Let credits and refunds reduce the spend the budget sees. |

## Outputs

| Name | Description |
|------|-------------|
| `budget_name` | `<project>-<environment>-monthly`. |
| `budget_arn` | ARN of the budget. |
| `limit_amount` | The limit in dollars, as the string AWS stores. |
| `notifications` | List of `{ type, threshold }` for the alerts the budget sends. |

## Example

```hcl
module "budget" {
  source = "../../modules/budget"

  project     = "platform"
  environment = "prod"
  owner       = "platform-team"

  limit_amount      = 500
  subscriber_emails = ["finops@example.com"]
  actual_thresholds = [100]
}
```

Sending to an SNS topic (so the alert can reach chat or a pager) needs two grants, or AWS refuses the budget:

```hcl
# Topic policy statement: let the Budgets service publish.
{
  Effect    = "Allow"
  Principal = { Service = "budgets.amazonaws.com" }
  Action    = "SNS:Publish"
  Resource  = aws_sns_topic.budget.arn
}
# If the topic is encrypted, add budgets.amazonaws.com to the KMS key too:
#   modules/kms:  service_grants = { Budgets = { service = "budgets.amazonaws.com" } }
```

## Why it's built this way

- **Forecast first.** An actual alert at 100% tells you the money is gone. A forecast alert at 80% tells you
  while there is still time to turn something off. The forecast needs usage history (AWS asks for about five weeks
  in an account), so a brand-new account stays quiet until then; add `actual_thresholds` if that matters.
- **Alerts go to people, not to actions.** AWS Budgets can also attach *budget actions* (apply a deny policy, stop
  instances). This module leaves them out: an automatic action on a shared account needs its own threat model.
- **Billing data lags.** Cost data arrives a few hours late and is refreshed up to three times a day, so a budget
  is a smoke detector for days, not a circuit breaker for minutes. For minutes, use the CloudWatch alarms in
  [`observability`](../observability/).
- **The limit is a plain number, not a variable per environment.** Each environment instantiates the module with
  its own limit; there is no hidden default that makes a forgotten budget look configured.
- **Tag filters need activation.** `cost_filter_tags` only works for tag keys activated as *cost allocation tags*
  in the billing console (a manual, account-level step Terraform cannot do from here), and they take up to a day
  to apply. Leave it empty for an account-wide budget.
- **Cost:** the first two budgets of an account are free (alerts only, no actions); after that a budget bills
  about $0.02 a day. Check the AWS Budgets pricing page, as prices change.

## Testing

- **Unit (mock provider):** 16 runs: name, type and unit; the default 80/100 forecast pair; subscribers on every
  alert; actual alerts; custom thresholds; tag filter format; credits switch; topic-only recipients; and six
  validations, including the "no recipient" refusal.
- **Moto: none.** Moto can create a budget but not read its alerts back (`DescribeSubscribersForNotification`
  raises "not implemented"), and the AWS provider calls that after creating each notification, so an apply waits
  and retries until it times out. Following the roadmap's rule, this module is covered by mock-provider unit tests
  only, and the live drill is the real-AWS check.
- **Not covered:** that AWS really delivers the email or SNS message, and that the forecast fires. Only a real
  account with history shows that.
