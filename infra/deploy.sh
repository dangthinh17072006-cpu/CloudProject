#!/usr/bin/env bash
set -euo pipefail

export AWS_REGION=us-east-1
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LABROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/LabRole"
BUCKET="${BUCKET:-delivery-route-optimization-grouppt}"
TAGS="Project=DeliveryRouteOptimization,Owner=GroupPT"

mkdir -p /tmp/lambda_zips
for fn in submit_job get_job update_status; do
  zip -j "/tmp/lambda_zips/${fn}.zip" "lambdas/${fn}.py"
done

# 1. Tạo 3 Lambda functions
for fn in submit_job get_job update_status; do
  FUNC_NAME="vrp-${fn//_/-}"
  aws lambda create-function \
    --function-name "$FUNC_NAME" \
    --runtime python3.12 \
    --role "$LABROLE_ARN" \
    --handler "${fn}.lambda_handler" \
    --zip-file "fileb:///tmp/lambda_zips/${fn}.zip" \
    --timeout 30 \
    --environment "Variables={S3_BUCKET=${BUCKET},DDB_TABLE=VRPJobs,JOB_QUEUE=vrp-queue,JOB_DEF=vrp-solver-jobdef}" \
    --tags "$TAGS" || \
  aws lambda update-function-code --function-name "$FUNC_NAME" --zip-file "fileb:///tmp/lambda_zips/${fn}.zip"
done

# 2. Tạo HTTP API Gateway (API Gateway v2 - gọn nhẹ, có sẵn endpoint URL)
API_ID=$(aws apigatewayv2 create-api \
  --name "vrp-http-api" \
  --protocol-type HTTP \
  --tags "$TAGS" \
  --query "ApiId" --output text)

SUBMIT_ARN=$(aws lambda get-function --function-name vrp-submit-job --query "Configuration.FunctionArn" --output text)
GET_ARN=$(aws lambda get-function --function-name vrp-get-job --query "Configuration.FunctionArn" --output text)

INT_POST=$(aws apigatewayv2 create-integration --api-id "$API_ID" --integration-type AWS_PROXY --integration-uri "$SUBMIT_ARN" --payload-format-version 2.0 --query "IntegrationId" --output text)
INT_GET=$(aws apigatewayv2 create-integration --api-id "$API_ID" --integration-type AWS_PROXY --integration-uri "$GET_ARN" --payload-format-version 2.0 --query "IntegrationId" --output text)

aws apigatewayv2 create-route --api-id "$API_ID" --route-key "POST /jobs" --target "integrations/${INT_POST}"
aws apigatewayv2 create-route --api-id "$API_ID" --route-key "GET /jobs/{id}" --target "integrations/${INT_GET}"
aws apigatewayv2 create-stage --api-id "$API_ID" --stage-name '$default' --auto-deploy

# Cấp quyền cho API Gateway gọi Lambda
aws lambda add-permission --function-name vrp-submit-job --statement-id apigw-post --action lambda:InvokeFunction --principal apigateway.amazonaws.com --source-arn "arn:aws:execute-api:us-east-1:${ACCOUNT_ID}:${API_ID}/*/*" || true
aws lambda add-permission --function-name vrp-get-job --statement-id apigw-get --action lambda:InvokeFunction --principal apigateway.amazonaws.com --source-arn "arn:aws:execute-api:us-east-1:${ACCOUNT_ID}:${API_ID}/*/*" || true

# 3. EventBridge rule bắt AWS Batch FAILED
UPDATE_ARN=$(aws lambda get-function --function-name vrp-update-status --query "Configuration.FunctionArn" --output text)
aws events put-rule \
  --name "vrp-batch-failed-rule" \
  --event-pattern '{"source":["aws.batch"],"detail-type":["Batch Job State Change"],"detail":{"status":["FAILED"]}}' \
  --tags Key=Project,Value=DeliveryRouteOptimization Key=Owner,Value=GroupPT

aws events put-targets --rule "vrp-batch-failed-rule" --targets "Id=1,Arn=${UPDATE_ARN}"
aws lambda add-permission --function-name vrp-update-status --statement-id eb-failed --action lambda:InvokeFunction --principal events.amazonaws.com --source-arn "arn:aws:events:us-east-1:${ACCOUNT_ID}:rule/vrp-batch-failed-rule" || true

ENDPOINT=$(aws apigatewayv2 get-api --api-id "$API_ID" --query "ApiEndpoint" --output text)
echo "Hoan tat! API Endpoint: ${ENDPOINT}"