# Worklog week 1
**Student:** Đặng Tấn Phúc Thịnh – MSSV: 24110135

| Date | Task performed | Hours | AWS services / resources | Evidence (link / file) | Problems & how solved |
| :--- | :--- | :---: | :--- | :--- | :--- |
| 09/12 | Nghiên cứu các dịch vụ AWS cần dùng và chọn kiến trúc bất đồng bộ tối ưu chi phí cho Learner Lab. | 1.5 | Batch, Lambda, API Gateway, ECR, S3, DynamoDB, CloudWatch, EventBridge | `README.md` | Hạn chế quyền IAM của Learner Lab (`LabRole`) và chi phí duy trì liên tục $\rightarrow$ Chọn kiến trúc Serverless + AWS Batch (Fargate) dùng `LabRole`. |
| 10/12 | Dựng nền tảng trên AWS Learner Lab (`us-east-1`), gắn tag (`Project=DeliveryRouteOptimization`, `Owner=GroupPT`) và chạy thử job kiểm tra đường ống. | 2.5 | AWS Batch (Fargate CE `vrp-fargat`, queue `vrp-queue`, job def `vrp-hello`), S3, DynamoDB (`VRPJobs`), ECR (`vrp-ortools-solver`) | AWS Console (`us-east-1`); job `hello-test` (`SUCCEEDED`) | Job thử ban đầu kẹt trạng thái `RUNNABLE` do thiếu cấu hình mạng VPC $\rightarrow$ Lấy default VPC subnets & security group trong `setup.sh`, job chuyển sang `SUCCEEDED`. |
| 14/12 | Tạo repository GitHub công khai `CloudProject`, viết `README.md`, `.gitignore`, script hạ tầng `infra/setup.sh` và `infra/cleanup.sh`. | 2.0 | GitHub, AWS CLI, IAM (`LabRole`) | `README.md`, `.gitignore`, `infra/setup.sh`, `infra/cleanup.sh`; commit `92f566a` | Trùng tên S3 bucket toàn cầu khi khởi tạo $\rightarrow$ Dùng biến `${ACCOUNT_ID}` tạo tên bucket duy nhất `vrp-ortools-<AccountID>-us-east-1`. |
| 15/12 | Thiết kế và vẽ sơ đồ kiến trúc: luồng nộp job bất đồng bộ, luồng tra cứu kết quả, nhánh xử lý job `FAILED` qua EventBridge. | 2.0 | AWS Batch, EventBridge, Lambda, API Gateway, S3, DynamoDB | `docs/vrp-aws-architecture-v3.drawio`; commit `92f566a` | Cần xử lý trường hợp container job bị lỗi giữa chừng $\rightarrow$ Bổ sung EventBridge rule bắt trạng thái `FAILED` gọi Lambda cập nhật DynamoDB. |
| **Total** | | **8.0** |  | | |
# Worklog week 1

