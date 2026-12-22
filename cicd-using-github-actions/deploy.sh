#!/usr/bin/env bash
set -euo pipefail
set -E
# Invoked by the ERR trap below.
# shellcheck disable=SC2329
report_error() {
  printf '::error::Deploy failed at line %s (exit %s)\n' "$2" "$1" >&2
  exit "$1"
}
trap 'report_error "$?" "$LINENO"' ERR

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

printf 'Deploying task definition %s to service %s\n' "$task_arn" "$ECS_SERVICE"
aws ecs update-service --cluster "$ECS_CLUSTER" --service "$ECS_SERVICE" \
  --task-definition "$task_arn" --force-new-deployment > /dev/null

print_service_status() {
  # Chỉ in trạng thái và events, không in environment/secrets của task.
  jq '{failures, services: [.services[] | {
    serviceName, status, taskDefinition, desiredCount, runningCount, pendingCount,
    deployments: [.deployments[] | {
      id, status, taskDefinition, desiredCount, runningCount, pendingCount,
      rolloutState, rolloutStateReason
    }], events: .events[:5]
  }]}' "$deploy_dir/deployed-service.json"
}

printf 'Waiting for ECS service stability...\n'
if aws ecs wait services-stable --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE"; then
  :
else
  wait_exit=$?
  printf '::error::ECS services-stable waiter failed (exit %s)\n' "$wait_exit" >&2
  if aws ecs describe-services --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
    > "$deploy_dir/deployed-service.json"; then
    print_service_status
  fi
  exit "$wait_exit"
fi

# Waiter chỉ kiểm tra số deployment/task; rolloutState có thể chưa COMPLETED.
# Waiter cũng có thể thành công sau rollback, nên vẫn kiểm tra đúng revision.
for ((attempt = 1; attempt <= 30; attempt++)); do
  aws ecs describe-services --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
    > "$deploy_dir/deployed-service.json"
  print_service_status
  if ! jq -e --arg arn "$task_arn" '
    (.failures | length) == 0 and (.services | length) == 1
    and .services[0].status == "ACTIVE"
    and .services[0].taskDefinition == $arn
    and any(.services[0].deployments[];
      .status == "PRIMARY" and .taskDefinition == $arn and .rolloutState != "FAILED")
  ' "$deploy_dir/deployed-service.json" > /dev/null; then
    printf '::error::Service is missing, failed, rolled back or switched to another revision; expected %s\n' "$task_arn" >&2
    exit 1
  fi
  if jq -e --arg arn "$task_arn" '
    .services[0]
    | (.deployments | length) == 1
      and .runningCount == .desiredCount and .pendingCount == 0
      and any(.deployments[];
        .status == "PRIMARY" and .taskDefinition == $arn
        and (.rolloutState == "COMPLETED" or .rolloutState == null))
  ' "$deploy_dir/deployed-service.json" > /dev/null; then
    printf 'Deployed %s to %s: %s\n' "$IMAGE_URI" "$ECS_SERVICE" "$task_arn"
    exit 0
  fi
  if ((attempt < 30)); then
    printf 'Waiting for rollout completion (%s/30)...\n' "$attempt"
    sleep 10
  fi
done

printf '::error::Service reached waiter stability but rollout did not complete within the additional 5-minute window\n' >&2
exit 1
