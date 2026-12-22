#!/usr/bin/env bash
set -euo pipefail

: "${AWS_REGION:?AWS_REGION is required}"
: "${ECS_CLUSTER:?ECS_CLUSTER is required}"
: "${ECS_SERVICE:?ECS_SERVICE is required}"
: "${TASK_FAMILY:?TASK_FAMILY is required}"
: "${CONTAINER_NAME:?CONTAINER_NAME is required}"
: "${IMAGE_URI:?IMAGE_URI is required}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

deploy_dir=$(mktemp -d)
trap 'rm -rf "$deploy_dir"' EXIT

# Lấy cấu hình đang chạy để giữ nguyên secrets, environment, roles và sidecars.
aws ecs describe-services --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
  > "$deploy_dir/service.json"
current_task=$(jq -er '
  if (.failures | length) == 0 and (.services | length) == 1
     and .services[0].status == "ACTIVE"
     and .services[0].deploymentController.type == "ECS"
  then .services[0].taskDefinition
  else error("Expected one active ECS service using rolling deployment") end
' "$deploy_dir/service.json")

aws ecs describe-task-definition --task-definition "$current_task" \
  > "$deploy_dir/task.json"
jq -e --arg image "$IMAGE_URI" --arg container "$CONTAINER_NAME" \
  --arg family "$TASK_FAMILY" '
  .taskDefinition
  | if .family != $family then error("Unexpected task family") else . end
  | if ([.containerDefinitions[] | select(.name == $container)] | length) != 1
    then error("Expected exactly one matching container") else . end
  | .containerDefinitions |= map(if .name == $container then .image = $image else . end)
  | del(.taskDefinitionArn, .revision, .status, .requiresAttributes,
        .compatibilities, .registeredAt, .registeredBy, .deregisteredAt)
' "$deploy_dir/task.json" > "$deploy_dir/new-task.json"

task_arn=$(aws ecs register-task-definition \
  --cli-input-json "file://$deploy_dir/new-task.json" \
  --query 'taskDefinition.taskDefinitionArn' --output text)

aws ecs update-service --cluster "$ECS_CLUSTER" --service "$ECS_SERVICE" \
  --task-definition "$task_arn" --force-new-deployment > /dev/null
aws ecs wait services-stable --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE"

# Waiter có thể thành công sau rollback; chỉ chấp nhận revision vừa đăng ký.
aws ecs describe-services --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
  > "$deploy_dir/deployed-service.json"
jq -e --arg arn "$task_arn" '
  (.failures | length) == 0 and (.services | length) == 1
  and .services[0].taskDefinition == $arn
  and any(.services[0].deployments[];
    .status == "PRIMARY" and .taskDefinition == $arn and .rolloutState == "COMPLETED")
' "$deploy_dir/deployed-service.json" > /dev/null

printf 'Deployed %s to %s: %s\n' "$IMAGE_URI" "$ECS_SERVICE" "$task_arn"
