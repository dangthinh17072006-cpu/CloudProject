# Delivery Route Optimization (CVRPTW) – OR-Tools on AWS Batch/Lambda

- **Môn học:** Cloud Computing đợt 2, HK1 2026–2027
- **Giảng viên hướng dẫn:** ThS. Huỳnh Xuân Phụng
- **Nhóm thực hiện:** GroupPT — **Đặng Tấn Phúc Thịnh (MSSV: 24110135)**
- **AWS Region:** `us-east-1`
- **S3 Bucket:** `delivery-route-optimization-grouppt`
- **HTTP API:** `https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com` (đã xóa khi dọn dẹp)

> **Trạng thái ngày 31/12/2026:** tài nguyên của dự án đã được dọn dẹp (`evidence/cleanup_verify.txt`); rule EventBridge `vrp-batch-failed-rule` còn sót đã được xóa sau đó (`evidence/eventbridge_cleanup.txt`). Muốn chạy lại phải triển khai theo mục bên dưới.

Dự án mô phỏng bài toán định tuyến xe có ràng buộc tải trọng và cửa sổ thời gian (CVRPTW). Google OR-Tools chạy trong Docker container trên AWS Batch (Fargate); kết quả JSON và bản đồ Folium được lưu trên S3. API Gateway và Lambda cung cấp luồng gửi job và tra cứu trạng thái bất đồng bộ.

## Cấu trúc Repository
- `docs/`: Sơ đồ kiến trúc (`vrp-aws-architecture-v3.drawio`) và nhật ký AI (`AI_USAGE.md`).
- `evidence/`: Bằng chứng kiểm thử (`deploy/`, `benchmark.md`, `benchmark_results.csv`, `e2e_*.txt`, `s3_public_access.json`, `validate_test.txt`, `cors_options_test.txt`, `cors_strict_evidence.txt`, `batch_fail_*.json`, `cleanup_log.txt`, `cleanup_verify.txt`, `eventbridge_cleanup.txt`, `billing_final.png`).
- `infra/`: Script tự động khởi tạo (`setup.sh`), triển khai (`deploy.sh`) và dọn dẹp (`cleanup.sh`).
- `lambdas/`: 3 hàm Lambda điều phối (`submit_job.py`, `get_job.py`, `update_status.py`).
- `scripts/`: Script benchmark và kiểm thử (`benchmark_heuristics.py`, `e2e_test.sh`, `validate_test.sh`).
- `solver/`: Bộ giải CVRPTW bằng OR-Tools và Folium (`solver.py`, `Dockerfile`, `requirements.txt`).
- `web/`: Trang web demo (`index.html`).
- `worklog/`: Nhật ký tiến độ hàng tuần (`week1.md` đến `week4.md`).

## Tiến độ thực hiện
- **Tuần 1:** Hoàn thiện sơ đồ kiến trúc và hạ tầng nền tảng trên `us-east-1` (S3 `delivery-route-optimization-grouppt`, DynamoDB `VRPJobs`, ECR `vrp-ortools-solver`, Batch CE `vrp-fargat`, queue `vrp-queue`, job def `vrp-hello`, tag `Project=DeliveryRouteOptimization`, `Owner=GroupPT`).
- **Tuần 2:** Triển khai Serverless (Lambda `python3.12`, HTTP API, EventBridge `vrp-batch-failed-rule`) kết nối `vrp-solver-jobdef:2`. Kiểm thử E2E thành công với job `60834b0e` (`SUCCEEDED`, `total_distance: 8780.0` m, xuất đủ `result.json` và `map.html`). Commit bổ sung: `367eac5d` (worklog tuần 1), `5f2e2619` (sửa tên trong sơ đồ và script hạ tầng), `a3dd5976` (README).
- **Tuần 3:**
  - **Benchmark:** 16 lần chạy (4 kích thước 20/30/40/50 điểm × 4 cấu hình: `PATH_CHEAPEST_ARC`, `SAVINGS`, `PARALLEL_CHEAPEST_INSERTION` và `GLS`) lưu tại `evidence/benchmark_results.csv` và `evidence/benchmark.md`.
  - **Bảo mật S3:** 4 thiết lập Block Public Access đều bật (`true`) trong `evidence/s3_public_access.json`.
  - **Validate & CORS:** `evidence/validate_test.txt` đạt **11/11 ca** đúng mã HTTP mong đợi (400/202); `evidence/cors_options_test.txt` ghi nhận `OPTIONS` HTTP 204 cùng các header CORS. Ngày 30/12, CORS được siết từ `*` về `http://localhost:5500` (`evidence/cors_strict_evidence.txt`).
  - **Batch FAILED & CloudWatch:** Ghi nhận job chuyển `FAILED`, log lỗi solver và lần gọi Lambda `vrp-update-status`.
  - **E2E & Deploy:** `evidence/e2e_20261223T173533Z.txt` xác nhận ca hợp lệ `8cf1ca6a` (`SUCCEEDED`, distance `18906.0` m, tải được JSON/map) và ca ép lỗi `cef1f0f8` (`FAILED`), kết luận **PASS**. Metadata ngày 24/12/2026 lưu cả lần deploy lỗi (exit 1) và lần chạy lại thành công (exit 0).
- **Tuần 4:**
  - **CORS:** Chỉ cho phép origin `http://localhost:5500` (`evidence/cors_strict_evidence.txt`).
  - **Web demo & E2E:** `web/index.html` gửi job, theo dõi trạng thái (poll mỗi 4 giây) và hiển thị bản đồ. Chạy thử E2E với bộ mẫu TP.HCM (2 xe, 3 đơn) — job `002b3e38` (`SUCCEEDED` sau 47 giây, `23696` m ≈ `23.70 km`, xuất đủ `input.json`, `result.json`, `map.html`). Video demo: https://youtu.be/vezEHJFXiKI.
  - **Chi phí & dọn dẹp:** Cost Explorer ghi nhận `0.02 USD` trước khi dọn dẹp (`evidence/billing_final.png`); kết quả dọn dẹp lưu trong `evidence/cleanup_log.txt` và `evidence/cleanup_verify.txt`. Rule `vrp-batch-failed-rule` được xóa sau đó, lúc 15:09 ngày 31/12 (`evidence/eventbridge_cleanup.txt`, commit `b9f7b77`).

## Kiến trúc & Luồng hoạt động
1. Client gửi `POST /jobs` kèm `depot` và danh sách `orders` → API Gateway → `vrp-submit-job`.
2. `vrp-submit-job` kiểm tra dữ liệu; nếu hợp lệ thì lưu `input.json` lên S3, tạo bản ghi `PENDING` trong DynamoDB `VRPJobs` và submit job sang AWS Batch.
3. AWS Batch chạy image từ ECR, tải `input.json` từ S3, giải CVRPTW bằng OR-Tools, xuất `result.json` & `map.html` lên S3 và cập nhật DynamoDB thành `SUCCEEDED`.
4. Client gọi `GET /jobs/{job_id}` để poll trạng thái qua `vrp-get-job` và nhận pre-signed URL khi hoàn tất.
5. EventBridge theo dõi Batch job `FAILED` và gọi Lambda `vrp-update-status` cập nhật trạng thái lỗi vào DynamoDB.
6. CloudWatch Logs lưu nhật ký thực thi Lambda và Batch để kiểm tra, debug.

## API

| Method | Đường dẫn | Kết quả |
| :--- | :--- | :--- |
| `POST` | `/jobs` | `202` kèm `job_id`, `batch_job_id`, `status`; `400` kèm `error` nếu dữ liệu sai |
| `GET` | `/jobs/{id}` | Trạng thái `PENDING`, `RUNNING`, `SUCCEEDED` hoặc `FAILED`; khi thành công có `total_distance` (m), `result_url`, `map_url` (hiệu lực 1 giờ); `404` nếu không có job |

```json
{
  "depot": {"lat": 10.85, "lon": 106.77},
  "orders": [{"lat": 10.80, "lon": 106.70, "demand": 10, "time_window": [0, 86400], "service_time": 300}],
  "num_vehicles": 2,
  "vehicle_capacity": 100,
  "time_limit_sec": 10
}
```

Bắt buộc có `depot` và `orders` (1–200 đơn). Mặc định: 3 xe, tải trọng 100, mỗi đơn `demand` 10, `service_time` 300 giây, tìm kiếm 10 giây. `time_window` tính bằng giây từ 00:00. Khoảng cách tính theo Haversine, tốc độ giả định khoảng 30 km/h.

## Hạn chế
- Khoảng cách là đường chim bay (Haversine), không phải đường đi thực tế.
- API chưa có xác thực; CORS chỉ chặn trình duyệt từ origin khác, không chặn `curl`.
- Benchmark dùng dữ liệu giả lập với khoảng cách Euclidean.
- Job definition của solver còn đăng ký thủ công.

## Triển khai, Kiểm thử & Dọn dẹp
*Yêu cầu: AWS CLI đã cấu hình credentials hợp lệ (AWS Learner Lab còn hiệu lực), Bash/CloudShell, Docker (khi build image) và Python 3. Chạy các lệnh từ thư mục gốc của repo.*

1. **Xác nhận account & region:**
   ```bash
   export AWS_REGION=us-east-1
   export AWS_DEFAULT_REGION="$AWS_REGION"
   export AWS_PAGER=""
   aws sts get-caller-identity
   ```
2. **Tạo hạ tầng nền tảng** (S3, DynamoDB, ECR, Batch):
   ```bash
   OWNER="GroupPT" bash infra/setup.sh
   ```
3. **Build và đẩy image solver lên ECR:**
   ```bash
   ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
   REGISTRY="$ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com"
   aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
   docker build -t "$REGISTRY/vrp-ortools-solver:latest" solver/
   docker push "$REGISTRY/vrp-ortools-solver:latest"
   ```
4. **Đăng ký job definition `vrp-solver-jobdef`** (thực hiện thủ công, chưa có trong script): Fargate, dùng image ở bước 3, job role và execution role là `LabRole`, biến môi trường `S3_BUCKET=<bucket-tạo-ở-bước-2>` (trong lần chạy của nhóm là `delivery-route-optimization-grouppt`).
5. **Triển khai Lambda, HTTP API và EventBridge:**
   ```bash
   bash infra/deploy.sh
   ```
6. **Kiểm thử** (truyền endpoint mới mà `deploy.sh` in ra qua biến môi trường `API`):
   ```bash
   API="https://<id-mới>.execute-api.us-east-1.amazonaws.com" bash scripts/validate_test.sh
   API="https://<id-mới>.execute-api.us-east-1.amazonaws.com" bash scripts/e2e_test.sh
   ```
7. **Chạy web demo:** sửa hằng `API` trong `web/index.html` thành endpoint mà `deploy.sh` in ra (API tạo lại sẽ có ID mới), rồi chạy:
   ```bash
   python3 -m http.server 5500 --directory web
   ```
   *(Trên Windows có thể dùng `python -m http.server 5500 --directory web`.)*
   Mở đúng địa chỉ `http://localhost:5500` (không dùng `127.0.0.1`).
8. **Dọn dẹp** (xóa toàn bộ dữ liệu trong bucket và bảng):
   ```bash
   bash infra/cleanup.sh
   ```
   Script này không xóa Lambda, HTTP API, EventBridge rule và CloudWatch log group; cần xóa thủ công. Nếu compute environment chưa xóa được do còn liên kết job queue, chờ queue xóa xong rồi chạy lại lệnh xóa:
   ```bash
   aws batch delete-compute-environment --compute-environment vrp-fargat
   ```
   Kiểm tra target ID và xóa rule EventBridge:
   ```bash
   aws events list-targets-by-rule --rule vrp-batch-failed-rule
   aws events remove-targets --rule vrp-batch-failed-rule --ids <id-từ-lệnh-trên>
   aws events delete-rule --name vrp-batch-failed-rule
   ```