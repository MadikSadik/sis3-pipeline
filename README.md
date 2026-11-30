# SIS 3 — Infrastructure as Code

Cloud Application Development · KBTU · Bekmurat Madiyar

The whole system from Practice 5 (messaging) and Practice 6 (containers), written as
CloudFormation. Nothing is created in the console.

```
Internet ──▶ ALB (public subnets) ──▶ ECS Fargate × 2 (private subnets, nginx site)
                                          │ pulls image via NAT from ECR
                                          └─ logs ──▶ CloudWatch (7 days)

aws sns publish ──▶ SNS topic ──▶ SQS queue ──(5 failures)──▶ DLQ (14 days)
                                     │
                                     ▼
                              Lambda consumer ──▶ DynamoDB (conditional write on orderId)
```

## Files

| File | What it is |
|---|---|
| `ecr.yaml` | ECR repository: immutable tags, scan on push, keep last 5 images |
| `app.yaml` | Everything else: VPC, NAT, ALB, ECS, roles, logs, SNS, SQS, DLQ, Lambda, DynamoDB |
| `site/` | The nginx website from Practice 6 (Dockerfile, nginx.conf, index.html) |
| `deploy.sh` | The one deploy command |
| `destroy.sh` | Deletes everything |

## Manual steps (done once, not part of the template)

1. AWS account with root MFA and a budget alert (Practice 1)
2. AWS CLI configured: `aws configure` (region `eu-north-1`)
3. Docker Desktop running, and git

## Deploy (one command)

```bash
./deploy.sh dev
```

It deploys the ECR stack, builds and pushes the image tagged with the git commit,
then deploys the app stack. Takes about 5–10 minutes. The website URL is printed at the end.

A second, independent copy (the defence test):

```bash
git clone <repo-url> sis3-clean && cd sis3-clean
./deploy.sh defence
```

## Test

```bash
export AWS_REGION=eu-north-1
out() { aws cloudformation describe-stacks --stack-name sis3-dev \
  --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }

curl -i "$(out WebsiteUrl)/health"                                   # 200 ok

aws sns publish --topic-arn "$(out TopicArn)" --message '{"orderId":"o-1001","total":129.5}'   # new
aws sns publish --topic-arn "$(out TopicArn)" --message '{"orderId":"o-1001","total":129.5}'   # duplicate
aws sns publish --topic-arn "$(out TopicArn)" --message '{"hello":"broken"}'                    # bad

aws logs tail "$(out ConsumerLogGroup)" --since 10m                  # PROCESSED / DUPLICATE skipped / FAILED
aws dynamodb scan --table-name "$(out TableName)"                    # only one o-1001
aws sqs get-queue-attributes --queue-url "$(out DlqUrl)" \
  --attribute-names ApproximateNumberOfMessages                      # 1, after ~15 min (5 tries × 180 s)
```

## Design decisions

- **No fixed resource names.** CloudFormation generates them, so a second copy never fails with "already exists".
- **Image tag = git commit**, never `latest`. ECR tags are immutable.
- **Two ECS roles.** Execution role (ECS pulls the image, writes logs) and task role
  (the app code; nginx calls no AWS APIs, so it has no permissions — least privilege).
- **Tasks in private subnets**, only reachable from the ALB security group. One NAT gateway, not one per AZ, to save cost.
- **Idempotent consumer.** `attribute_not_exists(orderId)`: the first write wins, repeats are skipped.
  `ReportBatchItemFailures` retries only the failed message.
- **Queue visibility 180 s** = 6 × Lambda timeout (30 s). **maxReceiveCount 5**. DLQ keeps messages 14 days.
- **Queue policy** allows only this SNS topic to send to the queue.
- **No secrets** in the template or the repo.
- **Circuit breaker with rollback** on the ECS service: a broken image rolls back automatically.

## Clean up

```bash
./destroy.sh dev
```

The NAT gateway, ALB and tasks cost about $3 a day together, so delete right after use.

## Practice 7 — CI/CD with GitHub Actions + OIDC

Every push to `main` runs `.github/workflows/deploy.yml`:
cfn-lint → build image → local `/health` test → OIDC login (no stored keys) → push image tagged with the commit SHA → `aws cloudformation deploy` of `ecr.yaml` and `app.yaml` → `/health` check on the live ALB.

| File | What it is |
|---|---|
| `.github/workflows/deploy.yml` | The pipeline |
| `iam/github-trust-policy.json` | Which workflow may assume the deploy role (this repo, `production` environment only) |
| `iam/github-deploy-policy.json` | What the deploy role may do: push to `sis3-*` ECR repos, deploy `sis3-*` stacks, pass only the CloudFormation role |
| `iam/cfn-trust-policy.json` | `sis3-cfn-exec` role, usable only by CloudFormation, which creates the actual resources |
