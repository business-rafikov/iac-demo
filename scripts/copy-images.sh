#!/usr/bin/env bash
# Copies foreign images unchanged into our registry. Versions: containers/copies.txt
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
registry="${REGISTRY:?}"
aws ecr get-login-password | podman login --username AWS --password-stdin "${registry%%/*}"
while read -r name source tag; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  podman pull --platform linux/arm64 "$source:$tag"
  podman tag "$source:$tag" "$registry/$name:$tag"
  podman push --digestfile digest "$registry/$name:$tag"
  echo "\`$name\` $tag: \`$(cat digest)\`" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
done < "$root/containers/copies.txt"
