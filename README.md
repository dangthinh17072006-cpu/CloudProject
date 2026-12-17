# Delivery Route Optimization (VRP) with OR-Tools on AWS Batch/Lambda

- **Môn học:** Cloud Computing đợt 2, HK1 2026-2027
- **Giảng viên hướng dẫn:** ThS. Huỳnh Xuân Phụng
- **Nhóm thực hiện:** GroupPT — **Đặng Tấn Phúc Thịnh (MSSV: 24110135)**

Giải bài toán định tuyến xe có ràng buộc tải trọng và cửa sổ thời gian (CVRPTW) bằng Google OR-Tools, đóng gói trong container chạy trên AWS Batch (Fargate) và hiển thị tuyến đường trên bản đồ Folium.

## Cấu trúc Repository
- `docs/`: Sơ đồ kiến trúc (`vrp-aws-architecture-v3.drawio`) và nhật ký AI (`AI_USAGE.md`).
- `infra/`: Script tự động khởi tạo (`setup.sh`), triển khai (`deploy.sh`) và dọn dẹp (`cleanup.sh`).
- `lambdas/`: 3 hàm Lambda điều phối (`submit_job.py`, `get_job.py`, `update_status.py`).
- `solver/`: Bộ giải VRP bằng OR-Tools và Folium (`solver.py`, `requirements.txt`, `Dockerfile`).
- `worklog/`: Nhật ký tiến độ hàng tuần (`week1.md`, `week2.md`).

## Tiến độ thực hiện
- **Tuần 1:** Hoàn thiện sơ đồ kiến trúc và hạ tầng nền tảng trên `us-east-1` (S3 `delivery-route-optimization-grouppt`, DynamoDB `VRPJobs`, ECR `vrp-ortools-solver`, Batch CE `vrp-fargat`, queue `vrp-queue`, job def `vrp-hello`, tag `Project=DeliveryRouteOptimization`, `Owner=GroupPT`).
- **Tuần 2:** Triển khai Serverless (Lambda `python3.12`, HTTP API `https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com`, EventBridge `vrp-batch-failed-rule`) kết nối `vrp-solver-jobdef:2`. Kiểm thử E2E thành công với job `60834b0e` (`SUCCEEDED`, `total_distance: 8780.0` m, xuất đủ `result.json` và `map.html`).

## Kiến trúc & Luồng hoạt động
- `POST /jobs` → API Gateway → `vrp-submit-job` → S3 (`input.json`) + DynamoDB (`PENDING`) → AWS Batch (`vrp-queue`).
- Container kéo từ ECR → đọc `input.json` → chạy OR-Tools → ghi `result.json` & `map.html` lên S3 → cập nhật DynamoDB.
- `GET /jobs/{id}` → API Gateway → `vrp-get-job` → DynamoDB → trả trạng thái & Pre-signed URL.
- EventBridge bắt Batch job `FAILED` → `vrp-update-status` cập nhật trạng thái `FAILED` vào DynamoDB.

## Triển khai, Kiểm thử & Dọn dẹp
1. Khởi tạo hạ tầng: `bash infra/setup.sh`
2. Triển khai Serverless: `export AWS_PAGER="" && bash infra/deploy.sh`
3. Test API: Gửi `POST` kèm payload JSON tới `https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com/jobs` và tra cứu kết quả bằng `GET /jobs/<job_id>`.
4. Dọn dẹp tài nguyên: `bash infra/cleanup.sh`