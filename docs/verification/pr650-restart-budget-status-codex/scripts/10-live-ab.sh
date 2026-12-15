#!/usr/bin/env bash
# Reproduce #630 on base, swap to the PR controller, then recover on a real cluster.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HARNESS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
: "${KUBECONFIG:?Set KUBECONFIG to the verification cluster}"
export KUBECONFIG
need kubectl
need jq
need curl

env_file=${PR650_ENV_FILE:-$HARNESS_DIR/results/live-latest.env}
[ -r "$env_file" ] || die "run 00-setup.sh first"
# shellcheck disable=SC1090
. "$env_file"
require_owned_namespace "$PR650_NAMESPACE"
[ -x "$PR650_WORK_DIR/base-rbgs" ] || die "run 01-build-scoped.sh first"
[ -x "$PR650_WORK_DIR/head-rbgs" ] || die "run 01-build-scoped.sh first"

cleanup() {
  status=$?
  "$SCRIPT_DIR/99-teardown.sh" >"$PR650_RESULTS_DIR/teardown.log" 2>&1 || status=1
  exit "$status"
}
trap cleanup EXIT

cat >"$PR650_WORK_DIR/rbg.yaml" <<'EOF'
apiVersion: workloads.x-k8s.io/v1alpha2
kind: RoleBasedGroup
metadata:
  name: budget
spec:
  roles:
  - name: worker
    replicas: 1
    annotations:
      rbg.workloads.x-k8s.io/role-instance-pattern: Stateful
    leaderWorkerPattern:
      size: 2
      restartPolicyConfig:
        type: RecreateRoleInstanceOnPodRestart
        activateAfter: Created
        maxGroupRestarts: 0
        baseDelaySeconds: 0
        maxDelaySeconds: 0
      template:
        spec:
          containers:
          - name: main
            image: busybox:1.36
            command: ["sh", "-c", "touch /tmp/ready; sleep 30; exit 1"]
            readinessProbe:
              exec:
                command: ["test", "-f", "/tmp/ready"]
              initialDelaySeconds: 0
              periodSeconds: 1
              timeoutSeconds: 1
              failureThreshold: 3
EOF

start_controller() {
  local side=$1 port=$2
  "$PR650_WORK_DIR/$side-rbgs" --enable-webhooks=none --leader-elect=false \
    --review-scope-namespace="$PR650_NAMESPACE" \
    --metrics-bind-address=0 --health-probe-bind-address="127.0.0.1:$port" \
    --pprof-bind-address=127.0.0.1:16060 \
    >"$PR650_RESULTS_DIR/$side-controller.log" 2>&1 &
  echo $! >"$PR650_WORK_DIR/$side.pid"
  for _ in $(seq 1 90); do
    if curl -fsS "http://127.0.0.1:$port/healthz" >/dev/null 2>&1; then
      echo "$side controller is ready"
      return 0
    fi
    kill -0 "$(cat "$PR650_WORK_DIR/$side.pid")" 2>/dev/null || break
    sleep 1
  done
  tail -n 100 "$PR650_RESULTS_DIR/$side-controller.log" >&2 || true
  return 1
}

stop_controller() {
  local side=$1 pid
  [ -r "$PR650_WORK_DIR/$side.pid" ] || return 0
  pid=$(cat "$PR650_WORK_DIR/$side.pid")
  if kill -0 "$pid" 2>/dev/null; then
    kill -TERM "$pid"
    for _ in $(seq 1 30); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 1
    done
  fi
  wait "$pid" 2>/dev/null || true
  rm -f "$PR650_WORK_DIR/$side.pid"
}

condition() {
  local resource=$1 name=$2 typ=$3 status=$4 reason=${5:-}
  kc get "$resource" "$name" -n "$PR650_NAMESPACE" -o json |
    jq -e --arg typ "$typ" --arg status "$status" --arg reason "$reason" '
      . as $o | any(.status.conditions[]?;
        .type == $typ and .status == $status and
        ($reason == "" or .reason == $reason) and
        (($typ != "Progressing" and $typ != "Degraded") or
          .observedGeneration == $o.metadata.generation)
      )' >/dev/null
}

wait_for() {
  local description=$1 timeout=$2
  shift 2
  for ((elapsed=0; elapsed<timeout; elapsed+=2)); do
    if "$@"; then
      echo "reached: $description"
      return 0
    fi
    sleep 2
  done
  echo "timed out: $description" >&2
  return 1
}

ri_exhausted() {
  kc get roleinstance "$ri" -n "$PR650_NAMESPACE" -o json |
    jq -e '.status.restartBudgetExhausted == true' >/dev/null
}

all_converged() {
  condition rolebasedgroup budget Ready True &&
    condition rolebasedgroup budget Progressing False Converged &&
    condition roleinstanceset "$ris" Progressing False Converged &&
    condition roleinstance "$ri" Progressing False Converged &&
    condition roleinstance "$ri" RoleInstanceReady True
}

capture() {
  local prefix=$1
  kc get rolebasedgroup budget -n "$PR650_NAMESPACE" -o json >"$PR650_RESULTS_DIR/$prefix-rbg.json"
  kc get roleinstanceset "$ris" -n "$PR650_NAMESPACE" -o json >"$PR650_RESULTS_DIR/$prefix-ris.json"
  kc get roleinstance "$ri" -n "$PR650_NAMESPACE" -o json >"$PR650_RESULTS_DIR/$prefix-ri.json"
  kc get pods -n "$PR650_NAMESPACE" -o json >"$PR650_RESULTS_DIR/$prefix-pods.json"
  kc get events -n "$PR650_NAMESPACE" -o json >"$PR650_RESULTS_DIR/$prefix-events.json" || true
  jq -n \
    --slurpfile rbg "$PR650_RESULTS_DIR/$prefix-rbg.json" \
    --slurpfile ris "$PR650_RESULTS_DIR/$prefix-ris.json" \
    --slurpfile ri "$PR650_RESULTS_DIR/$prefix-ri.json" \
    --slurpfile pods "$PR650_RESULTS_DIR/$prefix-pods.json" '
    def status: {generation:.metadata.generation, observedGeneration:.status.observedGeneration,
      conditions:[.status.conditions[]? | {type,status,reason,observedGeneration,message}]};
    {rbg:($rbg[0]|status), ris:($ris[0]|status), ri:($ri[0]|status),
      restartBudgetExhausted:$ri[0].status.restartBudgetExhausted,
      pods:[$pods[0].items[] | {name:.metadata.name,uid:.metadata.uid,phase:.status.phase,
        ready:[.status.conditions[]? | select(.type=="Ready") | .status],
        restarts:[.status.containerStatuses[]? | {name,restartCount}]}]}' \
    >"$PR650_RESULTS_DIR/$prefix-summary.json"
}

preflight() {
  local rc=0
  bash "$(git rev-parse --show-toplevel)/.agents/skills/rbg-conventions/scripts/cluster-preflight.sh" \
    -n "$PR650_NAMESPACE" >"$PR650_RESULTS_DIR/preflight-$1.log" 2>&1 || rc=$?
  if [ "$rc" -eq 1 ] || { [ "$rc" -eq 2 ] && [ "${PR650_ALLOW_INCOMPLETE_PREFLIGHT:-0}" != 1 ]; }; then
      cat "$PR650_RESULTS_DIR/preflight-$1.log" >&2
      return 1
  fi
  if [ "$rc" -eq 2 ]; then
    echo "preflight $1 is incomplete but explicitly allowed; see $PR650_RESULTS_DIR/preflight-$1.log"
  fi
}

preflight before-base
start_controller base 18183
kc apply -n "$PR650_NAMESPACE" -f "$PR650_WORK_DIR/rbg.yaml"
ris=budget-worker
wait_for 'initial RBG Ready' 240 condition rolebasedgroup budget Ready True
wait_for 'initial RBG convergence' 120 condition rolebasedgroup budget Progressing False Converged
ri=$(kc get roleinstances -n "$PR650_NAMESPACE" -o json | jq -r '.items[0].metadata.name // empty')
[ -n "$ri" ] || die "no RoleInstance was created"
capture initial

wait_for 'base restart-budget exhaustion' 150 ri_exhausted
sleep 5
capture base-exhausted
jq -r '"BASE RI=" + (.ri.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason)") +
  " RIS=" + (.ris.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason)") +
  " RBG=" + (.rbg.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason)")' \
  "$PR650_RESULTS_DIR/base-exhausted-summary.json"

stop_controller base
preflight before-head
start_controller head 18184
wait_for 'head RIS restart-budget blocker' 90 condition roleinstanceset "$ris" Progressing True RestartBudgetExceeded
wait_for 'head RBG restart-budget blocker' 90 condition rolebasedgroup budget Progressing True RestartBudgetExceeded
capture head-exhausted

old_uids=$(jq -r '.items[].metadata.uid' "$PR650_RESULTS_DIR/initial-pods.json" | sort)
kc annotate roleinstance "$ri" -n "$PR650_NAMESPACE" rbg.workloads.x-k8s.io/recover=true --overwrite
wait_for 'recovery and current-generation convergence at all levels' 180 all_converged
capture head-recovered
new_uids=$(jq -r '.items[].metadata.uid' "$PR650_RESULTS_DIR/head-recovered-pods.json" | sort)
shared=$(comm -12 <(printf '%s\n' "$old_uids") <(printf '%s\n' "$new_uids"))
[ -z "$shared" ] || die "old Pod UID(s) survived recovery: $shared"
[ "$(jq '.items | length' "$PR650_RESULTS_DIR/head-recovered-pods.json")" -eq 2 ] || die "expected two replacement Pods"
jq -r '"RECOVERED RI=" + (.ri.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason) gen=\(.observedGeneration)") +
  " RIS=" + (.ris.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason) gen=\(.observedGeneration)") +
  " RBG=" + (.rbg.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason) gen=\(.observedGeneration)")' \
  "$PR650_RESULTS_DIR/head-recovered-summary.json"
stop_controller head
echo "LIVE A/B PASS; artifacts are in $PR650_RESULTS_DIR"
