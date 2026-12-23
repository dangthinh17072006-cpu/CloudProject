import os
import json
import boto3
from decimal import Decimal

s3 = boto3.client("s3")
dynamodb = boto3.resource("dynamodb")

BUCKET = os.environ["S3_BUCKET"]
TABLE = os.environ.get("DDB_TABLE", "VRPJobs")

CORS_HEADERS = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "Content-Type,Authorization",
    "Access-Control-Allow-Methods": "OPTIONS,POST,GET",
    "Content-Type": "application/json",
}


class DecimalEncoder(json.JSONEncoder):
    def default(self, o):
        if isinstance(o, Decimal):
            return float(o)
        return super().default(o)


def make_response(status_code: int, body: dict):
    return {
        "statusCode": status_code,
        "headers": CORS_HEADERS,
        "body": json.dumps(body, cls=DecimalEncoder, ensure_ascii=False),
    }


def lambda_handler(event, context):
    # Xử lý preflight CORS (OPTIONS)
    method = event.get("httpMethod") or event.get("requestContext", {}).get("http", {}).get("method")
    if method == "OPTIONS":
        return make_response(200, {"message": "OK"})

    job_id = (event.get("pathParameters") or {}).get("id")
    if not job_id:
        return make_response(400, {"error": "Thieu job id"})

    res = dynamodb.Table(TABLE).get_item(Key={"job_id": job_id})
    item = res.get("Item")
    if not item:
        return make_response(404, {"error": "Khong tim thay job"})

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

    return make_response(200, item)