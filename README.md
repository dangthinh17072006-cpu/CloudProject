# Delivery Route Optimization (VRP) with OR-Tools on AWS Batch/Lambda

- **Môn học:** Cloud Computing đợt 2, HK1 2026-2027
- **Giảng viên hướng dẫn:** ThS. Huỳnh Xuân Phụng
- **Nhóm thực hiện:** GroupPT — **Đặng Tấn Phúc Thịnh (MSSV: 24110135)**

Giải bài toán định tuyến xe có ràng buộc tải trọng và cửa sổ thời gian (CVRPTW) bằng Google OR-Tools, đóng gói trong container chạy trên AWS Batch (Fargate) và hiển thị tuyến đường trên bản đồ Folium.

## Cấu trúc Repository

- `docs/vrp-aws-architecture-v3.drawio`: Sơ đồ kiến trúc hệ thống (mở bằng app.diagrams.net).
- `docs/AI_USAGE.md`: Nhật ký khai báo sử dụng công cụ AI hỗ trợ theo từng tuần.
- `infra/setup.sh`, `infra/deploy.sh`, `infra/cleanup.sh`: Script khởi tạo nền tảng, triển khai Serverless (Lambda, API Gateway, EventBridge) và dọn dẹp tài nguyên AWS.
- `lambdas/`: Mã nguồn 3 hàm AWS Lambda (`submit_job.py`, `get_job.py`, `update_status.py`).
- `solver/`: Mã nguồn bộ giải bài toán VRP (`solver.py`, `requirements.txt`, `Dockerfile`).
- `worklog/`: Nhật ký tiến độ và phân bổ thời gian làm việc hàng tuần (`week1.md`, `week2.md`, ...).

## Tiến độ thực hiện

### Tuần 1: Nền tảng hạ tầng
| Hạng mục | Chi tiết |
| :--- | :--- |
| **Sơ đồ kiến trúc** | `docs/vrp-aws-architecture-v3.drawio` (luồng nộp job, tra cứu, xử lý lỗi EventBridge) |
| **Hạ tầng nền tảng** | S3 bucket `delivery-route-optimization-grouppt`, DynamoDB `VRPJobs`, ECR repository `vrp-ortools-solver`, AWS Batch (Fargate), job thử `hello-test` |
| **Quy chuẩn Tag** | `Project=DeliveryRouteOptimization`, `Owner=GroupPT` |

### Tuần 2: Triển khai Serverless & Kiểm thử End-to-End
| Hạng mục | Chi tiết |
| :--- | :--- |
| **Backend & Container** | Hoàn thiện `solver/` (OR-Tools + Folium), 3 hàm Lambda (`python3.12`) và script `infra/deploy.sh` |
| **API Gateway & Batch** | HTTP API `https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com` kết nối `vrp-solver-jobdef:2` trên `vrp-queue` |
| **Kiểm thử E2E** | Job `60834b0e` (`SUCCEEDED` sau ~43 giây), `total_distance: 8780.0` m, xuất đủ `result.json` và bản đồ `map.html` |

## Kiến trúc hệ thống

- **Nộp job:** `POST /jobs` $\rightarrow$ API Gateway $\rightarrow$ Lambda `vrp-submit-job` $\rightarrow$ S3 (`input.json`) + DynamoDB (`PENDING`) $\rightarrow$ AWS Batch (`vrp-queue`).
- **Giải bài toán:** Container kéo từ ECR (`vrp-ortools-solver`), đọc `input.json` từ S3, chạy OR-Tools, ghi `result.json` & `map.html` lên S3, cập nhật DynamoDB.
- **Tra cứu kết quả:** `GET /jobs/{id}` $\rightarrow$ Lambda `vrp-get-job` $\rightarrow$ DynamoDB $\rightarrow$ trả về trạng thái và Pre-signed URL.
- **Xử lý lỗi:** EventBridge (`vrp-batch-failed-rule`) bắt Batch job `FAILED` $\rightarrow$ Lambda `vrp-update-status` ghi trạng thái `FAILED` vào DynamoDB.

## Hướng dẫn triển khai, kiểm thử & dọn dẹp

**1. Khởi tạo hạ tầng nền tảng:**
Script tạo S3 bucket (chặn truy cập công khai), bảng DynamoDB `VRPJobs` (on-demand), ECR repository, Batch compute environment (Fargate), job queue và job definition:
```bash
bash infra/setup.sh