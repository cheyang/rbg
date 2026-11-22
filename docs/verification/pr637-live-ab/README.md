# Live A/B verification — PR #637 F1 (budget-revision format change has no migration)

**PR:** https://github.com/sgl-project/rbg/pull/637 (head `7b9b47c279`, base `45e6e1c208`)
**Finding:** F1 — upgrading from any build that persisted the old bare-hash
`status.groupRestartRevision` (incl. v0.9.0-alpha.5, which contains #560) resets
`groupRestartCount` and releases `restartBudgetExhausted` without
`rbg.workloads.x-k8s.io/recover=true`.
**Layer:** L3 (live end-to-end on a real cluster). Unit + envtest differentials for the same
finding live on the debate verify branches (`verify/pr637-restart-budget-claude`,
`verify/pr637-restart-budget-codex`).

**Environment:** ACK cluster, k8s v1.36.2-aliyun.1, 3 nodes, containerd 2.3.4. CRDs
server-side-applied from the base tree (what alpha.5 installs). Both controller builds
(`45e6e1c2` base, `7b9b47c2` head) compiled from source and run out-of-cluster against the
cluster admin kubeconfig with `--enable-webhooks=none --leader-elect=false`. The
webhook admission path is irrelevant to this finding (RoleInstance is not covered by the
admission webhooks); the only controlled variable between legs is the controller binary.

## Scenario

`RoleInstance/bounded` (namespace `pr637-verify`), `maxGroupRestarts: 1`,
`type: RecreateRoleInstanceOnPodRestart`, `activateAfter: Created`, one component
`worker` size 2, `restartPolicy: Never`, container exits 1 on a `/tmp/fail` flag file
(touched via `kubectl exec` — a real container exit observed by a real kubelet, not a
seeded status). Faults were injected organically; no status was ever seeded by hand.

## Timeline (2026-11-22, +0800)

| time | event | observed state |
| --- | --- | --- |
| 12:07 | base controller start | 2 pods Running; count unset, revision unset, exhausted unset; RI already carries `group-restart-budget-cleanup` finalizer (base acquires it while merely budgeted — head changes this) |
| 12:10 | fault 1: both containers exit 1 | restart wave: **count=1**, revision=`8470f3e5…` (64-hex bare hash = old format), exhausted=false, group rebuilt, healthy |
| 12:10 | fault 2: one container exits 1 | **exhausted=true**, count=1, revision unchanged, Degraded=True / Ready=False, both pods Terminating and retained by the cleanup finalizer, **no recover annotation** |
| 12:13 | **control leg:** base controller restarted | — |
| 12:15 | after 90 s + many reconciles | **state fully preserved**: count=1, exhausted=true, revision unchanged, pods still retained (snapshot `121512-control-after-restart.txt`) |
| 12:15 | base controller stopped | ~11 h with no controller running — the exhausted state is durable in etcd, exactly a real upgrade window |
| 23:24 | **treatment leg:** head controller start (`7b9b47c2`) | — |
| 23:24 | within seconds of the first reconcile | **reset fired**: count 1→0, exhausted true→false, revision → `bounded-cfd5b895d/4fea…` (new `name/hash` format), cleanup finalizers released, retained pods drained, new group created (snapshot `232604-head-after-reset.txt`), event `GroupRestartBudgetRecovered "Automatic group recovery resumed after the old group terminated"` — **no recover annotation was ever set on the object** |

## Observed vs expected

| claim | verdict | evidence |
| --- | --- | --- |
| Old build reaches exhausted steady state organically (count=1, old-format revision, retained Terminating pods, no recover annotation) | **Confirmed** | `121108-exhausted-state.txt` |
| Same-build controller restart preserves the exhausted budget (reset is *not* an artifact of restarting) | **Confirmed** | `121512-control-after-restart.txt` |
| Upgrade to PR #637 head resets count and releases exhaustion without `recover=true` | **Confirmed (live)** | `232604-head-after-reset.txt`; `GroupRestartBudgetRecovered` event; annotations contain only `last-applied` |
| The reset is durable across a long no-controller window (persisted format, not in-memory) | **Confirmed** | 11 h gap between legs; state read fresh by head at 23:24 |

## Conclusion

F1's mechanism is real on a live cluster, at every layer of the stack: the persisted old-format
revision can never equal the new-format revision, so the very first reconcile under the new
binary treats the change as an implicit recovery and silently re-arms the budget. CI upgrade e2e
cannot catch this (from-tags only v0.7.0/v0.8.0, neither contains #560).

The population question — whether v0.9.0-alpha.5 clusters exist in the wild worth migrating —
is a maintainer judgment (alpha tag, cut the same day #637 opened). The two resolutions stand as
reviewed: in-place re-stamp migration, or a recorded waiver on #617 + one-time-reset docs +
pinning test.

## Re-running

See `scripts/live-ab/`: `bounded-ri.yaml` (scenario object, fault via
`kubectl exec <pod> -- touch /tmp/fail`), `start-base.sh` / `start-head.sh` /
`stop-controllers.sh` (out-of-cluster controller launch), `snapshot.sh` (state capture).
Prereqs: cluster admin kubeconfig, Go toolchain (`go build -mod=vendor ./cmd/rbgs` from the
base/head commits), CRDs applied from the **base** tree via server-side apply. Between legs,
leave the state settling under the *same* build for the control leg before swapping binaries.
