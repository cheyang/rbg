#!/usr/bin/env bash
# Launch the BASE (45e6e1c2) controller binary out-of-cluster for the F1 live A/B.
set -u
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"
nohup /home/ecs-user/pr637-verify/rbg-controller-base \
  --enable-webhooks=none --leader-elect=false \
  --metrics-bind-address=:0 --health-probe-bind-address=:8082 \
  > /home/ecs-user/pr637-verify/logs/controller-base.log 2>&1 &
echo "BASE_PID=$!"
