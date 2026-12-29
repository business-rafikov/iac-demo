#!/usr/bin/env bash
# Values for GitHub Actions: scripts/ci-settings.sh <account> plan|apply|task|release|report
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
role="${2:?role is missing}"
value() { sed -nE "s/^ *$1 *= *\"([^\"]*)\".*/\1/p" "$2" | head -n 1; }
id="$(value "$account" "$root/config/common.tfvars")"
project="$(value project "$root/config/common.tfvars")"
if [[ "$id" == 1111111111* ]]; then
  echo "config/common.tfvars still contains example accounts: README.md, section Setup" >&2
  exit 1
fi
echo "account_id=$id"
echo "project=$project"
echo "region=$(value region "$root/config/environments/$account/account.tfvars")"
echo "role=arn:aws:iam::${id}:role/${project}-${account}-pipeline-${role}"
echo "bucket=${project}-tfstate-${id}"
