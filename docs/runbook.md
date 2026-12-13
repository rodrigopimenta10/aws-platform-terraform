# Runbook

What to do when something needs a human: rotating a KMS key, recovering Terraform state, or an alarm going off.
It is written for someone who has not run this platform before. Every command is for **your own AWS account**;
this repo's agents never run them. Replace names in `<angle brackets>`. Check the account first, every time:

```bash
aws sts get-caller-identity   # is this the account you think it is?
aws configure get region
```

Names follow [ADR 0002](adr/0002-naming-and-tagging.md): `<project>-<environment>-<thing>`, for example
`platform-dev-alerts`.

## 1. Rotate a KMS key

**KMS** (Key Management Service) holds the encryption keys behind the state bucket, the queue, the table, the flow
logs and the alerts topic. A **customer-managed key** is one this repo creates (`modules/kms`), as opposed to one AWS
owns for you.

**Normal rotation needs no action.** `modules/kms` sets `enable_key_rotation = true` with a period of
`rotation_period_in_days` (default one year). KMS creates new key material on schedule and keeps the old material, so
everything encrypted earlier still decrypts. The key ID, ARN and alias do not change, so nothing downstream breaks.

Check it is on:

```bash
aws kms get-key-rotation-status --key-id alias/<project>-<environment>-<purpose>
# RotationEnabled: true, RotationPeriodInDays: 365
```

**Rotate now** (suspected exposure of the key material, or an audit asks for it):

```bash
aws kms rotate-key-on-demand --key-id alias/<project>-<environment>-<purpose>
aws kms list-key-rotations   --key-id alias/<project>-<environment>-<purpose>   # see the new entry
```

On-demand rotation is limited to 10 per key. It only protects *new* encryptions; data written earlier stays under
the old material until it is rewritten. If you must re-encrypt it (for example S3 objects), copy the objects over
themselves, which is a separate, costly job.

**Change the period:** set `rotation_period_in_days` (90 to 2560) in the module call, then `terraform plan` and
`apply`. Terraform updates the key in place.

**Never** delete a key to "rotate" it. Deleting makes everything encrypted with it unreadable. A key can only be
*scheduled* for deletion (the module's `deletion_window_in_days`, 7 to 30 days). If that was a mistake, cancel it
inside the window:

```bash
aws kms cancel-key-deletion --key-id <key-id>
aws kms enable-key          --key-id <key-id>   # cancelling leaves it disabled
```

If a service reports `AccessDenied` or `KMSInvalidStateException` on a key, check the key's state
(`aws kms describe-key`: `Enabled`, `Disabled` or `PendingDeletion`) and its key policy before anything else.

## 2. Recover Terraform state

**State** is Terraform's record of what it built. It lives in the S3 bucket from `modules/state-backend`, with
**versioning** (every write keeps the old copy), SSE-KMS and a lock file next to it while a run is in progress
([ADR 0003](adr/0003-s3-native-state-locking.md)). Find the bucket name in the module's `bucket_name` output.

### A run died and the state is locked
Symptom: `Error acquiring the state lock` with a lock ID. First make sure nobody's run is still going (ask, and look
at CI). Only then:

```bash
terraform force-unlock <LOCK_ID>
```

With S3 native locking the lock is a file `<key>.tflock` next to the state. `force-unlock` deletes it. Unlocking
under a live run lets two runs write state at once, which can corrupt it.

### State was overwritten or corrupted: roll back to an earlier version
```bash
aws s3api list-object-versions --bucket <state-bucket> --prefix <key>      # find the VersionId before the bad write
aws s3api get-object --bucket <state-bucket> --key <key> --version-id <id> good.tfstate
terraform show -json good.tfstate | head                                  # sanity check it parses
terraform state push good.tfstate                                         # needs the right serial; see below
```

If `state push` refuses because the current `serial` is higher, copy the old version back as the newest version
instead of editing the file:

```bash
aws s3api copy-object --bucket <state-bucket> --key <key> \
  --copy-source "<state-bucket>/<key>?versionId=<id>"
```

Then run `terraform plan`. A clean plan means the state matches reality. State files hold secrets in plain text, so
do not leave `good.tfstate` on disk or in git (this repo is public).

Old versions are deleted after `noncurrent_version_expiration_days` (minimum 7). If the good version is older than
that, it is gone: go to the next section.

### State is lost entirely: rebuild it
1. Make sure the backend block points at a new, empty key.
2. For each resource, write an `import { to = <address>, id = <id> }` block (the AWS provider docs give the ID
   format per resource) and run `terraform plan`. The code already exists, so there is nothing to generate.
3. `terraform plan` until it shows no changes. Anything it wants to create means you missed an import: stop and find it,
   because applying would create a duplicate.

### The bucket or its key is gone
If the KMS key is scheduled for deletion, cancel it (section 1). A bucket deleted by mistake is only recoverable if
you have a copy of the state; keep `force_destroy = false` on real accounts (the default) so a destroy cannot empty it.

## 3. Respond to the alarms

Alarms come from `modules/observability` (M6.1), `modules/queue` (M5.1) and `modules/slo` (M6.3), and notify the
alerts **SNS topic** (Simple Notification Service: a topic fans one message out to subscribers such as email).
Budget alerts come from `modules/budget` (M6.2). For any alarm, start here:

```bash
aws cloudwatch describe-alarm-history --alarm-name <alarm> --max-items 5
aws cloudwatch describe-alarms --alarm-names <alarm>          # state, threshold, reason
```

Alarms treat missing data as **not breaching**: silence means "no data", not "healthy". A dead API with no traffic
produces no alarm, so confirm health yourself when something feels off.

| Alarm (`<project>-<environment>-...`) | Means | First look | Usual fixes |
|---|---|---|---|
| `api-5xx` | API Gateway returned server errors | the function's log group, `/aws/lambda/<function>` | roll back the last deploy; fix the failing integration |
| `api-latency-p99` | slowest 1% of requests are over the threshold | Lambda `Duration`, X-Ray traces | raise memory (more CPU), fix the slow downstream call |
| `lambda-errors` | the function threw, timed out or ran out of memory | the logs for the stack trace | roll back or fix; check for a timeout |
| `lambda-throttles` | Lambda refused to run it (concurrency limit) | account and function concurrency in Lambda | raise reserved concurrency or the account quota; find the runaway caller |
| `lambda-duration-p99` | close to the timeout, an outage is coming | the same traces as latency | raise the timeout *and* find the cause |
| `queue-age` | the oldest message has waited too long | consumers: are they running and erroring? | restart or scale consumers; fix a poison message |
| `eks-failed-nodes` | worker nodes are in a failed state | `kubectl get nodes`, the node group in the EKS console | replace the node; check the launch template and subnet capacity |
| `<queue>-dlq-depth` | messages gave up and landed in the dead-letter queue | read a sample, find why it failed | fix the cause, then redrive (below) |
| `<api>-availability-fast` / `-medium` | the SLO error budget is burning at 14.4x / 6x | same as `api-5xx`; it is the same failure seen as a rate | page: mitigate first (roll back), diagnose after |
| `<api>-availability-slow` | slow burn, 3x | recent deploys and error trends | ticket, not a page |

The SLO alarms are composite: they fire only when the long **and** short window are both over threshold, so one that
fired is real and ongoing, and it clears within minutes of the fix ([modules/slo](../modules/slo/README.md)).

**Redrive a dead-letter queue** after the cause is fixed:

```bash
aws sqs start-message-move-task --source-arn <dlq-arn> --destination-arn <queue-arn>
aws sqs list-message-move-tasks --source-arn <dlq-arn>
```

Messages the consumer still cannot process will return to the DLQ, so fix first. The queue retention period is the
deadline: messages not redriven before it ends are lost.

**Budget alert** (`<project>-<environment>-monthly`, at 80% and 100%, forecast or actual): open Cost Explorer grouped
by service and by the `project` tag. The usual culprits are NAT gateways, interface endpoints, load balancers and the
EKS control plane, all hourly charges. Find what is still running
([deploy-it-yourself.md](deploy-it-yourself.md#checklist) lists the commands) and destroy what you do not need.

**After any incident:** note what happened, what you did and what would have caught it sooner. Change the alarm or
this runbook the same day, while it is fresh.
