region = "ap-southeast-2"
availability_zones = [ "ap-southeast-2a", "ap-southeast-2c" ]
cidr_block = "10.0.0.0/16"
public_subnet_ips = [ "10.0.1.0/24", "10.0.2.0/24" ]
private_subnet_ips = [ "10.0.10.0/24", "10.0.20.0/24" ]
frontend_ecr_repo_url = "488834261006.dkr.ecr.ap-southeast-1.amazonaws.com/devops-final-assignment-frontend:latest"
backend_ecr_repo_url = "488834261006.dkr.ecr.ap-southeast-1.amazonaws.com/devops-final-assignment-backend:latest"
db_username="udemy_admin"

