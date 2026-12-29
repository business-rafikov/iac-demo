#!/usr/bin/env bash
# Checks before the first deployment of a cell that both AI models are offered in its region.
#   scripts/check-models.sh production-eu      (needs a login for the account)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
region="$(sed -nE 's/^region *= *"(.*)"/\1/p' "$root/environments/$account/account.tfvars")"
bad=0
while read -r model; do
  if status="$(aws bedrock get-inference-profile --region "$region" --inference-profile-identifier "$model" --query status --output text)"; then
    echo "$model: $status"
  else
    echo "$model: not available in $region" >&2
    bad=1
  fi
done < <(grep -oE 'model_id = "[^"]+"' "$root/environments/$account/cell.tfvars" | cut -d'"' -f2)
exit "$bad"
