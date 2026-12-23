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
CORS_HEADERS = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "Content-Type,Authorization",
    "Access-Control-Allow-Methods": "OPTIONS,POST,GET",
    "Content-Type": "application/json",
}


def make_response(status_code: int, body: dict):
    return {
        "statusCode": status_code,
        "headers": CORS_HEADERS,
        "body": json.dumps(body, ensure_ascii=False),
    }

# Giới hạn để chặn request quá lớn
MAX_ORDERS = 200
MAX_VEHICLES = 50
MAX_TIME_LIMIT = 60
DAY = 86400


def is_int(v, lo, hi):
    # bool là lớp con của int nên phải loại riêng
    return type(v) is int and lo <= v <= hi


def is_coord(v, limit):
    # so sánh khoảng cũng loại luôn NaN và Infinity
    return type(v) in (int, float) and -limit <= v <= limit


def check_location(loc, name):
    if not isinstance(loc, dict):
        return f"{name} phai la object"
    if not is_coord(loc.get("lat"), 90) or not is_coord(loc.get("lon"), 180):
        return f"{name} can lat (-90..90) va lon (-180..180) la so"
    if "time_window" in loc:
        tw = loc["time_window"]
        if not (isinstance(tw, list) and len(tw) == 2
                and all(is_int(x, 0, DAY) for x in tw) and tw[0] <= tw[1]):
            return f"{name}.time_window phai la [start, end], so nguyen 0..{DAY}, start <= end"
    if "service_time" in loc and not is_int(loc["service_time"], 0, DAY):
        return f"{name}.service_time phai la so nguyen 0..{DAY}"
    return None


def validate(body):
    if not isinstance(body, dict):
        return "Body phai la mot JSON object"
    if "depot" not in body or "orders" not in body:
        return "Thieu truong 'depot' hoac 'orders'"
    orders = body["orders"]
    if not isinstance(orders, list) or not 1 <= len(orders) <= MAX_ORDERS:
        return f"'orders' phai la danh sach tu 1 den {MAX_ORDERS} phan tu"
    error = check_location(body["depot"], "depot")
    if error:
        return error
    for i, order in enumerate(orders):
        error = check_location(order, f"orders[{i}]")
        if error:
            return error
        if "demand" in order and not is_int(order["demand"], 0, 10**6):
            return f"orders[{i}].demand phai la so nguyen >= 0"
    for key, hi in (("num_vehicles", MAX_VEHICLES), ("vehicle_capacity", 10**6),
                    ("time_limit_sec", MAX_TIME_LIMIT)):
        if key in body and not is_int(body[key], 1, hi):
            return f"'{key}' phai la so nguyen tu 1 den {hi}"
    return None


def lambda_handler(event, context):
    # 1. Xử lý preflight CORS (OPTIONS)
    method = event.get("httpMethod") or event.get("requestContext", {}).get("http", {}).get("method")
    if method == "OPTIONS":
        return make_response(200, {"message": "OK"})

    # 2. Parse JSON an toàn
    try:
        body = json.loads(event.get("body") or "{}")
    except (json.JSONDecodeError, TypeError):
        return make_response(400, {"error": "Invalid JSON body"})

    # 3. Validate dữ liệu
    error = validate(body)
    if error:
        return make_response(400, {"error": error})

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

    return make_response(202, {
        "job_id": job_id,
        "batch_job_id": resp["jobId"],
        "status": "PENDING"
    })