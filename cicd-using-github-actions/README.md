# CI/CD sử dụng GitHub Actions

Chuyển hai job trong [`cicd-using-jenkins`](../cicd-using-jenkins/) sang GitHub Actions, dùng trực tiếp monorepo hiện tại:

| Jenkins | GitHub Actions | Docker build context | ECS Service |
| --- | --- | --- | --- |
| `frontend-job.groovy` | [deploy-frontend.yml](../.github/workflows/deploy-frontend.yml) | `react-student-management/` | `final-assignment-fe` |
| `backend-job.groovy` | [deploy-backend.yml](../.github/workflows/deploy-backend.yml) | `spring-boot-student-app-api/` | `final-assignment-be` |

Mỗi workflow: checkout → build Docker image → đăng nhập/push ECR → đăng ký Task Definition revision mới → rolling deploy ECS Service → chờ service ổn định và xác nhận revision mới hoàn tất. Các bước compile/test do Dockerfile hiện tại quyết định; backend chạy `mvn clean install`, frontend chạy `npm install`, chưa có bước test frontend riêng.

## 1. Chuẩn bị AWS

- Triển khai hạ tầng theo [`terraform/`](../terraform/) và kiểm tra ứng dụng hoạt động trước khi bật pipeline.
- Có sẵn ECR repositories `devops-final-assignment-frontend`, `devops-final-assignment-backend`, cùng AWS account/region với ECS.
- Có cluster `final-assignment-ecs-cluster`, hai service ở bảng trên, sử dụng deployment controller `ECS` (rolling update).
- Task family frontend là `frontend-task-definition`, container `nodejs-container`; backend là `backend-task-definition`, container `java-container`. Nếu hạ tầng khác, sửa `TASK_FAMILY` và `CONTAINER_NAME` trong workflow tương ứng.
- Task Execution Role hiện tại phải có quyền pull ECR, ghi log và đọc secret mà ứng dụng sử dụng. Workflow giữ nguyên `REACT_APP_API_URL`, `MONGO_URL`, roles, network và các container khác trong Task Definition đang được service sử dụng.

## 2. Cấu hình OIDC và IAM Role

Workflow dùng OIDC để lấy AWS credentials tạm thời, theo [hướng dẫn GitHub](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws).

Trong IAM, tạo OpenID Connect identity provider nếu chưa có:

- Provider URL: `https://token.actions.githubusercontent.com`
- Audience: `sts.amazonaws.com`

Tạo IAM Role dành cho GitHub Actions với trust policy sau. Thay `<AWS_ACCOUNT_ID>`, `<GITHUB_OWNER>`, `<GITHUB_OWNER_ID>`, `<GITHUB_REPOSITORY>` và `<GITHUB_REPOSITORY_ID>` bằng giá trị thực tế:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {
      "Federated": "arn:aws:iam::<AWS_ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
    },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
        "token.actions.githubusercontent.com:sub": "repo:<GITHUB_OWNER>@<OWNER-ID>/<GITHUB_REPOSITORY>@<REPO-ID>:environment:development"
      }
    }
  }]
}
```

Gắn permissions policy sau cho role. Thay `<AWS_ACCOUNT_ID>` và `<AWS_REGION>`; điều chỉnh tên tài nguyên nếu đã đổi mặc định:

| Nhu cầu | Policy |
|---|---|
| ECR toàn quyền | `AmazonEC2ContainerRegistryFullAccess` |
| ECS toàn quyền | `AmazonECS_FullAccess` |

Vào IAM → Roles → github-actions-deploy → Permissions → Add permissions → Attach policies, tìm và chọn hai policy trên.

Với iam:PassRole, thêm inline policy để cho phép GitHub truyền hai role hiện có vào ECS Task Definition:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": [
        "arn:aws:iam::<AWS_ACCOUNT_ID>:role/final-assignment-task-execution-role",
        "arn:aws:iam::<AWS_ACCOUNT_ID>:role/final-assignment-task-role"
      ],
      "Condition": {
        "StringEquals": {
          "iam:PassedToService": "ecs-tasks.amazonaws.com"
        }
      }
    }
  ]
}
```

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "ecr:GetAuthorizationToken",
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"
      ],
      "Resource": [
        "arn:aws:ecr:<AWS_REGION>:<AWS_ACCOUNT_ID>:repository/devops-final-assignment-frontend",
        "arn:aws:ecr:<AWS_REGION>:<AWS_ACCOUNT_ID>:repository/devops-final-assignment-backend"
      ]
    },
    {
      "Effect": "Allow",
      "Action": ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition"],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": ["ecs:DescribeServices", "ecs:UpdateService"],
      "Resource": [
        "arn:aws:ecs:<AWS_REGION>:<AWS_ACCOUNT_ID>:service/final-assignment-ecs-cluster/final-assignment-fe",
        "arn:aws:ecs:<AWS_REGION>:<AWS_ACCOUNT_ID>:service/final-assignment-ecs-cluster/final-assignment-be"
      ]
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": [
        "arn:aws:iam::<AWS_ACCOUNT_ID>:role/final-assignment-task-execution-role",
        "arn:aws:iam::<AWS_ACCOUNT_ID>:role/final-assignment-task-role"
      ],
      "Condition": {
        "StringEquals": {"iam:PassedToService": "ecs-tasks.amazonaws.com"}
      }
    }
  ]
}
```

## 3. Cấu hình GitHub

Tạo Environment tên **`development`** trong **Settings → Environments**. Cấu hình deployment branches/tags phù hợp với các ref được phép deploy. Trust policy phía trên dùng environment subject, nên giới hạn branch/tag thực hiện tại GitHub Environment này; có thể thêm required reviewers nếu cần.

Trong **Settings → Secrets and variables → Actions → Variables**, tạo:

| Variable | Bắt buộc | Mặc định / ví dụ |
| --- | --- | --- |
| `AWS_ROLE_ARN` | Có | `arn:aws:iam::<AWS_ACCOUNT_ID>:role/github-actions-deploy` |
| `AWS_REGION` | Không | `ap-southeast-1` |
| `ECS_CLUSTER` | Không | `final-assignment-ecs-cluster` |
| `FRONTEND_ECR_REPOSITORY` | Không | `devops-final-assignment-frontend` |
| `BACKEND_ECR_REPOSITORY` | Không | `devops-final-assignment-backend` |
| `FRONTEND_ECS_SERVICE` | Không | `final-assignment-fe` |
| `BACKEND_ECS_SERVICE` | Không | `final-assignment-be` |

Hai workflow OIDC chỉ cần `AWS_ROLE_ARN` để xác thực với AWS. ECR registry được xác định từ AWS account mà role đang assume.

## 4. Chạy pipeline

**Tự động:** push/merge vào `master`; chỉ workflow có source thay đổi được chạy. Thay đổi `deploy.sh` chạy cả hai. Sửa `on.push.branches` nếu dùng nhánh khác.

**Thủ công:** đưa các workflow lên default branch để GitHub hiển thị nút chạy. Vào **Actions → Deploy frontend/backend to ECS → Run workflow**. Chọn workflow branch, nhập `ref` là branch, tag hoặc commit SHA cần build, ví dụ `develop`, `v1.0.0`; để trống sẽ build commit của workflow ref đã chọn. Ref source cần chứa cả source và `cicd-using-github-actions/deploy.sh`. Environment kiểm soát ref chạy workflow; input `ref` chỉ nên trỏ tới code đáng tin cậy vì Dockerfile sẽ được thực thi.

Hai chế độ cùng deploy vào `development`. Concurrency theo từng service tránh hai lần deploy đồng thời; GitHub có thể thay run đang chờ bằng run mới hơn. Image dùng tag `<commit-sha>-<run-id>-<run-attempt>` để mỗi lần chạy trỏ đến image riêng, thay cho `latest` trong Jenkins.

Kiểm tra log Actions, ECS deployments và truy cập ALB để thử thêm/xóa student. Nếu waiter hết thời gian hoặc service rollback về revision cũ, workflow thất bại; xem ECS service events và CloudWatch Logs để tìm lỗi health check, pull image hoặc cấu hình ứng dụng. Workflow không tự rollback; ECS circuit breaker/rollback tùy cấu hình service hiện có.

Nếu tách thành hai repository như hướng dẫn Jenkins: copy workflow tương ứng vào `.github/workflows/` và `deploy.sh` vào `cicd-using-github-actions/` của từng repo; sửa `working-directory` thành `.` và path filter thành đường dẫn source thực tế. Cấu hình Environment, variables và OIDC trust riêng cho mỗi repository.

## 5. Deploy thủ công bằng AWS access key

Hai workflow dùng access key triển khai vào environment `development` và dùng chung concurrency group với workflow OIDC của từng ECS service. Khi push lên `master`, các workflow OIDC tiếp tục chạy theo bộ lọc đường dẫn hiện có.

1. Tạo access key cho IAM user dành riêng cho việc deploy. Gắn cho user policy giới hạn quyền ECR, ECS và `iam:PassRole` ở mục 2. Access key phải thuộc tài khoản AWS chứa các ECR repository và ECS service đích.
2. Vào **Settings → Environments → development → Environment secrets** và thêm `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`.
3. Khi workflow có trên default branch, vào **Actions**, chọn [Deploy frontend to ECS (Access Key)](../.github/workflows/deploy-frontend-access-key.yml) hoặc [Deploy backend to ECS (Access Key)](../.github/workflows/deploy-backend-access-key.yml), rồi chọn **Run workflow**. Có thể để trống `ref` để dùng commit của nhánh đã chọn. Nếu nhập `ref`, hãy chọn mã nguồn đáng tin cậy có chứa script deploy.

## 6. Build và push image lên ECR

Khi workflow có trên default branch, vào **Actions → Build and push images to ECR → Run workflow**. [Tệp workflow](../.github/workflows/build-push-ecr.yml)

- Workflow build cả frontend và backend cho `linux/amd64`. Để trống `ref` để build commit của nhánh đã chọn, hoặc chọn branch, tag hay commit SHA đáng tin cậy.
- Workflow dùng `AWS_ACCESS_KEY_ID` và `AWS_SECRET_ACCESS_KEY` của environment `development` ở mục 5. IAM user cần các quyền ECR trong policy ở mục 2.
- Hai ECR repository phải có sẵn trong tài khoản AWS của access key và region `AWS_REGION`. Tên repository lấy từ `FRONTEND_ECR_REPOSITORY` và `BACKEND_ECR_REPOSITORY`, với giá trị mặc định ở mục 3.
- Mỗi image được push với cả tag `latest` và tag `<commit-sha>-<run-id>-<run-attempt>`. Cả hai URI xuất hiện trong **Summary**. Các lượt chạy được xếp hàng để tránh cập nhật `latest` đồng thời.
- Để cập nhật `latest` ở những lần push tiếp theo, hai ECR repository cần cho phép ghi đè tag này. [Cấu hình tag mutability trong Amazon ECR](https://docs.aws.amazon.com/AmazonECR/latest/userguide/image-tag-mutability.html)
