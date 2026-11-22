#!/usr/bin/env bash
# Capture timestamped live state of the bounded RoleInstance + its Pods.
# Usage: snapshot.sh <label>
set -u
LABEL="${1:-snap}"
OUT="/home/ecs-user/pr637-verify/results/live-ab"
mkdir -p "$OUT"
TS="$(date +%H%M%S)"
{
  echo "===== snapshot $LABEL @ $(date -Is) ====="
  echo "--- RoleInstance bounded (budget fields) ---"
  kubectl -n pr637-verify get roleinstance bounded -o jsonpath='{.metadata.resourceVersion}{"\n"}groupRestartCount={.status.groupRestartCount}{"\n"}groupRestartRevision={.status.groupRestartRevision}{"\n"}restartBudgetExhausted={.status.restartBudgetExhausted}{"\n"}annotations={.metadata.annotations}{"\n"}finalizers={.metadata.finalizers}{"\n"}conditions={.status.conditions[*].type}/{.status.conditions[*].status}{"\n"}'
  echo "--- Pods ---"
  kubectl -n pr637-verify get pods -o custom-columns='NAME:.metadata.name,UID:.metadata.uid,PHASE:.status.phase,DELETING:.metadata.deletionTimestamp,RESTARTS:.status.containerStatuses[*].restartCount,FINALIZERS:.metadata.finalizers' 2>&1
} | tee "$OUT/${TS}-${LABEL}.txt"
