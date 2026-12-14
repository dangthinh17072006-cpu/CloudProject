#!/usr/bin/env bash
# Xoa tai nguyen tuan 1 (chay cuoi dot de dung chi phi).  bash infra/cleanup.sh
set -uo pipefail

export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
BUCKET="vrp-ortools-${ACCOUNT_ID}-us-east-1"
CE_NAME="vrp-fargate-ce"      # sua cho khop ten ban da tao
QUEUE_NAME="vrp-fargate"      # sua cho khop ten ban da tao

read -r -p "Xoa TOAN BO tai nguyen VRP trong tai khoan ${ACCOUNT_ID}? (go 'yes'): " ANS
[ "$ANS" = "yes" ] || { echo "Huy."; exit 0; }

aws batch update-job-queue --job-queue "$QUEUE_NAME" --state DISABLED
sleep 15
aws batch delete-job-queue --job-queue "$QUEUE_NAME"
sleep 20
aws batch update-compute-environment --compute-environment "$CE_NAME" --state DISABLED
sleep 15
aws batch delete-compute-environment --compute-environment "$CE_NAME"

for ARN in $(aws batch describe-job-definitions --status ACTIVE --query "jobDefinitions[?starts_with(jobDefinitionName,'vrp-')].jobDefinitionArn" --output text); do
  aws batch deregister-job-definition --job-definition "$ARN"
done

aws ecr delete-repository --repository-name vrp-ortools-solver --force
aws dynamodb delete-table --table-name VRPJobs
aws s3 rb "s3://${BUCKET}" --force

echo "Da xoa. Kiem tra lai trong console va Cost Explorer."
