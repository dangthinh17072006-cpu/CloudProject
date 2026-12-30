# Delivery Route Optimization (CVRPTW) – OR-Tools on AWS Batch/Lambda

- **Môn học:** Cloud Computing đợt 2, HK1 2026–2027
- **Giảng viên hướng dẫn:** ThS. Huỳnh Xuân Phụng
- **Nhóm thực hiện:** GroupPT — **Đặng Tấn Phúc Thịnh (MSSV: 24110135)**
- **AWS Region:** `us-east-1`
- **S3 Bucket:** `delivery-route-optimization-grouppt`
- **HTTP API:** `https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com`

Dự án mô phỏng bài toán định tuyến xe có ràng buộc tải trọng và cửa sổ thời gian (CVRPTW). Google OR-Tools chạy trong Docker container trên AWS Batch (Fargate); kết quả JSON và bản đồ Folium được lưu trên S3. API Gateway và Lambda cung cấp luồng gửi job và tra cứu trạng thái bất đồng bộ.

## Cấu trúc Repository
- `docs/`: Sơ đồ kiến trúc (`vrp-aws-architecture-v3.drawio`) và nhật ký AI (`AI_USAGE.md`).
- `evidence/`: Bằng chứng kiểm thử (`deploy/`, `benchmark.md`, `benchmark_results.csv`, `e2e_*.txt`, `s3_public_access.json`, `validate_test.txt`, `cors_options_test.txt`, `cors_restricted_test.txt`, `batch_fail_*.json`).
- `infra/`: Script tự động khởi tạo (`setup.sh`), triển khai (`deploy.sh`) và dọn dẹp (`cleanup.sh`).
- `lambdas/`: 3 hàm Lambda điều phối (`submit_job.py`, `get_job.py`, `update_status.py`).
- `scripts/`: Script benchmark và kiểm thử (`benchmark_heuristics.py`, `e2e_test.sh`, `validate_test.sh`).
- `solver/`: Bộ giải CVRPTW bằng OR-Tools và Folium (`solver.py`, `Dockerfile`, `requirements.txt`).
- `worklog/`: Nhật ký tiến độ hàng tuần (`week1.md`, `week2.md`, `week3.md`).

## Tiến độ thực hiện
- **Tuần 1:** Hoàn thiện sơ đồ kiến trúc và hạ tầng nền tảng trên `us-east-1` (S3 `delivery-route-optimization-grouppt`, DynamoDB `VRPJobs`, ECR `vrp-ortools-solver`, Batch CE `vrp-fargat`, queue `vrp-queue`, job def `vrp-hello`, tag `Project=DeliveryRouteOptimization`, `Owner=GroupPT`).
- **Tuần 2:** Triển khai Serverless (Lambda `python3.12`, HTTP API, EventBridge `vrp-batch-failed-rule`) kết nối `vrp-solver-jobdef:2`. Kiểm thử E2E thành công với job `60834b0e` (`SUCCEEDED`, `total_distance: 8780.0` m, xuất đủ `result.json` và `map.html`). Commit bổ sung: `367eac5d` (worklog tuần 1), `5f2e2619` (sửa tên trong sơ đồ và script hạ tầng), `a3dd5976` (README).
- **Tuần 3:**
  - **Benchmark:** 16 lần chạy (4 kích thước 20/30/40/50 điểm × 4 cấu hình: `PATH_CHEAPEST_ARC`, `SAVINGS`, `PARALLEL_CHEAPEST_INSERTION` và `GLS`) lưu tại `evidence/benchmark_results.csv` và `evidence/benchmark.md`.
  - **Bảo mật S3:** 4 thiết lập Block Public Access đều bật (`true`) trong `evidence/s3_public_access.json`.
  - **Validate & CORS:** `evidence/validate_test.txt` đạt **11/11 ca** đúng mã HTTP mong đợi (400/202); `evidence/cors_options_test.txt` ghi nhận `OPTIONS` HTTP 204 cùng các header CORS. Ngày 30/12, CORS được siết từ `*` về `http://localhost:5500` (`evidence/cors_restricted_test.txt`).
  - **Batch FAILED & CloudWatch:** Ghi nhận job chuyển `FAILED`, log lỗi solver và lần gọi Lambda `vrp-update-status`.
  - **E2E & Deploy:** `evidence/e2e_20261223T173533Z.txt` xác nhận ca hợp lệ `8cf1ca6a` (`SUCCEEDED`, distance `18906.0` m, tải được JSON/map) và ca ép lỗi `cef1f0f8` (`FAILED`), kết luận **PASS**. Metadata ngày 24/12/2026 lưu cả lần deploy lỗi (exit 1) và lần chạy lại thành công (exit 0).

## Kiến trúc & Luồng hoạt động
1. Client gửi `POST /jobs` kèm `depot` và danh sách `orders` $\rightarrow$ API Gateway $\rightarrow$ `vrp-submit-job`.
2. `vrp-submit-job` kiểm tra dữ liệu; nếu hợp lệ thì lưu `input.json` lên S3, tạo bản ghi `PENDING` trong DynamoDB `VRPJobs` và submit job sang AWS Batch.
3. AWS Batch chạy image từ ECR, tải `input.json` từ S3, giải CVRPTW bằng OR-Tools, xuất `result.json` & `map.html` lên S3 và cập nhật DynamoDB thành `SUCCEEDED`.
4. Client gọi `GET /jobs/{job_id}` để poll trạng thái qua `vrp-get-job` và nhận pre-signed URL khi hoàn tất.
5. EventBridge theo dõi Batch job `FAILED` và gọi Lambda `vrp-update-status` cập nhật trạng thái lỗi vào DynamoDB.
6. CloudWatch Logs lưu nhật ký thực thi Lambda và Batch để kiểm tra, debug.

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
4. **Đăng ký job definition `vrp-solver-jobdef`** (thực hiện thủ công, chưa có trong script): Fargate, dùng image ở bước 3, job role và execution role là `LabRole`, biến môi trường `S3_BUCKET=delivery-route-optimization-grouppt`.
5. **Triển khai Lambda, HTTP API và EventBridge:**
   ```bash
   bash infra/deploy.sh
   ```
6. **Kiểm thử:**
   ```bash
   bash scripts/validate_test.sh
   bash scripts/e2e_test.sh
   ```
7. **Dọn dẹp** (xóa toàn bộ dữ liệu trong bucket và bảng):
   ```bash
   bash infra/cleanup.sh
   ```
   Script này không xóa Lambda, HTTP API, EventBridge rule và CloudWatch log group; cần xóa thủ công.