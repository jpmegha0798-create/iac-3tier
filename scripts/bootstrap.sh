#!/usr/bin/env bash
# Run once: creates the S3 bucket for Terraform state.
set -euo pipefail
REGION="${1:-ap-south-1}"
BUCKET="tfstate-$(aws sts get-caller-identity --query Account --output text)-${REGION}"
if [ "$REGION" = "us-east-1" ]; then
  aws s3api create-bucket --bucket "$BUCKET" --region "$REGION"
else
  aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION"
fi
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
echo "STATE_BUCKET=$BUCKET"
