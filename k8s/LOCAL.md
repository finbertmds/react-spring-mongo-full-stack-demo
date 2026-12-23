# Chạy Student App trên Kubernetes local

Dùng **kind** để tạo một cluster Kubernetes trên Docker Desktop. Hai image ứng dụng được build từ repo và nạp trực tiếp vào node. Trình duyệt truy cập frontend và API qua hai phiên `kubectl port-forward`.

## 1. Tạo cluster

Mở Docker Desktop ở chế độ Linux containers, cài `kubectl` và `kind`, rồi chạy PowerShell từ thư mục gốc của repo. Nếu Docker Compose đang chiếm cổng `3000` hoặc `8080`, dùng `docker compose stop` tại thư mục này để dừng phiên Compose. [Cài đặt và sử dụng kind trên Windows](https://kind.sigs.k8s.io/docs/user/quick-start/)

```powershell
docker info --format '{{.OSType}}'
kind create cluster --name student-local
kubectl --context kind-student-local get nodes,storageclass
kubectl --context kind-student-local create namespace student-app
```

Kiểm tra kết quả có node `Ready` và một StorageClass mặc định để cấp volume cho MongoDB.

## 2. Build và nạp image

```powershell
docker build -t student-app-api:local ./spring-boot-student-app-api
docker build -t student-app-client:local ./react-student-management
kind load docker-image student-app-api:local student-app-client:local --name student-local
```

Tag `:local` dùng chính sách pull mặc định `IfNotPresent`, nên Pod sẽ dùng image đã nạp vào node. Nếu dựng lại image với cùng tag, nạp lại image rồi chạy `kubectl --context kind-student-local -n student-app rollout restart deployment/student-app-api deployment/student-app-client`. [Nạp image vào kind](https://kind.sigs.k8s.io/docs/user/quick-start/#loading-an-image-into-your-cluster)

## 3. Triển khai MongoDB, API và frontend

MongoDB chạy với image `mongo:5.0` như Docker Compose và dùng PVC của repo. API kết nối tới Service `mongo` qua DNS nội bộ Kubernetes. React gọi `localhost:8080` từ trình duyệt trên máy của bạn.

```powershell
kubectl --context kind-student-local -n student-app apply -f ./k8s/mongo-persistent-volume-claim.yaml
kubectl --context kind-student-local set image --local -f ./k8s/mongo-deployment.yaml mongo=mongo:5.0 -o yaml |
    kubectl --context kind-student-local -n student-app apply -f -
kubectl --context kind-student-local -n student-app expose deployment mongo --port=27017

kubectl --context kind-student-local create deployment student-app-api --image=student-app-api:local --port=8080 --dry-run=client -o yaml |
    kubectl --context kind-student-local set env --local -f - MONGO_URL=mongodb://mongo:27017/dev -o yaml |
    kubectl --context kind-student-local -n student-app apply -f -
kubectl --context kind-student-local -n student-app apply -f ./k8s/student-app-api-service.yaml

kubectl --context kind-student-local create deployment student-app-client --image=student-app-client:local --port=3000 --dry-run=client -o yaml |
    kubectl --context kind-student-local set env --local -f - REACT_APP_API_URL=http://localhost:8080 -o yaml |
    kubectl --context kind-student-local -n student-app apply -f -

kubectl --context kind-student-local -n student-app get pods,pvc,svc
```

Đợi ba Pod báo `1/1 Running` và `mongo-pvc` chuyển sang `Bound`. Các lệnh trên chọn từng tài nguyên cho local. `kubectl apply -k ./k8s` sử dụng cấu hình dành cho EKS.

## 4. Mở ứng dụng và kiểm tra

Mở hai cửa sổ PowerShell, chạy một lệnh trong mỗi cửa sổ và giữ cả hai phiên mở. [Tài liệu kubectl port-forward](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_port-forward/)

```powershell
kubectl --context kind-student-local -n student-app port-forward svc/student-app-api 8080:8080
```

```powershell
kubectl --context kind-student-local -n student-app port-forward deploy/student-app-client 3000:3000
```

Mở [trang Student App](http://localhost:3000). Kiểm tra API bằng `curl.exe -i http://localhost:8080/api/students`. API trả `204 No Content` khi danh sách rỗng. Thêm một sinh viên trên giao diện rồi tải lại trang để kiểm tra dữ liệu được lưu và đọc lại.

Nếu thời gian chờ kéo dài, dùng `kubectl --context kind-student-local -n student-app get events --sort-by=.lastTimestamp`. Kiểm tra StorageClass nếu PVC vẫn `Pending`, và kiểm tra bước `kind load docker-image` nếu Pod báo `ImagePullBackOff`.

## 5. Dọn cluster local

Nhấn `Ctrl+C` ở hai cửa sổ port-forward. Xóa cluster khi đã dùng xong, vì lệnh này cũng xóa volume MongoDB của bài lab.

```powershell
kind delete cluster --name student-local
```

Sau khi kiểm tra local, làm theo [hướng dẫn triển khai Amazon EKS](README.md) để đưa hai image lên ECR và dùng ALB cùng EBS trên AWS.
