## Đây là một hệ thống gồm 3 thành phần: Frontend, Backend & Database dùng để các bạn luyện tập việc triển khai hệ thống lên AWS sử dụng các công nghệ & kiến thức đã học.

[Hướng dẫn chạy Student App trên Amazon EKS](k8s/README.md)

## Trước khi các bạn bắt đầu, đảm bảo project có thể run bởi docker-compose:
- `docker-compose -f docker-compose.yaml up -d`
- Sau đó truy cập vào `localhost:3000` để xem website. Thử add một vài user, view list users.

## Giải thích về cấu trúc project
### Frontend
- Nodejs project có nhiệm vụ list, add, delete users.
- Dockerfile dùng Node 20 để build React, sau đó đóng gói bản build vào image Nginx Alpine phục vụ ở cổng 3000.
- Container đọc `REACT_APP_API_URL` khi khởi động. Giá trị mặc định là `http://localhost:8080`.
### Backend
- Java Spring boot có nhiệm vụ cung cấp API list, add, delete users.
- Dockerfile dùng Maven để build JAR, sau đó chạy JAR trên Temurin JRE 21 Alpine ở cổng 8080.
- Docker image nhận biến môi trường: `MONGO_URL` là URL của MongoDB. Ví dụ khi chạy docker-compose: `mongodb://linhadmin:thisismypassword@database:27017/dev?authSource=admin&tls=false`.
### Database
- Sử dụng image Mongo:5.0, port 27017.

### Yêu cầu của assignment: Triển khai lên AWS & cấu hình CICD theo 1 trong 2 phương án sau:
### Lưu ý: riêng phần CICD, có thể triển khai mono repo hoặc tách frontend, backend thành 2 repo.

### Phương án 1:
- Frontend: Serverside Rendering trên ECS, ECR.
- Backend: ECS, ECR.
- Database: MongoDB 5.0 chạy trên ECS bằng Task Definition và Service riêng.
- Load Balance: ALB
- CICD sử dụng một trong các giải pháp: Jenkins, GithubAction hoặc CodePipeline.
- Chiến lược deploy cho backend: Rolling update hoặc Blue-Green.
### Phương án 2:
- Frontend: S3 + CloudFront.
- Backend: ECS, ECR.
- Database: MongoDB 5.0 chạy trên ECS bằng Task Definition và Service riêng.
- Load Balance: ALB
- CICD sử dụng một trong các giải pháp: Jenkins, GithubAction hoặc CodePipeline.
- Chiến lược deploy cho backend: Rolling update hoặc Blue-Green.



### Phương án gợi ý cho kiến trúc 1: Frontend & Backend đều triển khai lên ECS, DB: MongoDB chạy trên ECS Service và Task, kết hợp ALB.

### Step thực hiện:
#### 1. Tạo network (VPC, Subnet), Security Group & ECS Cluster, ECR repository cho FE, BE và database.
#### 2. Triển khai MongoDB trên ECS bằng Task Definition và Service
- Sử dụng cùng ECS Cluster với backend; tạo một Task Definition và một Service riêng cho database.
- Chuẩn bị image `mongo:5.0`: pull image, tag và push vào ECR repository `database`, sau đó dùng URI image trên ECR trong Task Definition.
- Tạo Database Task Definition:
    - Launch type: Fargate, hệ điều hành Linux, kiến trúc X86_64, network mode: `awsvpc`; cấu hình ban đầu 1 vCPU và 2 GiB RAM cho bài lab.
    - Container name: `database`, container port: `27017/TCP`.
    - Đặt `MONGO_INITDB_ROOT_USERNAME=linhadmin`; lưu mật khẩu trong SSM Parameter Store dạng `SecureString`, inject vào `MONGO_INITDB_ROOT_PASSWORD` qua trường `secrets` của container. Username/password này được tạo khi MongoDB khởi tạo thư mục dữ liệu trống.
    - Cấu hình Task Execution Role để pull image từ ECR, gửi log lên CloudWatch Logs và đọc parameter dùng làm secret. Tạo log group `/ecs/database` và cấu hình log driver `awslogs`.
- Tạo Database Service tên `database-service`:
    - Chọn Database Task Definition, launch type Fargate, desired tasks: `1`.
    - Đặt task trong private subnet `10.0.3.0/24` hoặc `10.0.4.0/24`, tắt public IP và không gắn ALB/target group cho database.
    - Gắn `database-sg`: chỉ mở inbound TCP `27017` từ security group của backend (`app-sg`) và bastion (`bastion-sg`) nếu cần debug. Cho phép outbound tương ứng từ backend/bastion tới database.
    - Với bài lab MongoDB đơn lẻ, đặt deployment minimum healthy percent `0`, maximum percent `100` để dừng task cũ trước khi chạy task mới; database sẽ gián đoạn khi deploy. Không tăng số task để scale MongoDB nếu chưa cấu hình replica set.
- Cấu hình ECS Service Discovery với AWS Cloud Map:
    - Bật DNS support và DNS hostnames cho VPC; tạo private DNS namespace `student.local` trong cùng VPC.
    - Khi tạo Database Service, bật service discovery, đặt service discovery name `database`, DNS record type `A`.
    - Backend kết nối qua `database.student.local:27017`; không dùng IP task cố định vì IP có thể thay đổi khi ECS thay task. Xem [tài liệu ECS Service Discovery](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-discovery.html).
- Đảm bảo private subnet có kết nối tới ECR, S3, CloudWatch Logs và SSM Parameter Store qua các VPC endpoint tương ứng hoặc NAT Gateway để task pull image, ghi log và lấy secret.
- Từ bastion/EC2 trong cùng VPC có cài `mongosh`, kiểm tra kết nối (nhập mật khẩu khi được hỏi):

```bash
mongosh "mongodb://database.student.local:27017/dev?authSource=admin" --username linhadmin --password
```

> Lưu ý lưu trữ: cấu hình Fargate cơ bản ở trên dùng storage tạm cho `/data/db`, dữ liệu sẽ mất khi task bị thay thế. Đây là cấu hình luyện tập. Nếu cần giữ dữ liệu, phải bổ sung phương án lưu trữ bền vững và backup/restore trước khi sử dụng. Xem [tài liệu Fargate ephemeral storage](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-task-storage.html).

#### 3. Tạo sẵn một Application Load Balancer
- Tạo Application Load Balancer, listener port 80 (hoặc 443 nếu có SSL).
- Tạo 2 target group: 
- frontend-tg: Type IP, port 3000, Healthcheck default. 
- backend-tg: Type IP, port 8080, Healthcheck: /api/students overwrite health checkport 8080
- Cấu hình trên Application Load Balancer để rule /api/* trỏ vào backend-tg, còn lại default trỏ vào frontend-tg

#### 4. ⁠Triển khai Backend
- Build Dockerimage và push lên ECR. 
- Tạo Backend Task Definition; lưu toàn bộ chuỗi kết nối `MONGO_URL` trong SSM Parameter Store dạng `SecureString` và inject qua trường `secrets` của container. Task Execution Role của backend cần quyền đọc parameter này. Dùng cùng username/password đã cấu hình cho MongoDB ở bước 2; URL-encode username/password nếu chứa ký tự đặc biệt.
<span style="color:red"> LƯU Ý phải có /dev ở cuối:  </span>
- Ví dụ: ```mongodb://linhadmin:<url-encoded-password>@database.student.local:27017/dev?authSource=admin&tls=false```
- Tạo Backend Service, chọn backend-target-group, listener tương ứng.
- Test API vd GET ```<alb-domain>:80/api/students```, kết quả trả về danh sách students theo dạng Json là OK.

#### 5. Triển khai Frontend
- Build Frontend tạo ra Docker image, push lên ECR.

- Tạo Frontend Task definition, lưu ý overwrite `REACT_APP_API_URL` để frontend nhận diện được backend API theo cấu trúc: ```<alb-domain>:80```
- Ví dụ: ```http://linh-test-alb-581342174.ap-southeast-1.elb.amazonaws.com:80```

- Tạo Frontend Service, chọn frontend-target-group, listener tương ứng.

#### 6. Test kết nối tới ALB & truy cập ứng dụng, thử add/delete user
- URL sample: ```http://linh-test-alb-581342174.ap-southeast-1.elb.amazonaws.com:80```
#### 7. Optional: Cấu hình CICD cho repo (monorepo hoặc tách thành 2 repo FE, BE) sử dụng kiến thức đã học.
- Các bạn có thể sử dụng Jenkins hoặc CodePipeline để cấu hình CICD cho frontend & backend repository.
- Với mỗi repository, cấu hình 2 pipeline sau:
  + Pipeline 1: Tự động build & deploy mỗi khi code được merge/push lên nhánh develop.
  + Pipeline 2: Manual build & deploy với branch/tag được chỉ định.
- Do hạn chế về số lượng resource, cả 2 pipeline sẽ cùng deploy lên một target environment. Trong thực tế dự án, 2 pipeline sẽ deploy lên 2 target environment khác nhau.

### Phương án gợi ý cho kiến trúc 2: Frontend: S3 + CloudFront, Backend: ECS, DB: MongoDB chạy trên ECS Service và Task, kết hợp ALB.
#### 1. Tạo network (VPC, Subnet), Security Group & ECS Cluster, ECR repository cho BE và database.
#### 2. Triển khai MongoDB trên ECS bằng Task Definition và Service
- Sử dụng cùng ECS Cluster với backend; tạo một Task Definition và một Service riêng cho database.
- Chuẩn bị image `mongo:5.0`: pull image, tag và push vào ECR repository `database`, sau đó dùng URI image trên ECR trong Task Definition.
- Tạo Database Task Definition:
    - Launch type: Fargate, hệ điều hành Linux, kiến trúc X86_64, network mode: `awsvpc`; cấu hình ban đầu 1 vCPU và 2 GiB RAM cho bài lab.
    - Container name: `database`, container port: `27017/TCP`.
    - Đặt `MONGO_INITDB_ROOT_USERNAME=linhadmin`; lưu mật khẩu trong SSM Parameter Store dạng `SecureString`, inject vào `MONGO_INITDB_ROOT_PASSWORD` qua trường `secrets` của container. Username/password này được tạo khi MongoDB khởi tạo thư mục dữ liệu trống.
    - Cấu hình Task Execution Role để pull image từ ECR, gửi log lên CloudWatch Logs và đọc parameter dùng làm secret. Tạo log group `/ecs/database` và cấu hình log driver `awslogs`.
- Tạo Database Service tên `database-service`:
    - Chọn Database Task Definition, launch type Fargate, desired tasks: `1`.
    - Đặt task trong private subnet `10.0.3.0/24` hoặc `10.0.4.0/24`, tắt public IP và không gắn ALB/target group cho database.
    - Gắn `database-sg`: chỉ mở inbound TCP `27017` từ security group của backend (`app-sg`) và bastion (`bastion-sg`) nếu cần debug. Cho phép outbound tương ứng từ backend/bastion tới database.
    - Với bài lab MongoDB đơn lẻ, đặt deployment minimum healthy percent `0`, maximum percent `100` để dừng task cũ trước khi chạy task mới; database sẽ gián đoạn khi deploy. Không tăng số task để scale MongoDB nếu chưa cấu hình replica set.
- Cấu hình ECS Service Discovery với AWS Cloud Map:
    - Bật DNS support và DNS hostnames cho VPC; tạo private DNS namespace `student.local` trong cùng VPC.
    - Khi tạo Database Service, bật service discovery, đặt service discovery name `database`, DNS record type `A`.
    - Backend kết nối qua `database.student.local:27017`; không dùng IP task cố định vì IP có thể thay đổi khi ECS thay task. Xem [tài liệu ECS Service Discovery](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/service-discovery.html).
- Đảm bảo private subnet có kết nối tới ECR, S3, CloudWatch Logs và SSM Parameter Store qua các VPC endpoint tương ứng hoặc NAT Gateway để task pull image, ghi log và lấy secret.
- Từ bastion/EC2 trong cùng VPC có cài `mongosh`, kiểm tra kết nối (nhập mật khẩu khi được hỏi):

```bash
mongosh "mongodb://database.student.local:27017/dev?authSource=admin" --username linhadmin --password
```

> Lưu ý lưu trữ: cấu hình Fargate cơ bản ở trên dùng storage tạm cho `/data/db`, dữ liệu sẽ mất khi task bị thay thế. Đây là cấu hình luyện tập. Nếu cần giữ dữ liệu, phải bổ sung phương án lưu trữ bền vững và backup/restore trước khi sử dụng. Xem [tài liệu Fargate ephemeral storage](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-task-storage.html).

#### 3. Tạo một Application Load Balancer
- Tạo Application Load Balancer, listener port 80 (hoặc 443 nếu có SSL).
- Tạo 1 target group: 
    - backend-tg: Type IP, port 8080, Healthcheck: /api/students overwrite health checkport 8080
- Cấu hình trên Application Load Balancer để rule /api/* trỏ vào backend-tg

#### 4. ⁠Triển khai Backend
- Build Dockerimage và push lên ECR. 
- Tạo Backend Task Definition; lưu toàn bộ chuỗi kết nối `MONGO_URL` trong SSM Parameter Store dạng `SecureString` và inject qua trường `secrets` của container. Task Execution Role của backend cần quyền đọc parameter này. Dùng cùng username/password đã cấu hình cho MongoDB ở bước 2; URL-encode username/password nếu chứa ký tự đặc biệt.
- Ví dụ: ```mongodb://linhadmin:<url-encoded-password>@database.student.local:27017/dev?authSource=admin&tls=false```
- Tạo Backend Service, chọn backend-target-group, listener tương ứng.
- Test API vd GET ```<alb-domain>:80/api/students```, kết quả trả về danh sách students theo dạng Json là OK.

#### 5. Triển khai Frontend
- Tạo một S3 bucket, enable Static web hosting, setting các bucket policy cần thiết để có thể truy cập.
- Upload một file index.html bất kỳ, test việc truy cập website.
- Tạo một CloudFront distribution, add S3 bucket ở trên làm origin, test việc truy cập.
- trong thư mục `react-student-management` build frontend web.
    - Chỉnh sửa file `.env`, modify `REACT_APP_API_URL` sửa thành URL của ALB theo cấu trúc: ```<alb-domain>:80/api```
    - Ví dụ: ```http://linh-test-alb-581342174.ap-southeast-1.elb.amazonaws.com:80```
    - Build thành static file sd lệnh `npm run build`
    - Upload toàn bộ static output lên s3 bucket
    - Test việc truy cập website, debug F12 trên Browser nếu cần thiết.

#### 6. Test kết nối tới Frontend Web & truy cập ứng dụng, thử add/delete user
- URL sample: ```https://xxxx.cloudfront.net```

#### 7. Optional: Cấu hình CICD cho repo (monorepo hoặc tách thành 2 repo FE, BE) sử dụng kiến thức đã học.
- Các bạn có thể sử dụng Jenkins hoặc CodePipeline để cấu hình CICD cho frontend & backend repository.
- Với mỗi repository, cấu hình 2 pipeline sau:
  + Pipeline 1: Tự động build & deploy mỗi khi code được merge/push lên nhánh develop.
  + Pipeline 2: Manual build & deploy với branch/tag được chỉ định.
- Do hạn chế về số lượng resource, cả 2 pipeline sẽ cùng deploy lên một target environment. Trong thực tế dự án, 2 pipeline sẽ deploy lên 2 target environment khác nhau.


## Chúc các bạn deploy thành công!

