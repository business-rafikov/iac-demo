#!/usr/bin/env bash
# First run in a new account: creates the bucket for the state and moves the state into it.
# Later changes of the stack "account" go through GitHub like all others.
#   scripts/bootstrap.sh <account>       (with an administrator login for this account)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
account="${1:?account is missing}"
directory="$root/stacks/account"
override="$directory/backend_override.tf"

if [[ -e "$override" || -e "$directory/terraform.tfstate" ]]; then
  echo "An earlier bootstrap was not finished: look at $directory first" >&2
  exit 1
fi

# The archive for records of changes is a stack of its own and does not exist yet.
export TF_VAR_archive_ready="${TF_VAR_archive_ready:-false}"

cat > "$override" << 'EOF'
terraform {
  backend "local" {}
}
EOF
terraform -chdir="$directory" init -reconfigure -input=false
"$root/scripts/tf.sh" "$account" account plan -out=bootstrap.tfplan
read -r -p "Create this in $account? Type yes: " answer
if [[ "$answer" != yes ]]; then
  rm "$override" "$directory/bootstrap.tfplan"
  exit 1
fi
terraform -chdir="$directory" apply -input=false bootstrap.tfplan

rm "$override"
"$root/scripts/tf.sh" "$account" account init -migrate-state -force-copy
rm -f "$directory/bootstrap.tfplan" "$directory/terraform.tfstate" "$directory/terraform.tfstate.backup"
echo "Done. The state of $account is in its bucket."
