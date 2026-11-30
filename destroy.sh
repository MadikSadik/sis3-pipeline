#!/usr/bin/env bash
# Delete everything for one environment:   ./destroy.sh dev
set -euo pipefail

ENV="${1:-dev}"
REGION="${AWS_REGION:-eu-north-1}"
STACK="sis3-${ENV}"

echo "== Deleting ${STACK} (app first, it uses the image)"
aws cloudformation delete-stack --region "$REGION" --stack-name "$STACK"
aws cloudformation wait stack-delete-complete --region "$REGION" --stack-name "$STACK"

echo "== Deleting ${STACK}-ecr (images are removed too)"
aws cloudformation delete-stack --region "$REGION" --stack-name "${STACK}-ecr"
aws cloudformation wait stack-delete-complete --region "$REGION" --stack-name "${STACK}-ecr"

echo "Done. Nothing from ${STACK} is left."
