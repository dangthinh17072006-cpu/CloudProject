#!/usr/bin/env bash
# Tao ha tang nen tang cho du an VRP tren AWS Learner Lab (chay trong CloudShell).
# Cach dung:  OWNER="Ten Ban" bash infra/setup.sh
set -euo pipefail

: "${OWNER:?Hay dat OWNER, vi du: OWNER=\"Nguyen Van A\" bash infra/setup.sh}"

export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
PROJECT=DeliveryRouteOptimization
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LABROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/LabRole"

BUCKET="${BUCKET:-delivery-route-optimization-grouppt}"
TABLE="VRPJobs"
REPO="vrp-ortools-solver"
CE_NAME="vrp-fargat"
QUEUE_NAME="vrp-queue"
JOBDEF_NAME="vrp-hello"

echo "Account: ${ACCOUNT_ID}  Region: ${AWS_REGION}"

# --- VPC mac dinh ---
VPC_ID=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query "Vpcs[0].VpcId" --output text)
[ "$VPC_ID" != "None" ] || { echo "Khong co default VPC"; exit 1; }
SUBNET_IDS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" Name=defaultForAz,Values=true \
  --query "Subnets[].SubnetId" --output text | tr '\t' ',')
SG_ID=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values="$VPC_ID" Name=group-name,Values=default \
  --query "SecurityGroups[0].GroupId" --output text)
echo "VPC=$VPC_ID SUBNETS=$SUBNET_IDS SG=$SG_ID"

# --- S3 ---
aws s3api create-bucket --bucket "$BUCKET" --region us-east-1 || echo "Bucket da ton tai"
aws s3api put-public-access-block --bucket "$BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-tagging --bucket "$BUCKET" \
  --tagging "TagSet=[{Key=Project,Value=${PROJECT}},{Key=Owner,Value=${OWNER}}]"

# --- DynamoDB ---
aws dynamodb create-table --table-name "$TABLE" \
  --attribute-definitions AttributeName=job_id,AttributeType=S \
  --key-schema AttributeName=job_id,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --tags Key=Project,Value=${PROJECT} "Key=Owner,Value=${OWNER}" || echo "Bang da ton tai"

# --- ECR ---
aws ecr create-repository --repository-name "$REPO" \
  --tags Key=Project,Value=${PROJECT} "Key=Owner,Value=${OWNER}" || echo "Repo da ton tai"

# --- Batch: compute environment (Fargate) ---
aws batch create-compute-environment --compute-environment-name "$CE_NAME" \
  --type MANAGED --state ENABLED --service-role "$LABROLE_ARN" \
  --compute-resources "type=FARGATE,maxvCpus=4,subnets=[${SUBNET_IDS}],securityGroupIds=[${SG_ID}]" \
  --tags Project=${PROJECT},Owner="${OWNER// /_}" || echo "CE da ton tai"

echo "Cho compute environment VALID..."
for i in $(seq 1 30); do
  STATUS=$(aws batch describe-compute-environments --compute-environments "$CE_NAME" \
    --query "computeEnvironments[0].status" --output text)
  echo "  status=$STATUS"
  [ "$STATUS" = "VALID" ] && break
  sleep 10
done
[ "$STATUS" = "VALID" ] || { echo "CE chua VALID, kiem tra trong console"; exit 1; }

# --- Batch: job queue ---
aws batch create-job-queue --job-queue-name "$QUEUE_NAME" --state ENABLED --priority 1 \
  --compute-environment-order order=1,computeEnvironment="$CE_NAME" || echo "Queue da ton tai"

# --- Batch: job definition (hello world de kiem tra duong ong) ---
cat > /tmp/jobdef.json <<JSON
{
  "jobDefinitionName": "${JOBDEF_NAME}",
  "type": "container",
  "platformCapabilities": ["FARGATE"],
  "containerProperties": {
    "image": "public.ecr.aws/docker/library/python:3.12-slim",
    "command": ["python", "-c", "print('hello from batch')"],
    "jobRoleArn": "${LABROLE_ARN}",
    "executionRoleArn": "${LABROLE_ARN}",
    "resourceRequirements": [
      {"type": "VCPU", "value": "0.5"},
      {"type": "MEMORY", "value": "1024"}
    ],
    "networkConfiguration": {"assignPublicIp": "ENABLED"},
    "fargatePlatformConfiguration": {"platformVersion": "LATEST"},
    "logConfiguration": {"logDriver": "awslogs"}
  }
}
JSON
aws batch register-job-definition --cli-input-json file:///tmp/jobdef.json

echo "Xong. Nop job thu:"
echo "  aws batch submit-job --job-name hello-test --job-queue ${QUEUE_NAME} --job-definition ${JOBDEF_NAME}"
