# Deploy it yourself

A walkthrough to apply `envs/dev` in **your own** AWS account, look at what it built, take screenshots, and
destroy it. Nothing in this repo does this for you: the daily Claude run never holds AWS credentials (see
[CLAUDE.md](../CLAUDE.md)), and the one automated real apply is the [live drill](../live/README.md), which
runs in a separate account setup.

> **This costs real money, by the hour.** `envs/dev` today builds the milestone 1 network: a VPC, one shared
> NAT gateway, four interface endpoints and flow logs. The hourly price is in [the cost table](#what-it-costs).
> Budget for under $1 if you destroy within a few hours, and **destroy the same day**. A forgotten
> deployment is about $120 a month.

## What you will build

```mermaid
flowchart TB
  subgraph acct[Your AWS account, us-east-1]
    subgraph vpc[VPC 10.0.0.0/16]
      pub[Public subnets<br/>NAT gateway] --> igw[Internet gateway]
      priv[Private subnets<br/>interface endpoints] --> pub
      iso[Isolated subnets<br/>no internet route]
    end
    s3e[S3 gateway endpoint<br/>free] -.-> priv
    fl[Flow logs] --> cw[(CloudWatch log group)]
    vpc --> fl
  end
```

Three subnet tiers per availability zone (AZ, a physically separate data centre in a region): public (can
reach the internet directly), private (reaches it only through the NAT gateway) and isolated (no route out
at all). The endpoints let private subnets reach ECR, STS and CloudWatch Logs without going through the NAT
gateway.

## Before you start

1. **Use a throwaway or sandbox AWS account**, not one that holds anything you care about. A brand-new
   account also gets [free-tier credits](https://aws.amazon.com/free/); they can cover this walkthrough, but
   check your balance first, because NAT gateways and interface endpoints are not part of the always-free tier.
2. **Protect the account before creating anything.**
   - Sign in as an IAM Identity Center or IAM *admin user*, never as the root user (the account's all-powerful
     email login). Turn on MFA (a second login factor) for it.
   - Create a monthly budget with an alert, in the console under *Billing and Cost Management > Budgets*, for
     something like $10. Budget emails lag real spend by hours, so this is a smoke alarm, not a brake.
3. **Install the tools** with `scripts/bootstrap.sh`, then `. ~/.local/aws-platform-tools/env.sh`. This puts the
   pinned Terraform and AWS-ready linters on your PATH.
4. **Give Terraform credentials without writing keys into files.** Use `aws configure sso` followed by
   `aws sso login`, or `export AWS_PROFILE=<your-profile>`. Never put access keys in the repo: it is public.
5. Check which account you are about to touch:
   ```bash
   aws sts get-caller-identity   # read the Account field; make sure it is the sandbox
   ```

## Step 1: plan

```bash
cd envs/dev
terraform init
terraform plan -var owner=your-name -var az_count=2 -out=dev.tfplan
```

`az_count=2` uses two AZs instead of the default three, which removes a third of the endpoint cost and
still shows the multi-AZ layout. `plan` creates nothing: it lists what *would* be created. Read it. You
should see a VPC, subnets, route tables, one NAT gateway with an Elastic IP (a fixed public address), four
interface endpoints and their security groups, one S3 gateway endpoint, a flow log and a log group. If the
plan includes anything else, stop and find out why.

## Step 2: apply, and start the clock

```bash
terraform apply dev.tfplan
date -u   # write this down: billing is hourly from about now
```

The NAT gateway takes about two minutes to become available; the endpoints a minute or two more.

State stays in a local `terraform.tfstate` file in `envs/dev/`. That is fine for a short session. **Do not
delete that file before you destroy**, or Terraform will no longer know what to delete. (For a longer-lived
setup, bootstrap the S3 state backend first: see [envs/dev/README.md](../envs/dev/README.md#bootstrapping-state).)

## Step 3: look at it

In the console (region selector: **N. Virginia**), open *VPC* and check:

| Page | What to see | Screenshot name |
|---|---|---|
| *Your VPCs* > the `platform-dev` VPC > *Resource map* | Subnets in each AZ, route tables, the NAT gateway and internet gateway wired up | `resource-map.png` |
| *NAT gateways* | One gateway, state **Available**, in a public subnet | `nat-gateway.png` |
| *Endpoints* | Four interface endpoints (**Available**) and one S3 gateway endpoint | `endpoints.png` |
| *CloudWatch > Log groups* | The flow log group, with log streams after a few minutes | `flow-logs.png` |

Screenshots go in a scratch folder **outside the repo**, or carefully blanked. Console pages show your 12-digit
account ID in the top-right menu and inside ARNs; a public repo must never contain it. The automated drills
redact it for you; by hand, crop or blur it.

From the CLI, read-only checks that prove the same things:

```bash
terraform output                                   # VPC ID, subnet IDs, NAT gateway ID
aws ec2 describe-nat-gateways --filter Name=state,Values=available \
  --query 'NatGateways[].{id:NatGatewayId,az:SubnetId}'
aws ec2 describe-vpc-endpoints --query 'VpcEndpoints[].[ServiceName,State]' --output table
```

## Step 4: destroy

```bash
terraform destroy -var owner=your-name -var az_count=2
```

Type `yes` when it lists the resources. Then **prove nothing is left**, because "destroy printed success" is
not the same as "nothing is billing":

```bash
terraform state list                    # should print nothing
aws ec2 describe-nat-gateways --filter Name=state,Values=pending,available \
  --query 'NatGateways[].NatGatewayId'  # should print []
aws ec2 describe-addresses --query 'Addresses[].PublicIp'     # [] : no stray Elastic IPs
aws ec2 describe-vpc-endpoints --query 'VpcEndpoints[].VpcEndpointId'   # []
```

Also open *Billing > Cost Explorer* the next day: a service you did not expect, still growing, means a leak.
A KMS key (if you added one) is never deleted instantly; it waits out a 7 to 30 day window, unused and not billed
after the first month's fee.

## What it costs

Prices are for us-east-1 and change; check [VPC pricing](https://aws.amazon.com/vpc/pricing/) and
[CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/) before you apply. Ratio and order of
magnitude matter more than the cents.

| Resource | Count at `az_count=2` | Rough price | Per hour |
|---|---|---|---|
| NAT gateway (shared, [ADR 0004](adr/0004-nat-gateway-strategy.md)) | 1 | $0.045/h plus $0.045/GB processed | $0.045 |
| Interface endpoints (ECR API, ECR DKR, STS, Logs) | 4 endpoints x 2 AZs = 8 | $0.01/h each plus $0.01/GB | $0.08 |
| Public IPv4 address (the NAT gateway's Elastic IP) | 1 | $0.005/h | $0.005 |
| S3 gateway endpoint, VPC, subnets, route tables, internet gateway | n/a | free | $0 |
| Flow logs to CloudWatch Logs | little traffic | $0.50/GB ingested | about $0 |
| **Total** | | | **about $0.13 an hour, $3 a day, $95 a month** |

With the default `az_count=3` the endpoints cost $0.12 an hour and the total is about $0.17 an hour. A
two-hour session at `az_count=2` costs about 26 cents. Data charges stay near zero unless you push traffic
through the NAT gateway.

### Cheaper still

- **The free path:** `live/stacks/vpc` builds the same VPC with no NAT gateway and no endpoints, which costs
  $0 an hour. It is the stack the [live drill](../live/README.md) uses first. Copy it as a starting point if
  you only want to see subnets and route tables.
- **Skip the NAT gateway by hand:** in `envs/dev/main.tf`, temporarily set `enable_nat_gateway = false`. Private
  subnets then have no internet route (the endpoints still work for the AWS services they cover), and the bill
  drops to about $0.085 an hour. Revert it before committing: this repo's dev default is deliberately the
  realistic one.

## If something goes wrong

- **`terraform apply` fails halfway.** Run it again; Terraform resumes from state. If it keeps failing, run
  `terraform destroy` anyway: partial builds still bill.
- **`destroy` hangs on a subnet or security group.** Something outside Terraform is using it, usually a
  network interface from an endpoint you created by hand. Find it with *EC2 > Network Interfaces*, delete it,
  and re-run `destroy`.
- **You lost the state file.** Delete resources by tag in the console: everything carries
  `managed-by = terraform` and `environment = dev` ([ADR 0002](adr/0002-naming-and-tagging.md)). Start with the
  NAT gateway and the endpoints, because they are the ones that bill.
- **`AccessDenied` on apply.** The credentials in use lack permissions. Use an admin user in the sandbox
  account; do not widen a production role to make this work.

## Checklist

- [ ] Sandbox account, admin user (not root), MFA on, budget alert set
- [ ] `aws sts get-caller-identity` shows the sandbox account
- [ ] `terraform plan` read and understood before `apply`
- [ ] Screenshots saved outside the repo, or with the account ID blanked
- [ ] `terraform destroy` done, and the four "nothing left" checks print empty
- [ ] Cost Explorer checked the next day
