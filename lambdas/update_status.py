import os
import boto3
from datetime import datetime, timezone

dynamodb = boto3.resource("dynamodb")
TABLE = os.environ.get("DDB_TABLE", "VRPJobs")


def lambda_handler(event, context):
    detail = event.get("detail", {})
    job_name = detail.get("jobName", "")
    # jobName có dạng "vrp-<job_id>"
    if job_name.startswith("vrp-"):
        job_id = job_name.replace("vrp-", "", 1)
        reason = detail.get("statusReason", "Batch job failed")
        dynamodb.Table(TABLE).update_item(
            Key={"job_id": job_id},
            UpdateExpression="SET #s = :s, error_reason = :r, updated_at = :t",
            ExpressionAttributeNames={"#s": "status"},
            ExpressionAttributeValues={
                ":s": "FAILED",
                ":r": reason,
                ":t": datetime.now(timezone.utc).isoformat()
            }
        )
    return {"status": "ok"}