# AI Usage Log 
* **Đề tài:** Delivery Route Optimization (VRP) with OR-Tools on AWS Batch/Lambda
---

## Week 1: Thiết kế kiến trúc & Khởi tạo hạ tầng AWS

### 1. Công cụ sử dụng
* **Claude** (Model: Sonnet 4.5 / 3.5) & **Gemini**

### 2. Prompt đã nhập
> "Tôi đang làm project Solve vehicle routing with time-window and load constraints, and visualize the results on a map. Sản phẩm dự kiến: Simulated order data; OR-Tools solver packaged in a container (Batch/Lambda); distance matrix (self-hosted OSRM or Haversine); route map; heuristic comparison. Gợi ý tôi cách hoạt động của hệ thống."

### 3. Kết quả AI tạo ra (Tóm tắt)
* Đề xuất luồng kiến trúc phức tạp gồm: `Step Functions` điều phối hàng loạt job song song $\rightarrow$ `Lambda` sinh đơn (`orders.json`) $\rightarrow$ tự host `OSRM` trên `ECS Fargate` trong VPC private kèm Internal Load Balancer để tính ma trận khoảng cách $\rightarrow$ `Lambda/Batch` giải bài toán $\rightarrow$ `CloudFront` + `OAC` phân phối bản đồ HTML từ S3.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
Nhận thấy kiến trúc do AI gợi ý quá cồng kềnh, tốn nhiều chi phí duy trì (`ECS Fargate` chạy liên tục, `Load Balancer`, `Step Functions`) và dễ vượt ngân sách/giới hạn quyền `LabRole` của AWS Learner Lab, sinh viên đã chủ động tinh gọn lại thành quy trình bất đồng bộ tối ưu chi phí:
1. Người dùng gửi danh sách đơn hàng từ Web Application qua **Amazon API Gateway**.
2. **AWS Lambda (`submit-job`)** kiểm tra hợp lệ dữ liệu đầu vào và lưu file JSON lên **Amazon S3**.
3. Lambda ghi nhận trạng thái `PENDING` vào **Amazon DynamoDB (`VRPJobs`)** và đẩy yêu cầu xử lý sang **AWS Batch (Fargate)**.
4. **AWS Batch** khởi chạy Docker Container từ **Amazon ECR (`vrp-ortools-solver`)** chứa chương trình Python và Google OR-Tools.
5. Container tải dữ liệu từ S3, tính ma trận khoảng cách Haversine và giải bài toán CVRPTW, sau đó xuất kết quả (`routes.json`, `map.html`) ngược lại lên S3.
6. Container cập nhật trạng thái `SUCCEEDED` cùng đường dẫn kết quả vào DynamoDB; trường hợp job lỗi bất thường sẽ được **Amazon EventBridge** bắt sự kiện và kích hoạt Lambda cập nhật trạng thái `FAILED`.
7. Người dùng tra cứu trạng thái và tải kết quả qua API (`GET /jobs/{id}`); toàn bộ nhật ký thực thi được giám sát qua **Amazon CloudWatch**.

---

## Week 2:
---
### 1. Công cụ sử dụng
* **Gemini**

### 2. Prompt đã nhập
> "Hỗ trợ tôi xây dựng, cấu hình và debug toàn bộ mã nguồn Backend cho hệ thống tối ưu hóa lộ trình giao hàng VRP (Google OR-Tools) trên AWS:
> 1. **`solver/` (`solver.py`, `requirements.txt`, `Dockerfile`):** Đóng gói thuật toán giải bài toán CVRPTW bằng Google OR-Tools kèm trực quan hóa bản đồ Folium vào Docker container để chạy trên AWS Batch (Fargate).
> 2. **`lambdas/` (`submit_job.py`, `get_job.py`, `update_status.py`):** Hoàn thiện 3 hàm Lambda điều phối bất đồng bộ qua `os.environ["S3_BUCKET"]`; xác nhận khi gặp lỗi HTTP 500 (`NoSuchBucket`) có cần sửa code Python hay chỉ cập nhật biến môi trường trên AWS Lambda.
> 3. **`infra/` (`deploy.sh`) & AWS Batch Job Definition:** Đồng bộ biến `BUCKET="delivery-route-optimization-grouppt"` trong `infra/deploy.sh` và truyền lại `S3_BUCKET` trong `containerProperties.environment` để đăng ký revision mới (`vrp-solver-jobdef:2`), đảm bảo container đọc/ghi đúng `input.json`, `result.json`, `map.html` trên S3.
> 4. **Kiểm thử E2E & Debug trên CloudShell:** Cung cấp lệnh


### 3. Kết quả AI tạo ra (Tóm tắt)
* **`solver/` (`solver.py`, `requirements.txt`, `Dockerfile`):** Hướng dẫn đóng gói thuật toán giải bài toán CVRPTW (Google OR-Tools) cùng thư viện trực quan hóa bản đồ Folium vào Docker image chạy trên AWS Batch (Fargate).
* **`lambdas/` (`submit_job.py`, `get_job.py`, `update_status.py`):** Giải thích cơ chế đọc biến môi trường động `os.environ["S3_BUCKET"]`, xác nhận không cần sửa code Python khi gặp lỗi HTTP 500 (`NoSuchBucket`) và hướng dẫn chạy `aws lambda update-function-configuration` cho cả 3 hàm Lambda.
* **`infra/` (`deploy.sh`) & AWS Batch Job Definition:** Hướng dẫn đồng bộ biến `BUCKET="delivery-route-optimization-grouppt"` trong `infra/deploy.sh` và cung cấp cấu hình `containerProperties.environment` để đăng ký revision mới `vrp-solver-jobdef:2`, đảm bảo container đọc/ghi đúng `input.json`, `result.json`, `map.html` trên S3.
* **Kiểm thử E2E & Debug trên CloudShell:** Cung cấp lệnh `curl` (`POST /jobs`, `GET /jobs/{id}`) kèm payload JSON mẫu và các lệnh AWS CLI (`aws batch describe-jobs`, `aws logs get-log-events`) để theo dõi trạng thái job, kiểm tra log container và lấy đường dẫn `result_url`, `map_url`.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
1. Chủ động kiểm tra log thực tế trên CloudWatch và chạy `aws s3 ls` để xác định đúng tên bucket dự án đang tồn tại trên AWS Learner Lab là `delivery-route-optimization-grouppt` (thay vì tên mặc định cũ).
2. Tự chạy lệnh cập nhật biến môi trường cho cả 3 hàm Lambda, đăng ký `vrp-solver-jobdef:2` trên AWS Batch, và đồng bộ lại biến `BUCKET` trong file `infra/deploy.sh`.
3. Xử lý lỗi dán lệnh trên CloudShell (`No host part in the URL` do chưa gán biến `$API`, kẹt dấu nhắc `>` do dán đè câu lệnh) bằng cách gán lại biến `API="https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com"` và chạy tách riêng từng lệnh.
4. Thực hiện kiểm thử End-to-End thực tế với bộ dữ liệu mẫu (2 xe, 3 đơn hàng tại TP.HCM): xác nhận Batch job `48d31204-dae5-4fa6-b5d2-80ac0343b055` (`job_id: 60834b0e`) đạt trạng thái `SUCCEEDED` sau ~43 giây với `total_distance: 8780.0`, kiểm tra đầy đủ file `result.json` và mở thành công bản đồ `map.html` từ Pre-signed URL.
