import os
import json
import uuid
import boto3
from datetime import datetime, timezone

s3 = boto3.client("s3")
dynamodb = boto3.resource("dynamodb")
batch = boto3.client("batch")

BUCKET = os.environ["S3_BUCKET"]
TABLE = os.environ.get("DDB_TABLE", "VRPJobs")
JOB_QUEUE = os.environ.get("JOB_QUEUE", "vrp-queue")
JOB_DEF = os.environ.get("JOB_DEF", "vrp-solver-jobdef")


def lambda_handler(event, context):
    body = json.loads(event.get("body") or "{}")
    if "depot" not in body or "orders" not in body:
        return {"statusCode": 400, "body": json.dumps({"error": "Thieu truong 'depot' hoac 'orders'"})}

    job_id = str(uuid.uuid4())[:8]
    now = datetime.now(timezone.utc).isoformat()
    input_key = f"jobs/{job_id}/input.json"

    # 1. Lưu input lên S3
    s3.put_object(Bucket=BUCKET, Key=input_key, Body=json.dumps(body), ContentType="application/json")

    # 2. Tạo bản ghi PENDING trong DynamoDB
    dynamodb.Table(TABLE).put_item(Item={
        "job_id": job_id,
        "status": "PENDING",
        "input_key": input_key,
        "created_at": now,
        "updated_at": now
    })

    # 3. Đẩy job sang AWS Batch (truyền biến JOB_ID vào container)
    resp = batch.submit_job(
        jobName=f"vrp-{job_id}",
        jobQueue=JOB_QUEUE,
        jobDefinition=JOB_DEF,
        containerOverrides={"environment": [{"name": "JOB_ID", "value": job_id}]}
    )

    return {
        "statusCode": 202,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps({
            "job_id": job_id,
            "batch_job_id": resp["jobId"],
            "status": "PENDING"
        })
    }