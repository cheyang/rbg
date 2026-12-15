#!/usr/bin/env bash
# Create one owned namespace for the PR #650 live A/B run.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HARNESS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

: "${KUBECONFIG:?Set KUBECONFIG to the verification cluster}"
export KUBECONFIG
need kubectl
need jq

for crd in rolebasedgroups.workloads.x-k8s.io roleinstancesets.workloads.x-k8s.io roleinstances.workloads.x-k8s.io; do
  kc get crd "$crd" -o name >/dev/null || die "required CRD $crd is missing; this script never installs CRDs"
done

existing=$(kc get rolebasedgroups.workloads.x-k8s.io -A -o name) || die "cannot check existing RoleBasedGroups"
[ -z "$existing" ] || die "RoleBasedGroups already exist on this cluster; refusing to start another controller"

controllers=$(kc get deployments -A -o json | jq -r '
  .items[] | select(any(.spec.template.spec.containers[];
    ((.image // "") | test("rbgs|rbg-controller"; "i")) or
    any(.args[]?; test("(^|/)rbgs($| )"))
  )) | "\(.metadata.namespace)/\(.metadata.name)"') || die "cannot check for an existing RBG controller"
[ -z "$controllers" ] || die "possible RBG controller deployment(s) found: $controllers"

ns=${PR650_NAMESPACE:-pr650-live-$(date +%s)-$(random_token)}
case $ns in
  '' | *[!a-z0-9-]*) die "invalid namespace $ns" ;;
esac
[ "${#ns}" -le 63 ] || die "namespace is too long: $ns"
if [ -n "$(kc get namespace "$ns" --ignore-not-found -o name)" ]; then
  die "namespace $ns already exists; choose a new PR650_NAMESPACE"
fi

token=$(random_token)
uid=$(create_once namespace "$ns" "$token" <<EOF
{"apiVersion":"v1","kind":"Namespace","metadata":{"name":"$ns","labels":{"$MARKER_LABEL":"true","$OWNER_LABEL":"$token"}}}
EOF
) || die "could not create owned namespace $ns"
printf '%s %s\n' "$token" "$uid" >"$(state_file "$ns")"

work=${PR650_WORK_DIR:-/tmp/rbg-pr650-live-$ns}
results=${PR650_RESULTS_DIR:-$HARNESS_DIR/results/live-$ns}
mkdir -p "$work" "$results"
cat >"$HARNESS_DIR/results/live-latest.env" <<EOF
PR650_NAMESPACE=$ns
PR650_NAMESPACE_UID=$uid
PR650_WORK_DIR=$work
PR650_RESULTS_DIR=$results
PR650_BASE_SHA=4f728fa76be2ec743ee2cfe1d0030bab2406525e
PR650_HEAD_SHA=f417bdd7ffe0de7ac975dc482c25c9a7d38ae897
EOF
printf 'Created owned namespace %s (uid %s)\n' "$ns" "$uid"
printf 'Run %s/01-build-scoped.sh, then %s/10-live-ab.sh\n' "$SCRIPT_DIR" "$SCRIPT_DIR"
