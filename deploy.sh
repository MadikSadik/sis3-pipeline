#!/usr/bin/env bash
# One command to build the whole system:   ./deploy.sh dev
# Second copy for the defence test:        ./deploy.sh defence
set -euo pipefail

ENV="${1:-dev}"
REGION="${AWS_REGION:-eu-north-1}"
STACK="sis3-${ENV}"
cd "$(dirname "$0")"
TAG="$(git rev-parse --short HEAD)"        # image tag = git commit, never "latest"

echo "== 1/3  ECR stack (${STACK}-ecr)"
aws cloudformation deploy --region "$REGION" \
  --stack-name "${STACK}-ecr" --template-file ecr.yaml --no-fail-on-empty-changeset
REPO_URI=$(aws cloudformation describe-stacks --region "$REGION" --stack-name "${STACK}-ecr" \
  --query "Stacks[0].Outputs[?OutputKey=='RepoUri'].OutputValue" --output text)

echo "== 2/3  Build and push image ${REPO_URI}:${TAG}"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "${REPO_URI%%/*}"
if aws ecr describe-images --region "$REGION" --repository-name "${REPO_URI#*/}" \
     --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  echo "Image ${TAG} already in ECR (tags are immutable) - skipping build"
else
  docker buildx build --platform linux/amd64 -t "${REPO_URI}:${TAG}" --push site
fi

echo "== 3/3  App stack (${STACK})"
aws cloudformation deploy --region "$REGION" \
  --stack-name "$STACK" --template-file app.yaml \
  --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset \
  --parameter-overrides Env="$ENV" ImageUri="${REPO_URI}:${TAG}"

aws cloudformation describe-stacks --region "$REGION" --stack-name "$STACK" \
  --query "Stacks[0].Outputs" --output table
