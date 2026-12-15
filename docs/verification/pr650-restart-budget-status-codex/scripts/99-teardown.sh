#!/usr/bin/env bash
# Stop only this run's host processes and delete only its UID-checked namespace.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HARNESS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
: "${KUBECONFIG:?Set KUBECONFIG to the verification cluster}"
export KUBECONFIG
need kubectl
need jq

env_file=${PR650_ENV_FILE:-$HARNESS_DIR/results/live-latest.env}
[ -r "$env_file" ] || die "no live-run environment at $env_file"
# shellcheck disable=SC1090
. "$env_file"

require_owned_namespace "$PR650_NAMESPACE"
delete_with_uid "/api/v1/namespaces/$PR650_NAMESPACE" "$PR650_NAMESPACE_UID" ||
  die "could not delete namespace $PR650_NAMESPACE"

# Let the scoped controller process its own finalizers while deletion progresses.
for _ in $(seq 1 90); do
  current=$(kc get namespace "$PR650_NAMESPACE" --ignore-not-found -o 'jsonpath={.metadata.uid}') ||
    die "cannot read namespace $PR650_NAMESPACE"
  if [ "$current" != "$PR650_NAMESPACE_UID" ]; then
    break
  fi
  sleep 2
done

for side in base head; do
  pid_file="$PR650_WORK_DIR/$side.pid"
  if [ -r "$pid_file" ]; then
    pid=$(cat "$pid_file")
    if kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
      for _ in $(seq 1 20); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
      done
      kill -KILL "$pid" 2>/dev/null || true
    fi
  fi
done
current=$(kc get namespace "$PR650_NAMESPACE" --ignore-not-found -o 'jsonpath={.metadata.uid}') ||
  die "cannot read namespace $PR650_NAMESPACE"
if [ "$current" != "$PR650_NAMESPACE_UID" ]; then
  rm -f "$(state_file "$PR650_NAMESPACE")"
  rm -rf "$PR650_WORK_DIR"
  echo "deleted namespace $PR650_NAMESPACE"
  exit 0
fi
die "namespace $PR650_NAMESPACE is still terminating"
