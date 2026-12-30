#!/usr/bin/env bash
set -Eeuo pipefail

# ==========================================
# 0. INITIALIZATION + EVIDENCE
# ==========================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
EVIDENCE_DIR="$ROOT_DIR/evidence/deploy"
mkdir -p "$EVIDENCE_DIR"

LOG_FILE="$EVIDENCE_DIR/deploy_${TIMESTAMP}.txt"
META_FILE="$EVIDENCE_DIR/deploy_${TIMESTAMP}_metadata.txt"

START_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

DEPLOY_STATUS="FAILED"
ACCOUNT_ID="UNKNOWN"
API_ID=""
ENDPOINT=""

# Capture all stdout/stderr
exec > >(tee -a "$LOG_FILE") 2>&1

finish() {
    EXIT_CODE=$?
    trap - EXIT

    END_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    {
        echo "=========================================="
        echo "DEPLOY STATUS: $DEPLOY_STATUS"
        echo "EXIT CODE: $EXIT_CODE"
        echo "END UTC: $END_TIME"
        echo "API ID: ${API_ID:-N/A}"
        echo "ENDPOINT: ${ENDPOINT:-N/A}"
        echo "LOG FILE: $LOG_FILE"
        echo "=========================================="
    } | tee -a "$META_FILE"

    if [ "$EXIT_CODE" -eq 0 ]; then
        echo "[SUCCESS] Deployment completed."
    else
        echo "[FAILED] Deployment failed. Check evidence log."
    fi

    exit "$EXIT_CODE"
}

trap finish EXIT

echo "=========================================="
echo "DELIVERY ROUTE OPTIMIZATION DEPLOY"
echo "=========================================="

# AWS identity
ACCOUNT_ID="$(aws sts get-caller-identity \
    --query Account --output text)"

LABROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/LabRole"
BUCKET="${BUCKET:-delivery-route-optimization-grouppt}"
TAGS="Project=DeliveryRouteOptimization,Owner=GroupPT"

GIT_COMMIT="$(git rev-parse HEAD 2>/dev/null || echo unknown)"

{
    echo "Account ID: $ACCOUNT_ID"
    echo "Region: $AWS_REGION"
    echo "Start UTC: $START_TIME"
    echo "Git commit: $GIT_COMMIT"
    echo "Bucket: $BUCKET"
    echo "Repository: $ROOT_DIR"
} | tee "$META_FILE"

echo "Account: $ACCOUNT_ID"
echo "Region: $AWS_REGION"
echo "Start: $START_TIME"

# ==========================================
# 1. PACKAGE LAMBDA
# ==========================================

echo "[1/5] Packaging Lambda functions..."

mkdir -p /tmp/lambda_zips

for fn in submit_job get_job update_status; do
    rm -f "/tmp/lambda_zips/${fn}.zip"
    zip -q -j "/tmp/lambda_zips/${fn}.zip" \
        "lambdas/${fn}.py"
done

# ==========================================
# 2. CREATE / UPDATE LAMBDA
# ==========================================

echo "[2/5] Deploying Lambda functions..."

for fn in submit_job get_job update_status; do

    FUNC_NAME="vrp-${fn//_/-}"

    if aws lambda get-function \
        --function-name "$FUNC_NAME" >/dev/null 2>&1; then

        echo "Updating $FUNC_NAME..."

        aws lambda update-function-code \
            --function-name "$FUNC_NAME" \
            --zip-file "fileb:///tmp/lambda_zips/${fn}.zip"

        aws lambda wait function-updated \
            --function-name "$FUNC_NAME"

        aws lambda update-function-configuration \
            --function-name "$FUNC_NAME" \
            --role "$LABROLE_ARN" \
            --runtime python3.12 \
            --handler "${fn}.lambda_handler" \
            --timeout 30 \
            --environment "Variables={S3_BUCKET=${BUCKET},DDB_TABLE=VRPJobs,JOB_QUEUE=vrp-queue,JOB_DEF=vrp-solver-jobdef}"

        aws lambda wait function-updated \
            --function-name "$FUNC_NAME"

    else

        echo "Creating $FUNC_NAME..."

        aws lambda create-function \
            --function-name "$FUNC_NAME" \
            --runtime python3.12 \
            --role "$LABROLE_ARN" \
            --handler "${fn}.lambda_handler" \
            --zip-file "fileb:///tmp/lambda_zips/${fn}.zip" \
            --timeout 30 \
            --environment "Variables={S3_BUCKET=${BUCKET},DDB_TABLE=VRPJobs,JOB_QUEUE=vrp-queue,JOB_DEF=vrp-solver-jobdef}" \
            --tags "$TAGS"

        aws lambda wait function-active \
            --function-name "$FUNC_NAME"
    fi

done

# ==========================================
# 3. CREATE / UPDATE API GATEWAY
# ==========================================

echo "[3/5] Deploying API Gateway..."

API_ID="$(aws apigatewayv2 get-apis \
    --query "Items[?Name=='vrp-http-api'].ApiId | [0]" \
    --output text)"

if [ -z "$API_ID" ] || [ "$API_ID" = "None" ]; then

    API_ID="$(aws apigatewayv2 create-api \
        --name "vrp-http-api" \
        --protocol-type HTTP \
        --tags "$TAGS" \
        --query ApiId \
        --output text)"

    echo "Created API: $API_ID"

else
    echo "Reusing API: $API_ID"
fi

# CORS (cau hinh tren HTTP API de tao lai API khong bi mat)
aws apigatewayv2 update-api \
    --api-id "$API_ID" \
    --cors-configuration '{"AllowOrigins":["http://localhost:5500"],"AllowMethods":["GET","POST","OPTIONS"],"AllowHeaders":["content-type"]}'

SUBMIT_ARN="$(aws lambda get-function \
    --function-name vrp-submit-job \
    --query Configuration.FunctionArn --output text)"

GET_ARN="$(aws lambda get-function \
    --function-name vrp-get-job \
    --query Configuration.FunctionArn --output text)"

# Reuse integrations if they already exist
INT_POST="$(aws apigatewayv2 get-integrations \
    --api-id "$API_ID" \
    --query "Items[?IntegrationUri=='${SUBMIT_ARN}'].IntegrationId | [0]" \
    --output text)"

if [ -z "$INT_POST" ] || [ "$INT_POST" = "None" ]; then
    INT_POST="$(aws apigatewayv2 create-integration \
        --api-id "$API_ID" \
        --integration-type AWS_PROXY \
        --integration-uri "$SUBMIT_ARN" \
        --payload-format-version 2.0 \
        --query IntegrationId --output text)"
fi

INT_GET="$(aws apigatewayv2 get-integrations \
    --api-id "$API_ID" \
    --query "Items[?IntegrationUri=='${GET_ARN}'].IntegrationId | [0]" \
    --output text)"

if [ -z "$INT_GET" ] || [ "$INT_GET" = "None" ]; then
    INT_GET="$(aws apigatewayv2 create-integration \
        --api-id "$API_ID" \
        --integration-type AWS_PROXY \
        --integration-uri "$GET_ARN" \
        --payload-format-version 2.0 \
        --query IntegrationId --output text)"
fi

# Create or update POST route
POST_ROUTE="$(aws apigatewayv2 get-routes \
    --api-id "$API_ID" \
    --query "Items[?RouteKey=='POST /jobs'].RouteId | [0]" \
    --output text)"

if [ -z "$POST_ROUTE" ] || [ "$POST_ROUTE" = "None" ]; then
    aws apigatewayv2 create-route \
        --api-id "$API_ID" \
        --route-key "POST /jobs" \
        --target "integrations/${INT_POST}"
else
    aws apigatewayv2 update-route \
        --api-id "$API_ID" \
        --route-id "$POST_ROUTE" \
        --target "integrations/${INT_POST}"
fi

# Create or update GET route
GET_ROUTE="$(aws apigatewayv2 get-routes \
    --api-id "$API_ID" \
    --query "Items[?RouteKey=='GET /jobs/{id}'].RouteId | [0]" \
    --output text)"

if [ -z "$GET_ROUTE" ] || [ "$GET_ROUTE" = "None" ]; then
    aws apigatewayv2 create-route \
        --api-id "$API_ID" \
        --route-key "GET /jobs/{id}" \
        --target "integrations/${INT_GET}"
else
    aws apigatewayv2 update-route \
        --api-id "$API_ID" \
        --route-id "$GET_ROUTE" \
        --target "integrations/${INT_GET}"
fi

# Create or update default stage
STAGE="$(aws apigatewayv2 get-stages \
    --api-id "$API_ID" \
    --query "Items[?StageName=='\$default'].StageName | [0]" \
    --output text)"

if [ -z "$STAGE" ] || [ "$STAGE" = "None" ]; then
    aws apigatewayv2 create-stage \
        --api-id "$API_ID" \
        --stage-name '$default' \
        --auto-deploy
else
    aws apigatewayv2 update-stage \
        --api-id "$API_ID" \
        --stage-name '$default' \
        --auto-deploy
fi

# Lambda permissions
aws lambda add-permission \
    --function-name vrp-submit-job \
    --statement-id apigw-post \
    --action lambda:InvokeFunction \
    --principal apigateway.amazonaws.com \
    --source-arn "arn:aws:execute-api:${AWS_REGION}:${ACCOUNT_ID}:${API_ID}/*/*" \
    || echo "POST permission already exists or could not be added."

aws lambda add-permission \
    --function-name vrp-get-job \
    --statement-id apigw-get \
    --action lambda:InvokeFunction \
    --principal apigateway.amazonaws.com \
    --source-arn "arn:aws:execute-api:${AWS_REGION}:${ACCOUNT_ID}:${API_ID}/*/*" \
    || echo "GET permission already exists or could not be added."

ENDPOINT="$(aws apigatewayv2 get-api \
    --api-id "$API_ID" \
    --query ApiEndpoint --output text)"

# ==========================================
# 4. EVENTBRIDGE BATCH FAILED
# ==========================================

echo "[4/5] Configuring EventBridge..."

UPDATE_ARN="$(aws lambda get-function \
    --function-name vrp-update-status \
    --query Configuration.FunctionArn --output text)"

aws events put-rule \
    --name "vrp-batch-failed-rule" \
    --event-pattern '{"source":["aws.batch"],"detail-type":["Batch Job State Change"],"detail":{"status":["FAILED"]}}' \
    --tags Key=Project,Value=DeliveryRouteOptimization Key=Owner,Value=GroupPT

aws events put-targets \
    --rule "vrp-batch-failed-rule" \
    --targets "Id=1,Arn=${UPDATE_ARN}"

aws lambda add-permission \
    --function-name vrp-update-status \
    --statement-id eb-failed \
    --action lambda:InvokeFunction \
    --principal events.amazonaws.com \
    --source-arn "arn:aws:events:${AWS_REGION}:${ACCOUNT_ID}:rule/vrp-batch-failed-rule" \
    || echo "EventBridge permission already exists or could not be added."

# ==========================================
# 5. VERIFY + FINISH
# ==========================================

echo "[5/5] Verifying deployment..."

aws lambda get-function \
    --function-name vrp-submit-job \
    --query Configuration.State

aws lambda get-function \
    --function-name vrp-get-job \
    --query Configuration.State

aws lambda get-function \
    --function-name vrp-update-status \
    --query Configuration.State

echo "API ID: $API_ID"
echo "API Endpoint: $ENDPOINT"

DEPLOY_STATUS="SUCCESS"

echo "=========================================="
echo "DEPLOYMENT COMPLETED"
echo "API Endpoint: $ENDPOINT"
echo "=========================================="