import os
import json
import boto3
from decimal import Decimal

s3 = boto3.client("s3")
dynamodb = boto3.resource("dynamodb")

BUCKET = os.environ["S3_BUCKET"]
TABLE = os.environ.get("DDB_TABLE", "VRPJobs")


class DecimalEncoder(json.JSONEncoder):
    def default(self, o):
        if isinstance(o, Decimal):
            return float(o)
        return super().default(o)


def lambda_handler(event, context):
    job_id = (event.get("pathParameters") or {}).get("id")
    if not job_id:
        return {"statusCode": 400, "body": json.dumps({"error": "Thieu job id"})}

    res = dynamodb.Table(TABLE).get_item(Key={"job_id": job_id})
    item = res.get("Item")
    if not item:
        return {"statusCode": 404, "body": json.dumps({"error": "Khong tim thay job"})}

    # Nếu đã hoàn thành, tạo Presigned URL cho result.json và map.html (hiệu lực 1 giờ)
    if item.get("status") == "SUCCEEDED":
        if "result_key" in item:
            item["result_url"] = s3.generate_presigned_url(
                "get_object", Params={"Bucket": BUCKET, "Key": item["result_key"]}, ExpiresIn=3600
            )
        if "map_key" in item:
            item["map_url"] = s3.generate_presigned_url(
                "get_object", Params={"Bucket": BUCKET, "Key": item["map_key"]}, ExpiresIn=3600
            )

    return {
        "statusCode": 200,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(item, cls=DecimalEncoder)
    }