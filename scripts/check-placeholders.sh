#!/usr/bin/env bash
# Refuses example values: scripts/check-placeholders.sh <stack> <files>
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
stack="$1"
shift
bad=0
patterns='example\.com|example-org|example-infrastructure|_id *= *"0"|"-100000000000[0-9]"|sha256:0{64}'
# The organization creates accounts and groups; before that their numbers are unknown.
[[ "$stack" == organization || "$stack" == account ]] ||
  patterns+='|o-exampleorgid|"1111111111[0-9]{2}"|00000000-0000-0000-0000-0000000000'
for file in "$@"; do
  if grep -nE "$patterns" "$file" | sed "s|^|$file:|" >&2; then bad=1; fi
  [[ "$(basename "$file")" == cell.tfvars ]] || continue
  metadata="$root/config/vpn-login/$(basename "$(dirname "$file")").xml"
  if grep -q PLACEHOLDER "$metadata"; then
    echo "$metadata: still the placeholder" >&2
    bad=1
  fi
done
if ((bad)); then
  echo "Replace the example values first: README.md, section Setup." >&2
  exit 1
fi
