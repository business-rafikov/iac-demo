#!/usr/bin/env bash
# Runs a prepared one-time task and waits for its result.
#   scripts/run-task.sh <account> <task>       for example: production-eu migrate-crm
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
task="${2:?task is missing}"
case "$task" in
  migrate-crm | migrate-wordpress | migrate-evaluation | migrate-reports | db-bootstrap-crm | db-bootstrap-wordpress | db-bootstrap-evaluation | db-bootstrap-reports | toolbox) ;;
  *) echo "Unknown task: $task" >&2; exit 2 ;;
esac

value() { sed -nE "s/^ *$1 *= *\"([^\"]*)\".*/\1/p" "$2" | head -n 1; }
region="$(value region "$root/config/environments/$account/account.tfvars")"
cell="$(value cell "$root/config/environments/$account/cell.tfvars")"
prefix="$(value project "$root/config/common.tfvars")-$cell"
export AWS_REGION="$region" AWS_PAGER=""

# shellcheck disable=SC2016 # backquotes belong to the query
subnets="$(aws ec2 describe-subnets --filters "Name=tag:Name,Values=${prefix}-app-*" --query 'join(`,`, Subnets[].SubnetId)' --output text)"
group="$(aws ec2 describe-security-groups --filters "Name=group-name,Values=${prefix}-operations" --query 'SecurityGroups[0].GroupId' --output text)"
options=(--cluster "$prefix" --task-definition "${prefix}-${task}" --launch-type FARGATE
  --network-configuration "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$group],assignPublicIp=DISABLED}")
[[ "$task" == toolbox ]] && options+=(--enable-execute-command)

arn="$(aws ecs run-task "${options[@]}" --query 'tasks[0].taskArn' --output text)"
[[ "$arn" == arn:* ]] || { echo "The task did not start" >&2; exit 1; }
echo "Started: $arn"

if [[ "$task" == toolbox ]]; then
  aws ecs wait tasks-running --cluster "$prefix" --tasks "$arn"
  echo "Enter it with:"
  echo "aws ecs execute-command --region $region --cluster $prefix --task $arn --container toolbox --interactive --command /bin/sh"
  exit 0
fi

# Migrations of large tables can take long: wait up to one hour.
for _ in $(seq 1 240); do
  read -r status code < <(aws ecs describe-tasks --cluster "$prefix" --tasks "$arn" --query 'tasks[0].[lastStatus, containers[0].exitCode]' --output text)
  if [[ "$status" == STOPPED ]]; then
    echo "Finished with code $code. Log group: /$prefix/tasks"
    [[ "$code" == 0 ]] && exit 0
    exit 1
  fi
  sleep 15
done
echo "Still running after one hour; look at the log group /$prefix/tasks" >&2
exit 1
