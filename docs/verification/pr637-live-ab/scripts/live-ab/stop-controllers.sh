#!/usr/bin/env bash
# Stop any locally running verification controllers (base and/or head).
set -u
for pat in rbg-controller-base rbg-controller-head; do
  pids=$(pgrep -f "$pat" || true)
  if [ -n "$pids" ]; then
    kill $pids && echo "killed $pat: $pids"
  else
    echo "$pat not running"
  fi
done
