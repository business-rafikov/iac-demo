#!/usr/bin/env bash
# Checks before the first deployment of a cell that both AI models are offered in its region.
#   scripts/check-models.sh production-eu      (needs a login for the account)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
region="$(sed -nE 's/^region *= *"(.*)"/\1/p' "$root/config/environments/$account/account.tfvars")"
# Needs the tools of "make setup".
models="$(python3 - "$root/config/ai-models.tfvars" "$account" << 'PYTHON'
import sys
import hcl2
with open(sys.argv[1]) as file:
    ai = hcl2.load(file)["ai"]
ai = ai[0] if isinstance(ai, list) else ai
for name in {**ai["models"], **ai["only"].get(sys.argv[2], {})}.values():
    print(f"{ai['areas'][sys.argv[2]]}.{name}")
PYTHON
)"
bad=0
while read -r model; do
  if status="$(aws bedrock get-inference-profile --region "$region" --inference-profile-identifier "$model" --query status --output text)"; then
    echo "$model: $status"
  else
    echo "$model: not available in $region" >&2
    bad=1
  fi
done <<< "$models"
exit "$bad"
