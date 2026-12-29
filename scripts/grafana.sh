#!/usr/bin/env bash
# Applies data sources and dashboards. Works only from the VPN of the cell.
#   scripts/grafana.sh <account> plan|apply
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
command="${2:?plan or apply}"
[[ "$command" == plan || "$command" == apply ]] || { echo "plan or apply" >&2; exit 2; }

value() { sed -nE "s/^ *$1 *= *\"([^\"]*)\".*/\1/p" "$2" | head -n 1; }
region="$(value region "$root/config/environments/$account/account.tfvars")"
name="$(value project "$root/config/common.tfvars")-$(value cell "$root/config/environments/$account/cell.tfvars")"
export AWS_PAGER=""

read -r workspace endpoint < <(aws grafana list-workspaces --region "$region" --query "workspaces[?name=='$name'].[id, endpoint] | [0]" --output text)
[[ "$workspace" == g-* ]] || { echo "No Grafana named $name in $region" >&2; exit 1; }

# A token for 15 minutes that is deleted at the end together with its account.
service_account="$(aws grafana create-workspace-service-account --region "$region" --workspace-id "$workspace" --name "terraform-$$-$RANDOM" --grafana-role ADMIN --query id --output text)"
plan="$(mktemp)"
cleanup() {
  rm -f "$plan"
  aws grafana delete-workspace-service-account --region "$region" --workspace-id "$workspace" --service-account-id "$service_account" > /dev/null
}
trap cleanup EXIT
GRAFANA_AUTH="$(aws grafana create-workspace-service-account-token --region "$region" --workspace-id "$workspace" --service-account-id "$service_account" --name run --seconds-to-live 900 --query serviceAccountToken.key --output text)"
GRAFANA_URL="https://$endpoint"
export GRAFANA_AUTH GRAFANA_URL

"$root/scripts/tf.sh" "$account" grafana init
"$root/scripts/tf.sh" "$account" grafana plan -out="$plan"
if [[ "$command" == apply ]]; then
  read -r -p "Apply this plan? Type yes: " answer
  [[ "$answer" == yes ]] && "$root/scripts/tf.sh" "$account" grafana apply "$plan"
fi
