#!/usr/bin/env bash
# AWS itself switches on Security Hub, and possibly GuardDuty, in the account "security" when
# the management account names it as administrator. This takes over what already exists, so
# that the first plan does not try to create it again. Repeating it does no harm.
#   scripts/adopt-detection.sh       (logged in to "security" with break-glass)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tf() { "$root/scripts/tf.sh" security security "$@"; }

tf init > /dev/null
known="$(tf state list || true)" # empty before the first run
regions="$(echo 'join(" ", local.regions)' | terraform -chdir="$root/stacks/security" console \
  -var-file="$root/config/common.tfvars" -var-file="$root/config/contacts.tfvars" \
  -var-file="$root/config/environments/security/account.tfvars" | tr -d '"')"
account="$(aws sts get-caller-identity --query Account --output text)"

adopt() { # address, ID
  if grep -qF "$1" <<< "$known"; then
    echo "already known: $1"
  else
    tf import "$1" "$2"
  fi
}

for region in $regions; do
  detector="$(aws guardduty list-detectors --region "$region" --query 'DetectorIds[0]' --output text)"
  if [[ -n "$detector" && "$detector" != None ]]; then
    adopt "aws_guardduty_detector.this[\"$region\"]" "$detector@$region"
  fi
  if aws securityhub describe-hub --region "$region" > /dev/null 2>&1; then
    adopt "aws_securityhub_account.this[\"$region\"]" "$account@$region"
  fi
done
