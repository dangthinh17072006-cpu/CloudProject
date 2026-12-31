# AI Usage Log
**Đề tài:** Delivery Route Optimization (VRP) with OR-Tools on AWS Batch/Lambda

---

## Week 1: Thiết kế kiến trúc & Khởi tạo hạ tầng AWS

### 1. Công cụ sử dụng
- Claude (Model: Sonnet 4.5 / 3.5) & Gemini

### 2. Prompt đã nhập
> "Tôi đang làm project Solve vehicle routing with time-window and load constraints, and visualize the results on a map. Sản phẩm dự kiến: Simulated order data; OR-Tools solver packaged in a container (Batch/Lambda); distance matrix (self-hosted OSRM or Haversine); route map; heuristic comparison. Gợi ý tôi cách hoạt động của hệ thống."

### 3. Kết quả AI tạo ra (Tóm tắt)
- Đề xuất luồng kiến trúc phức tạp gồm: Step Functions điều phối hàng loạt job song song → Lambda sinh đơn (`orders.json`) → tự host OSRM trên ECS Fargate trong VPC private kèm Internal Load Balancer để tính ma trận khoảng cách → Lambda/Batch giải bài toán → CloudFront + OAC phân phối bản đồ HTML từ S3.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
Nhận thấy kiến trúc do AI gợi ý quá cồng kềnh, tốn nhiều chi phí duy trì (ECS Fargate chạy liên tục, Load Balancer, Step Functions) và dễ vượt ngân sách/giới hạn quyền `LabRole` của AWS Learner Lab, sinh viên đã chủ động tinh gọn lại thành quy trình bất đồng bộ tối ưu chi phí:
1. Người dùng gửi danh sách đơn hàng từ Web Application qua Amazon API Gateway.
2. AWS Lambda (`submit-job`) kiểm tra hợp lệ dữ liệu đầu vào và lưu file JSON lên Amazon S3.
3. Lambda ghi nhận trạng thái `PENDING` vào Amazon DynamoDB (`VRPJobs`) và đẩy yêu cầu xử lý sang AWS Batch (Fargate).
4. AWS Batch khởi chạy Docker Container từ Amazon ECR (`vrp-ortools-solver`) chứa chương trình Python và Google OR-Tools.
5. Container tải dữ liệu từ S3, tính ma trận khoảng cách Haversine và giải bài toán CVRPTW, sau đó xuất kết quả (`result.json` — bản thiết kế ban đầu dự kiến `routes.json`, và `map.html`) ngược lại lên S3.
6. Container cập nhật trạng thái `SUCCEEDED` cùng đường dẫn kết quả vào DynamoDB; trường hợp job lỗi bất thường sẽ được Amazon EventBridge bắt sự kiện và kích hoạt Lambda cập nhật trạng thái `FAILED`.
7. Người dùng tra cứu trạng thái và tải kết quả qua API (`GET /jobs/{id}`); toàn bộ nhật ký thực thi được giám sát qua Amazon CloudWatch.

---

## Week 2: Xây dựng Backend, đóng gói OR-Tools & Debug E2E

### 1. Công cụ sử dụng
- Gemini

### 2. Prompt đã nhập
> "Hỗ trợ tôi xây dựng, cấu hình và debug toàn bộ mã nguồn Backend cho hệ thống tối ưu hóa lộ trình giao hàng VRP (Google OR-Tools) trên AWS:
> 1. `solver/` (`solver.py`, `requirements.txt`, `Dockerfile`): Đóng gói thuật toán giải bài toán CVRPTW bằng Google OR-Tools kèm trực quan hóa bản đồ Folium vào Docker container để chạy trên AWS Batch (Fargate).
> 2. `lambdas/` (`submit_job.py`, `get_job.py`, `update_status.py`): Hoàn thiện 3 hàm Lambda điều phối bất đồng bộ qua `os.environ["S3_BUCKET"]`; xác nhận khi gặp lỗi HTTP 500 (`NoSuchBucket`) có cần sửa code Python hay chỉ cập nhật biến môi trường trên AWS Lambda.
> 3. `infra/` (`deploy.sh`) & AWS Batch Job Definition: Đồng bộ biến `BUCKET="delivery-route-optimization-grouppt"` trong `infra/deploy.sh` và truyền lại `S3_BUCKET` trong `containerProperties.environment` để đăng ký revision mới (`vrp-solver-jobdef:2`), đảm bảo container đọc/ghi đúng `input.json`, `result.json`, `map.html` trên S3.
> 4. Kiểm thử E2E & Debug trên CloudShell: Cung cấp lệnh `curl` kiểm thử (`POST /jobs`, `GET /jobs/{id}`) kèm payload JSON mẫu và các lệnh AWS CLI để theo dõi job và kiểm tra log container."

### 3. Kết quả AI tạo ra (Tóm tắt)
- `solver/` (`solver.py`, `requirements.txt`, `Dockerfile`): Hướng dẫn đóng gói thuật toán giải bài toán CVRPTW (Google OR-Tools) cùng thư viện trực quan hóa bản đồ Folium vào Docker image chạy trên AWS Batch (Fargate).
- `lambdas/` (`submit_job.py`, `get_job.py`, `update_status.py`): Giải thích cơ chế đọc biến môi trường động `os.environ["S3_BUCKET"]`, xác nhận không cần sửa code Python khi gặp lỗi HTTP 500 (`NoSuchBucket`) và hướng dẫn chạy `aws lambda update-function-configuration` cho cả 3 hàm Lambda.
- `infra/` (`deploy.sh`) & AWS Batch Job Definition: Hướng dẫn đồng bộ biến `BUCKET="delivery-route-optimization-grouppt"` trong `infra/deploy.sh` và cung cấp cấu hình `containerProperties.environment` để đăng ký revision mới `vrp-solver-jobdef:2`, đảm bảo container đọc/ghi đúng `input.json`, `result.json`, `map.html` trên S3.
- Kiểm thử E2E & Debug trên CloudShell: Cung cấp lệnh `curl` (`POST /jobs`, `GET /jobs/{id}`) kèm payload JSON mẫu và các lệnh AWS CLI (`aws batch describe-jobs`, `aws logs get-log-events`) để theo dõi trạng thái job, kiểm tra log container và lấy đường dẫn `result_url`, `map_url`.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
1. Chủ động kiểm tra log thực tế trên CloudWatch và chạy `aws s3 ls` để xác định đúng tên bucket dự án đang tồn tại trên AWS Learner Lab là `delivery-route-optimization-grouppt` (thay vì tên mặc định cũ).
2. Tự chạy lệnh cập nhật biến môi trường cho cả 3 hàm Lambda, đăng ký `vrp-solver-jobdef:2` trên AWS Batch, và đồng bộ lại biến `BUCKET` trong file `infra/deploy.sh`.
3. Xử lý lỗi dán lệnh trên CloudShell (`No host part in the URL` do chưa gán biến `$API`, kẹt dấu nhắc `>` do dán đè câu lệnh) bằng cách gán lại biến `API="https://y3oxbzxoxk.execute-api.us-east-1.amazonaws.com"` và chạy tách riêng từng lệnh.
4. Thực hiện kiểm thử End-to-End thực tế với bộ dữ liệu mẫu (2 xe, 3 đơn hàng tại TP.HCM): xác nhận Batch job `48d31204-dae5-4fa6-b5d2-80ac0343b055` (`job_id: 60834b0e`) đạt trạng thái `SUCCEEDED` sau ~43 giây với `total_distance: 8780.0`, kiểm tra đầy đủ file `result.json` và mở thành công bản đồ `map.html` từ Pre-signed URL.

---

## Week 3: Benchmark heuristic, bảo mật S3, validate/CORS và giám sát lỗi

### 1. Công cụ sử dụng
- Gemini & Claude (hỗ trợ giải thích thuật toán, rà soát cấu hình AWS CLI và gợi ý cấu trúc kiểm thử)

### 2. Prompt đã nhập
> "Hướng dẫn kiểm thử và hoàn thiện dự án CVRPTW trên AWS:
> 1. Benchmark các chiến lược khởi tạo OR-Tools trên bộ dữ liệu cố định 20, 30, 40, 50 điểm.
> 2. Kiểm tra cấu hình S3 Block Public Access.
> 3. Kiểm thử validate dữ liệu đầu vào và CORS của HTTP API.
> 4. Tạo tình huống AWS Batch FAILED và xác nhận EventBridge kích hoạt Lambda cập nhật DynamoDB.
> 5. Lưu log triển khai và kết quả kiểm thử vào `evidence/` để có thể đối chiếu."

### 3. Kết quả AI tạo ra (Tóm tắt)
- Benchmark heuristic (`scripts/benchmark_heuristics.py`): Gợi ý kịch bản sinh dữ liệu giả lập có seed, ma trận khoảng cách Euclidean và ràng buộc tải trọng/cửa sổ thời gian; so sánh 4 cấu hình (`PATH_CHEAPEST_ARC` không GLS, `PATH_CHEAPEST_ARC + GLS`, `SAVINGS + GLS`, `PARALLEL_CHEAPEST_INSERTION + GLS`) ở 20/30/40/50 điểm với giới hạn tìm kiếm 10 giây/cấu hình.
- Bảo mật S3: Hướng dẫn kiểm tra và trích xuất cấu hình Block Public Access của S3 bucket (`BlockPublicAcls`, `IgnorePublicAcls`, `BlockPublicPolicy`, `RestrictPublicBuckets`).
- Validate input & CORS: Gợi ý logic kiểm tra đầu vào trong `lambdas/submit_job.py` (JSON object, `depot`, danh sách 1–200 orders, tọa độ, `time_window`, `demand`) và cấu hình CORS trên HTTP API trong `infra/deploy.sh` (origin: `*`, methods `GET, POST, OPTIONS`, headers `content-type, authorization`).
- Giám sát lỗi & E2E: Đề xuất kịch bản ép lỗi AWS Batch để kiểm chứng luồng EventBridge → Lambda `vrp-update-status` → DynamoDB, cùng script kiểm thử tự động `scripts/e2e_test.sh` và cơ chế ghi log triển khai tự động vào `evidence/deploy/`.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
1. Chạy benchmark & lưu bằng chứng: Thực thi `scripts/benchmark_heuristics.py` và lưu kết quả đối chiếu tại `evidence/benchmark_results.csv` và `evidence/benchmark.md` (dữ liệu tổng hợp giả lập, không phải tọa độ GPS thực tế; thời gian chạy GLS xấp xỉ giới hạn 10 giây là thời gian tìm kiếm có giới hạn, không phải thời gian tối ưu toàn cục).
2. Xác minh bảo mật S3, Validate & CORS:
   - Kiểm tra trực tiếp `evidence/s3_public_access.json`: cả 4 cờ bảo mật public access đều là `true`.
   - Kiểm thử tự động validation qua `evidence/validate_test.txt`: 11/11 ca `PASS` (10 ca dữ liệu sai trả HTTP 400, ca hợp lệ trả HTTP 202).
   - Kiểm thử preflight qua `evidence/cors_options_test.txt`: `OPTIONS` trả HTTP 204 kèm đầy đủ header CORS (ghi nhận hạn chế: `AllowOrigins: *` chỉ phù hợp demo, khi triển khai thực tế cần giới hạn về domain frontend).
   - Ngày 30/12, theo hướng dẫn của Claude, siết CORS về `http://localhost:5500`; bằng chứng: `evidence/cors_strict_evidence.txt`.
3. Kiểm chứng luồng lỗi AWS Batch & CloudWatch: Lưu kết quả job thử tại `evidence/batch_fail_submit.json` và `evidence/batch_fail_status.json` (xác nhận Batch `FAILED` do container thoát lỗi). Trong `evidence/e2e_20261223T173533Z.txt`, ca ép lỗi qua API cho thấy solver không tìm được nghiệm khả thi, Batch chuyển `FAILED`, `GET` phản ánh đúng `FAILED` và log Lambda `vrp-update-status` xuất hiện trên CloudWatch.
4. Kiểm thử E2E & đối chiếu deploy: Chạy `scripts/e2e_test.sh` (tự động che phần chữ ký trong pre-signed URL khi ghi log); `evidence/e2e_20261223T173533Z.txt` xác nhận ca hợp lệ `SUCCEEDED` (tải được `result.json`, `map.html`) và ca lỗi `FAILED`, kết luận `KET QUA: PASS`. Với triển khai ngày 24/12/2026 (`evidence/deploy/`), sau một lần deploy lỗi thì lần chạy lại đã thành công (metadata ghi nhận Account `695095580252`, region `us-east-1` và endpoint HTTP API của dự án).

---

## Week 4: Siết CORS, trang web demo và dọn dẹp tài nguyên AWS

### 1. Công cụ sử dụng
- Claude (hướng dẫn siết CORS trên HTTP API)
- Gemini (hướng dẫn chạy dọn dẹp tài nguyên AWS, chẩn đoán lỗi xóa `vrp-fargat` và xóa phần tài nguyên còn sót trên CloudShell)
- Claude / Gemini (hỗ trợ tạo trang web demo `web/index.html`)

### 2. Prompt đã nhập

| Đầu việc | Công cụ | Nội dung yêu cầu chính |
| :--- | :--- | :--- |
| Siết CORS HTTP API | Claude | Giới hạn `AllowOrigins` về `http://localhost:5500`, bỏ header `authorization`, kiểm thử `OPTIONS` với origin được phép và origin lạ. |
| Tạo trang web demo | Claude / Gemini | Xây dựng `web/index.html` nhập kho, đơn hàng, số xe; gọi `POST /jobs`, poll `GET /jobs/{id}` mỗi 4 giây, hiển thị bản đồ và nút gửi dữ liệu sai để demo. |
| Dọn dẹp tài nguyên AWS | Gemini | Chạy `infra/cleanup.sh`, xử lý lỗi phụ thuộc `vrp-queue` / `vrp-fargat`, kiểm tra và xóa phần tài nguyên tuần 2–4 còn sót. |

### 3. Kết quả AI tạo ra (Tóm tắt)
- CORS: Claude hướng dẫn giới hạn `AllowOrigins` về `http://localhost:5500` và bỏ header `authorization` trên HTTP API `y3oxbzxoxk`.
- Trang web demo: Gợi ý giao diện `web/index.html` cho phép nhập kho, đơn hàng, số xe; gọi `POST /jobs`, poll `GET /jobs/{id}` mỗi 4 giây (dừng khi `SUCCEEDED`, `FAILED` hoặc quá 10 phút), hiển thị bản đồ kết quả và kèm nút gửi dữ liệu sai để kiểm thử validation.
- Dọn dẹp tài nguyên AWS: Gemini hướng dẫn chạy `infra/cleanup.sh` từ `~/CloudProject`; chẩn đoán lỗi `Cannot delete, found existing JobQueue relationship` ở compute environment `vrp-fargat` do `sleep 20` chưa đủ thời gian chờ `vrp-queue` xóa xong; cung cấp lệnh kiểm tra và xóa thủ công các tài nguyên tuần 2–4 còn sót (API Gateway `y3oxbzxoxk`, 3 hàm Lambda `vrp-*`, 4 CloudWatch Log Group) trong khi giữ nguyên các hàm và log group mặc định của Learner Lab; nhắc kiểm tra EventBridge rule.

### 4. Phần sinh viên đã tự điều chỉnh & triển khai thực tế
1. Cập nhật `infra/deploy.sh`, siết CORS HTTP API (`y3oxbzxoxk`) về `http://localhost:5500` và kiểm thử preflight `OPTIONS`, lưu bằng chứng tại `evidence/cors_strict_evidence.txt` (commit `2cda585`).
2. Sửa lại số liệu và đường dẫn báo cáo cho khớp bằng chứng thực tế (`11/11` ca validate, trích 3 commit tuần 2, sửa đường dẫn bằng chứng CORS) — commit `2cda585`, `1e46d22`.
3. Đưa trang demo vào `web/index.html` (commit `75dcc31`); cấu hình endpoint API của dự án, chạy kiểm thử trên `http://localhost:5500` với ca dữ liệu sai (`HTTP 400`) và bộ mẫu TP.HCM (2 xe, 3 đơn — job `002b3e38` đạt `SUCCEEDED` sau 47 giây, `23696` m ≈ `23.70 km`, xuất đủ `input.json`, `result.json`, `map.html`) và quay video demo: https://youtu.be/vezEHJFXiKI.
4. Kiểm tra chi phí trên Cost Explorer trước khi dọn dẹp (`0.02 USD`, `evidence/billing_final.png`, commit `a735614`).
5. Chạy `infra/cleanup.sh` trên CloudShell (tài khoản `695095580252`, region `us-east-1`), xóa sạch ECR `vrp-ortools-solver`, DynamoDB `VRPJobs`, S3 `delivery-route-optimization-grouppt` (gồm các file của job `002b3e38` và các job test cũ) và Batch job definitions; tự chạy lệnh xóa tay `vrp-fargat` (sau khi `vrp-queue` xóa xong), API Gateway `y3oxbzxoxk`, 3 hàm Lambda (`vrp-get-job`, `vrp-submit-job`, `vrp-update-status` — đều trả `StatusCode: 204`) và 4 CloudWatch Log Group (`/aws/batch/job`, `/aws/lambda/vrp-*`); giữ nguyên 5 hàm Lambda và 3 log group mặc định của AWS Learner Lab. Lưu `evidence/cleanup_log.txt`, `evidence/cleanup_verify.txt` (commit `4150a99`). EventBridge rule `vrp-batch-failed-rule` vẫn còn tại lần kiểm tra đầu. Lúc 15:09 ngày 31/12, chạy lệnh do Claude cung cấp để gỡ target `vrp-update-status` và xóa rule; kiểm tra lại trả về `[]` (`evidence/eventbridge_cleanup.txt`, commit `b9f7b77`).