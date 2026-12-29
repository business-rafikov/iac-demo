#!/usr/bin/env bash
# One way to run Terraform, the same on a computer and in GitHub Actions.
#   scripts/tf.sh <account> <stack> <terraform command> [arguments]
#   scripts/tf.sh production-eu cell plan
set -euo pipefail

account="${1:?account is missing}"
stack="${2:?stack is missing}"
command="${3:?Terraform command is missing}"
shift 3

root="$(cd "$(dirname "$0")/.." && pwd)"
config="$root/config"
environments="$config/environments"
directory="$root/stacks/$stack"
[[ -d "$directory" ]] || { echo "Unknown stack: $stack" >&2; exit 2; }
[[ -f "$environments/$account/account.tfvars" ]] || { echo "Unknown account: $account" >&2; exit 2; }

value() { sed -nE "s/^ *\"?$1\"? *= *\"([^\"]*)\".*/\1/p" "$2" | head -n 1; }

environment="$(value environment "$environments/$account/account.tfvars")"
region="$(value region "$environments/$account/account.tfvars")"
project="$(value project "$config/common.tfvars")"
account_id="$(value "$account" "$config/common.tfvars")"

files=("$config/common.tfvars" "$config/contacts.tfvars" "$environments/$account/account.tfvars")
case "$stack" in
  account) files+=("$config/money.tfvars" "$config/budgets.tfvars") ;;
  organization) files+=("$config/chaos.tfvars" "$environments/$account/organization.tfvars") ;;
  shared) files+=("$config/repositories.tfvars" "$config/cells.tfvars" "$config/locations.tfvars" "$environments/$account/shared.tfvars") ;;
  cell)
    if [[ "$environment" == production ]]; then
      files+=("$environments/production.tfvars")
    else
      files+=("$environments/nonproduction.tfvars")
    fi
    files+=("$config/cells.tfvars" "$config/locations.tfvars" "$config/domains.tfvars" "$config/ai-models.tfvars" "$config/networks.tfvars" "$config/feature-flags.tfvars"
      "$environments/$account/cell.tfvars" "$environments/$account/releases.tfvars.json")
    ;;
  *) files+=("$environments/$account/$stack.tfvars") ;;
esac
for file in "${files[@]}"; do
  [[ -f "$file" ]] || { echo "The stack $stack does not belong to the account $account" >&2; exit 2; }
done

python3 "$root/scripts/build_functions.py"

arguments=()
for file in "${files[@]}"; do arguments+=("-var-file=$file"); done

case "$command" in
  init)
    exec terraform -chdir="$directory" init -input=false \
      -backend-config="bucket=${project}-tfstate-${account_id}" \
      -backend-config="key=${stack}.tfstate" \
      -backend-config="region=${region}" \
      -backend-config="encrypt=true" \
      -backend-config="use_lockfile=true" "$@"
    ;;
  plan | import | refresh)
    if [[ "${ALLOW_EXAMPLE_VALUES:-}" != yes ]]; then
      if [[ "$account_id" == 1111111111* ]]; then
        echo "config/common.tfvars: $account still has an example number" >&2
        exit 1
      fi
      "$root/scripts/check-placeholders.sh" "$stack" "${files[@]}"
    fi
    # A plan may only read the public names; applying it takes another role.
    [[ "$stack" == cell ]] && arguments+=("-var=dns_access=read")
    exec terraform -chdir="$directory" "$command" -input=false "${arguments[@]}" "$@"
    ;;
  test) exec terraform -chdir="$directory" test "${arguments[@]}" "$@" ;;
  # A saved plan already contains its values, except the role for public names.
  apply)
    [[ "$stack" == cell ]] && set -- "-var=dns_access=change" "$@"
    exec terraform -chdir="$directory" apply "$@"
    ;;
  *) exec terraform -chdir="$directory" "$command" "$@" ;;
esac
