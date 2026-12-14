# Delivery Route Optimization (VRP) with OR-Tools on AWS Batch/Lambda

Môn: Cloud Computing đợt 2, HK1 2026-2027. GVHD: Huỳnh Xuân Phụng.
Nhóm: [Delivery Route Optimization] - [Đặng Tấn Phúc Thịnh - 24110135]

Giải bài toán định tuyến xe có ràng buộc tải trọng và cửa sổ thời gian bằng OR-Tools, chạy trong container
trên AWS Batch (Fargate), hiển thị tuyến đường trên bản đồ.

## Tuần 1: nền tảng

| Việc | Kết quả |
|---|---|
| Sơ đồ kiến trúc | `docs/vrp-aws-architecture-v3.drawio` (mở bằng app.diagrams.net) |
| Hạ tầng nền tảng | S3, DynamoDB `VRPJobs`, ECR, AWS Batch (Fargate), job thử `hello-test` |
| Tag | `Project=VRP`, `Owner=<tên>` |


## Kiến trúc

- Nộp job: `POST /jobs` → API Gateway → Lambda `submit-job` → S3 + DynamoDB (`PENDING`) → AWS Batch.
- Giải: container kéo từ ECR, đọc input từ S3, chạy OR-Tools, ghi kết quả lên S3, cập nhật DynamoDB.
- Tra cứu: `GET /jobs/{id}` → Lambda `get-job` → DynamoDB → presigned URL.
- Lỗi: EventBridge bắt Batch job `FAILED` → Lambda `update-status` ghi `FAILED`.

## Dựng hạ tầng (AWS Learner Lab, CloudShell, region us-east-1)

```bash
git clone https://github.com/<tên-github>/CloudProject.git
cd CloudProject
OWNER="Ten Ban" bash infra/setup.sh
```

Script tạo S3 bucket (chặn truy cập công khai), bảng DynamoDB `VRPJobs` (on-demand), ECR repository,
Batch compute environment (Fargate), job queue và job definition `vrp-hello`. Mọi tài nguyên gắn tag.
Kiểm tra bằng job thử:

```bash
aws batch submit-job --job-name hello-test --job-queue vrp-queue --job-definition vrp-hello
```

## Dọn dẹp

```bash
bash infra/cleanup.sh
```

## Quy ước

- Region cố định `us-east-1`. Chỉ dùng LabRole.
- Không commit credentials, `labsuser.pem`, mật khẩu hay API key.
