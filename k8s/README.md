# Chạy Student App trên Amazon EKS

Bài lab triển khai React, Spring Boot và MongoDB trên một cluster **EKS Auto Mode**. Hai image ứng dụng được build từ mã nguồn và lưu trên Amazon ECR. Application Load Balancer (ALB) đưa `/` tới React và `/api` tới Spring Boot, giữ nguyên đường dẫn khi chuyển request. MongoDB dùng Service nội bộ `mongo:27017` và lưu dữ liệu trên EBS `gp3`.

ALB của bài lab dùng HTTP và chỉ cho phép IP được khai báo ở bước 4. Dùng dữ liệu thử nghiệm vì ứng dụng và MongoDB trong cấu hình này chưa bật xác thực. EKS, EC2, NAT Gateway, ALB, EBS và ECR có thể phát sinh chi phí.

## 1. Chuẩn bị

Chạy các lệnh bằng **PowerShell** từ thư mục gốc của repo. Cần AWS CLI v2 đã đăng nhập, `eksctl` có hỗ trợ Auto Mode, `kubectl` tương thích với phiên bản Kubernetes của cluster và Docker đang chạy ở chế độ Linux containers. Tài khoản hoặc role cần quyền tạo tài nguyên EKS, CloudFormation, VPC, IAM và ECR. [Thiết lập công cụ cho EKS](https://docs.aws.amazon.com/eks/latest/userguide/setting-up.html)

```powershell
$Region = 'ap-southeast-1'
$Cluster = 'student-eks-lab'
$Namespace = 'student-app'
$ApiRepo = 'devops-final-assignment-backend'
$ClientRepo = 'devops-final-assignment-frontend'
$ImageTag = Get-Date -Format 'yyyyMMdd-HHmmss'
$ApiTag = $ImageTag
$ClientTag = $ImageTag

$Account = aws sts get-caller-identity --query Account --output text
if ($LASTEXITCODE -ne 0) { throw 'Kiểm tra thông tin đăng nhập AWS.' }
$Registry = "$Account.dkr.ecr.$Region.amazonaws.com"
$ApiImage = "${Registry}/${ApiRepo}:${ApiTag}"
$ClientImage = "${Registry}/${ClientRepo}:${ClientTag}"
```

## 2. Tạo cluster EKS Auto Mode

`eksctl` tạo VPC, các node pool mặc định và cấu hình truy cập. Auto Mode có thể chưa tạo node khi cluster chưa có workload cần chạy. [Tạo EKS Auto Mode bằng eksctl](https://docs.aws.amazon.com/eks/latest/userguide/automode-get-started-eksctl.html)

```powershell
eksctl create cluster --name $Cluster --region $Region --enable-auto-mode
aws eks update-kubeconfig --name $Cluster --region $Region --alias $Cluster
kubectl --context $Cluster get nodepools
```

## 3. Build và push image lên ECR

Nếu hai image đã có trong ECR, đặt `$ApiTag` và `$ClientTag` ở bước 1 theo tag đã push, rồi chuyển thẳng đến bước 4 nếu cluster đã sẵn sàng. Nếu cần build, chỉ chạy `create-repository` cho repository chưa tồn tại. Các manifest EKS chọn node `amd64`, tương ứng với `--platform linux/amd64`. [Hướng dẫn push image lên Amazon ECR](https://docs.aws.amazon.com/AmazonECR/latest/userguide/docker-push-ecr-image.html)

```powershell
aws ecr create-repository --repository-name $ApiRepo --region $Region
aws ecr create-repository --repository-name $ClientRepo --region $Region
aws ecr get-login-password --region $Region |
    docker login --username AWS --password-stdin $Registry

docker buildx build --platform linux/amd64 --tag $ApiImage --push ./spring-boot-student-app-api
docker buildx build --platform linux/amd64 --tag $ClientImage --push ./react-student-management
```

## 4. Triển khai MongoDB, API và frontend

Nhập IPv4 public của mạng sẽ mở ứng dụng trong trình duyệt. Lệnh bên dưới dùng CIDR `/32` để giới hạn truy cập vào ALB. Kustomize dựng workload từ các manifest hiện có, đặt frontend ở cổng `3000` và cấu hình `REACT_APP_API_URL=/` để trình duyệt gọi API qua cùng địa chỉ ALB. [Cấu hình ALB trên EKS Auto Mode](https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-alb.html)

```powershell
$PublicIPv4 = Read-Host 'Nhập IPv4 public của máy truy cập ALB (không kèm /32)'
$ParsedIP = $null
if (-not [System.Net.IPAddress]::TryParse($PublicIPv4, [ref]$ParsedIP) -or
    $ParsedIP.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
    throw 'Cần nhập một địa chỉ IPv4 hợp lệ.'
}

$AlbClass = (Get-Content -Raw ./k8s/eks/alb.yaml).Replace('203.0.113.10/32', "$ParsedIP/32")
$AlbClass | kubectl --context $Cluster apply -f -
if ($LASTEXITCODE -ne 0) { throw 'Tạo cấu hình ALB thất bại.' }

$Manifest = kubectl kustomize ./k8s
if ($LASTEXITCODE -ne 0) { throw 'Render manifest Kustomize thất bại.' }
$Manifest = ($Manifest -join "`n").Replace("ecr-registry.invalid/${ApiRepo}:replace-me", $ApiImage)
$Manifest = $Manifest.Replace("ecr-registry.invalid/${ClientRepo}:replace-me", $ClientImage)
if ($Manifest.Contains('ecr-registry.invalid/')) { throw 'Còn URI image ECR mẫu trong manifest.' }
$Manifest | kubectl --context $Cluster apply -f -
```

`mongo-pvc` yêu cầu `1Gi` trên EBS `gp3`. PVC có thể ở trạng thái `Pending` trong lúc Auto Mode chuẩn bị node cho Pod MongoDB vì StorageClass dùng `WaitForFirstConsumer`. [StorageClass cho EKS Auto Mode](https://docs.aws.amazon.com/eks/latest/userguide/create-storage-class.html)

Thư mục `k8s/` cũng chứa Ingress `v1beta1` cũ và một định nghĩa MongoDB Deployment trùng. Dùng lệnh Kustomize ở trên để chọn đúng tài nguyên cho bài lab.

## 5. Kiểm tra ứng dụng

```powershell
kubectl --context $Cluster -n $Namespace rollout status deploy/mongo --timeout=10m
kubectl --context $Cluster -n $Namespace rollout status deploy/student-app-api --timeout=10m
kubectl --context $Cluster -n $Namespace rollout status deploy/student-app-client --timeout=10m
kubectl --context $Cluster -n $Namespace get pods,svc,pvc,ingress
```

Khi `mongo-pvc` là `Bound` và Ingress có `ADDRESS`, lấy DNS của ALB rồi thử truy cập. Có thể cần đợi thêm để ALB nhận target khỏe.

```powershell
$AlbDns = kubectl --context $Cluster -n $Namespace get ingress student-app-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
curl.exe -i "http://$AlbDns/api/students"
Start-Process "http://$AlbDns/"
```

API trả `204 No Content` khi danh sách rỗng. Thêm một sinh viên trên giao diện, tải lại trang và gọi lại API để kiểm tra phản hồi `200 OK` có dữ liệu. Sau đó có thể xóa bản ghi thử.

| Hiện tượng | Cách kiểm tra |
| --- | --- |
| Pod báo `ImagePullBackOff` | Dùng `kubectl describe pod` để kiểm tra tên image, tag và quyền pull ECR của IAM node role. |
| `mongo-pvc` vẫn `Pending` | Dùng `kubectl describe pvc mongo-pvc` và kiểm tra events của Pod MongoDB để xem lỗi lập lịch hoặc cấp EBS. |
| Ingress chưa có `ADDRESS` | Dùng `kubectl describe ingress student-app-ingress` để kiểm tra events, IngressClass và subnet. |
| ALB timeout hoặc trả lỗi `5xx` | Kiểm tra IPv4 public có khớp CIDR, trạng thái target và log của hai Deployment. Health check của API gọi `/actuator/health`. |

Chạy các lệnh chẩn đoán với `--context $Cluster -n $Namespace` để chọn đúng cluster và namespace.

## 6. Dọn tài nguyên

Xóa Ingress trước, rồi kiểm tra trong EC2 → Load Balancers tại đúng region cho đến khi ALB của bài lab đã biến mất. Thao tác xóa namespace bên dưới cũng xóa dữ liệu MongoDB vì EBS dùng chính sách `Delete`. Sao lưu trước nếu cần giữ dữ liệu. [Xóa cluster EKS và tài nguyên liên quan](https://docs.aws.amazon.com/eks/latest/userguide/delete-cluster.html)

```powershell
kubectl --context $Cluster -n $Namespace delete ingress student-app-ingress --ignore-not-found
```

Sau khi ALB đã biến mất, xóa các tài nguyên Kubernetes và cluster.

```powershell
kubectl --context $Cluster delete namespace $Namespace --ignore-not-found
kubectl --context $Cluster delete -f ./k8s/eks/alb.yaml --ignore-not-found
kubectl --context $Cluster delete storageclass student-app-gp3 --ignore-not-found
eksctl delete cluster --name $Cluster --region $Region --wait
```

### Xóa repository ECR

Nếu đã tạo hai repository riêng cho bài lab và không còn dùng chúng, chạy các lệnh sau với đúng tài khoản AWS và `$Region` ở bước 1. `--force` xóa repository cùng toàn bộ image và tag bên trong. [Tài liệu AWS CLI về xóa repository ECR](https://docs.aws.amazon.com/cli/latest/reference/ecr/delete-repository.html)

```powershell
aws ecr delete-repository --repository-name devops-final-assignment-frontend --region $Region --force
aws ecr delete-repository --repository-name devops-final-assignment-backend --region $Region --force
```

### Kiểm tra tài nguyên còn lại

Chạy các lệnh chỉ đọc bên dưới sau khi dọn. Dùng lại `$Region`, `$Cluster`, `$ClientRepo` và `$ApiRepo` ở bước 1. Đối chiếu `Account` từ lệnh đầu tiên với tài khoản AWS đã dùng để triển khai.

```powershell
aws sts get-caller-identity --query Account --output text

# EKS theo tên cluster
aws eks list-clusters --region $Region --query "clusters[?@=='${Cluster}']" --output json

# ALB theo tag của cluster EKS Auto Mode
aws resourcegroupstaggingapi get-resources --region $Region `
    --tag-filters "Key=eks:eks-cluster-name,Values=${Cluster}" `
    --resource-type-filters elasticloadbalancing:loadbalancer `
    --query "ResourceTagMappingList[?contains(ResourceARN, ':loadbalancer/app/')].ResourceARN" --output json

# EBS theo tag của cluster EKS Auto Mode
aws ec2 describe-volumes --region $Region --filters "Name=tag:eks:eks-cluster-name,Values=${Cluster}" `
    --query 'Volumes[].{Id:VolumeId,State:State,SizeGiB:Size}' --output json

# ECR theo tên repository frontend và backend
aws ecr describe-repositories --region $Region `
    --query "repositories[?repositoryName=='${ClientRepo}' || repositoryName=='${ApiRepo}'].repositoryUri" --output json
```

Kết quả `[]` nghĩa là truy vấn chạy thành công và không tìm thấy tài nguyên khớp. Nếu vẫn có kết quả, tài nguyên đó còn tồn tại hoặc đang được AWS dọn. Với EBS, trạng thái `available` nghĩa là volume còn tồn tại dù đã tách khỏi node. Nếu gặp `AccessDenied`, kiểm tra quyền đọc rồi chạy lại. [Truy vấn tài nguyên theo tag](https://docs.aws.amazon.com/cli/latest/reference/resourcegroupstaggingapi/get-resources.html) · [Kiểm tra EBS volume](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-volumes.html)

Hai truy vấn ALB và EBS dựa vào tag `eks:eks-cluster-name`. Nếu tag đã bị đổi hoặc gỡ, đối chiếu trực tiếp bằng DNS hoặc ARN của ALB và ID `vol-...` của EBS. [Tag ALB của EKS Auto Mode](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonEKSLoadBalancingPolicy.html) · [Tag EBS của EKS Auto Mode](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonEKSBlockStoragePolicyV2.html)
