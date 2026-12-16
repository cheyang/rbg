# PR #650 restart-budget status verification

Draft evidence for https://github.com/sgl-project/rbg/pull/650. The reviewed head is `b5cd8c518220f520b7896f90d44d5a30a51c757b`; the merge-base is `4f728fa76be2ec743ee2cfe1d0030bab2406525e`. The verification branch is `verify/pr650-restart-budget-status-codex`. Production code is unchanged. The live run used `f417bdd7ffe0de7ac975dc482c25c9a7d38ae897`; later commits address review feedback, including B1.

Two reproduction notes were posted to the existing B1 thread on 2026-12-15. On 2026-12-16, B2/B3 evidence was posted to their existing threads: `discussion_r4942865650` and `discussion_r4942867653`. No standalone review verdict has been published.

## Current round: `b5cd8c51`

`7f7a1f4a` fixes B1, and `b5cd8c51` fixes B2/B3 by evaluating family precedence before budget retention. Those contracts now pass. B4 remains reproducible: a foreign RIS occupying a dependency-gated role is treated as deliberately absent, so an owned sibling can incorrectly produce `Degraded=False/AsExpected`. The current result is `B1=FIXED`, `A1=FIXED`, `B2=FIXED`, `B3=FIXED`, `B4=STILL-BROKEN`.

The first B4 fixture accidentally put the foreign RIS on the non-dependent role and produced a false pass. Moving it to the dependent role makes the contract fail as expected. Evidence: `results/b5cd-b4-contract-red.log`.

## How to run

| Layer | Coverage | Command |
| --- | --- | --- |
| Unit | B1 observation-error retention | `go test ./internal/controller/workloads -run '^TestPR650ReportRoleObservationErrorRetainsRestartBudgetContract$' -count=1 -v` |
| Integration | RI/RIS/RBG propagation and recovery through a real API server | `KUBEBUILDER_ASSETS=$(bin/setup-envtest use 1.31.0 --bin-dir bin -p path) go test ./test/envtest/testcase/restart_policy -ginkgo.focus 'propagates exhaustion and explicit recovery' -timeout 10m` |
| Live | Real container exit, controller swap, Pod recreation and recovery | Set `KUBECONFIG` and `PR650_BASE_DIR`, then run `scripts/00-setup.sh`, `scripts/01-build-scoped.sh`, and `scripts/10-live-ab.sh` |

The B1 test uses contract polarity: it fails on the reviewed head and must pass after the fix. A1 is also a contract check and passes on the reviewed head. There are no bug-canaries in the manifest.

## Problem premise (P0)

Issue #630 says: "Its Pods are torn down, and the controller creates no Pods until `rbg.workloads.x-k8s.io/recover=true` is set. Yet RI, RIS and RBG all report `Progressing=True/Recovering`, which says the controller is repairing the instance." The reproduction uses one leader/worker RoleInstance of size two, `RecreateRoleInstanceOnPodRestart`, `activateAfter: Created`, and `maxGroupRestarts: 0`.

The issue is open, and the patch touches the reported RI, RIS, and RBG status paths. The literal three-level `Recovering` symptom belongs to the older #572 implementation. The current merge-base already contains #637, so the live base run produced:

| Level | Base after real container exit | PR head after controller swap |
| --- | --- | --- |
| RI | `True/GroupRestartBudgetExceeded` | `True/GroupRestartBudgetExceeded` |
| RIS | `True/InstancesNotReady` | `True/RestartBudgetExceeded` |
| RBG | `True/RolesNotReady` | `True/RestartBudgetExceeded` |

The literal all-`Recovering` report is refuted on the current merge-base. The remaining premise evaluated here is confirmed: RIS and RBG still lack a dedicated restart-budget reason while Pod repair is suppressed. Evidence: `results/live-pr650-live-1797337623-071c6cf6d59e3529/base-exhausted-summary.json` and `head-exhausted-summary.json`.

## Results

| ID | Expected behavior | Observed | Verdict | Evidence |
| --- | --- | --- | --- | --- |
| P0 | Base RIS/RBG expose the missing propagation | RIS=`InstancesNotReady`, RBG=`RolesNotReady` after a real exit | Confirmed | `results/live-pr650-live-1797337623-071c6cf6d59e3529/base-exhausted-summary.json` |
| A1 | PR reports the dedicated reason and recovers at all levels | Both parents moved to `RestartBudgetExceeded`; `recover=true` replaced both Pods and restored current-generation `False/Converged` at RI/RIS/RBG | Confirmed | `results/live-pr650-live-1797337623-071c6cf6d59e3529/head-exhausted-summary.json`, `head-recovered-summary.json`, `results/head-envtest-restart-policy.log` |
| B1 | A role-observation error retains fresh child restart-budget evidence and appends the incomplete observation | Initially reproduced as `Unknown/ObservationIncomplete`; the contract test now passes on `ba5ce87f` | Fixed in `7f7a1f4a`, verified on latest head | `results/head-b1-contract-red.log`, `results/ba5-b1-contract-green.json` |
| D1 | KEP precedence agrees with the residual-reason implementation | The code block places `RestartBudget` directly after `Configuration`, while the surrounding text puts it below operation blockers, activities, and pause | Confirmed, minor | `keps/502-workload-status-model/README.md:200` |
| P1 | Initial RI Degraded carries its generation | `observedGeneration` was absent on base and the earlier PR head; latest code sets it for every budget condition | Fixed in `ba5ce87f` | `results/live-pr650-live-1797337623-071c6cf6d59e3529/base-exhausted-ri.json`, latest `pkg/reconciler/roleinstance/sync/restart_budget.go` |
| D2 | Release guidance names an actual target | `ecf70f59` reverts the release-guide paragraph, resolving the stale v0.9.0 wording found in the first round | Fixed during review | `f417bdd7..ecf70f59` diff |
| B2 | Runtime-fact read failure must not hide a higher-priority child blocker | `b5cd8c51` computes confirmed observed blockers before budget retention; PermissionDenied wins | Fixed on latest head | `results/ba5-b2-b3-contract-red.log` (negative control) |
| B3 | Unclassified own failure must not hide a higher-priority child blocker | `b5cd8c51` computes the documented family precedence before the childBlocker fallback; PermissionDenied wins | Fixed on latest head | `results/ba5-b2-b3-contract-red.log` (negative control) |
| B4 | A claimability failure must not become dependency-gated clearance | A foreign RIS on the dependent role plus an owned Degraded=False sibling produces RBG Degraded=False/AsExpected instead of Unknown/ObservationIncomplete | Confirmed on `b5cd8c51` | `results/b5cd-b4-contract-red.log` |

P1 existed in the merge-base implementation of `setBudgetCondition`. The latest head sets `ObservedGeneration` for every budget condition type, so no separate follow-up is needed for it.

D2 is fixed by the latest documentation-only commit. The PR body still lists release-note guidance in its Modifications and Special notes sections, so an optional description cleanup remains.

## B1 mechanism and fix

`reportRoleObservationError` collects current RIS observations but ignores their read result and does not refresh `entryBlockers.child`. It calls `recordRBGObservationError` only with the controller-owned blocker. Since `RestartBudgetExceeded` is deliberately excluded from that own-blocker set, a capacity or rollout-read error replaces the child-derived condition with `Unknown/ObservationIncomplete`.

The additive test creates two owned RIS objects with current-generation restart-budget `Progressing` and `Degraded` conditions. On the unmodified head it fails with:

```text
fresh child restart-budget evidence was erased: Status:Unknown, Reason:ObservationIncomplete
```

The proposed fix is to refresh entry child evidence from the collected observations and read error, then retain it with `childDerivedBlockerForObservationFailure` under the same precedence used by `updateRBGWorkloadConditions`. Otherwise, keep the existing own-blocker/Unknown behavior. A temporary application of that fix made the test pass. The fix was reverted, and `results/production-diff-after-harness-bites.log` confirms that the production file has no residual diff.

This issue was also raised in existing threads `discussion_r4927450533` and `discussion_r4927581038`. A future GitHub response should add this reproduction to the existing thread instead of opening another one.

## Live run details

- Kubernetes server: v1.37.2, with real kubelet/container lifecycle.
- Namespace: `pr650-live-1797337623-071c6cf6d59e3529`, created with an ownership token and deleted with a UID precondition. No CRD or webhook configuration was changed.
- Both controllers logged seven `Starting workers` lines and zero `Failed to watch` lines. Their caches were restricted to the test namespace. ClusterEngineRuntimeProfiles were limited to an empty per-run label selection.
- Initial Pod UIDs: `2fbf45e5-ef37-48c1-a007-4e627b978361`, `db2621c8-a70e-4596-b914-7457482fda9a`.
- Replacement Pod UIDs: `34484a1d-346b-4c45-bf24-227896bb79ac`, `b3afd872-8870-445d-b0ee-ea455734c7fd`. There is no overlap.
- `teardown.log` records successful namespace deletion. A final cluster read returned no RoleBasedGroups, RoleInstanceSets, or RoleInstances.
- Preflight found no target-cluster controller, lease, webhook, foreign verification namespace, or RBG. It could not inspect two `/manager` processes owned by another local UID, so the result is incomplete. Those processes were left untouched; the target cluster had no corresponding lease or RBG objects.
- The first attempt used a global namespace selector without the required cluster-scope exemptions. It was stopped before any RIS was created, and its namespace and process were removed. The successful run uses the repository's current scoping recipe with Node, CRD, and profile exemptions.

## Other checks

| Check | Result | Artifact |
| --- | --- | --- |
| Existing unit suites on base | Pass | `results/base-unit-suites.log` |
| Existing unit suites on PR head, excluding the intentional B1 failure | Pass | `results/head-existing-unit-suites.log` |
| Full `restart_policy` envtest package | Pass in 366.499s | `results/head-envtest-restart-policy.log` |
| Focused RBG affinity envtest | Pass in 15.460s | `results/head-envtest-rbg-affinity.log` |
| Historical stale-generation and establishment regressions | Pass | `results/head-historical-regressions.log` |
| Vendor build and package listing | Pass | `results/head-vendor-packages.log` |
| `scripts/re-verify.sh` on `b5cd8c51` | B1/A1/B2/B3=`FIXED`; B4=`STILL-BROKEN` | `results/b5cd-b4-contract-red.log`, `results/reverify/integration.out` |

At `ba5ce87f`, all CI checks were green at the latest read. I did not rerun the complete envtest/e2e matrix, `make lint`, or the cluster-wide upgrade suite locally. The upgrade suite is inappropriate for this shared cluster because it deletes CRDs during teardown.

## Continuing after the fix

1. Fetch `verify/pr650-restart-budget-status-codex` from `https://github.com/cheyang/rbg`.
2. From that branch, run `bash docs/verification/pr650-restart-budget-status-codex/scripts/re-verify.sh` with no ref. It fetches the current PR head from `manifest.pr`, grafts the harness, and evaluates B1 and A1 with contract polarity. B1 must change from `STILL-BROKEN` to `FIXED`.
3. Review the printed `.last-reviewed..head` delta, then commit the advanced `.last-reviewed` marker.
4. For live re-verification, create a base worktree with `git worktree add --detach ../rbg-pr650-base 4f728fa76be2ec743ee2cfe1d0030bab2406525e` and set `PR650_BASE_DIR` to it. Set `KUBECONFIG` and run the three live scripts. The teardown script runs automatically; `scripts/99-teardown.sh` can also be called directly.
5. The live scripts require `kubectl`, `jq`, `curl`, Go, and the repository's `.agents/skills/rbg-conventions/scripts/cluster-preflight.sh`. Review any preflight exit 2 instead of automatically allowing it. `PR650_ALLOW_INCOMPLETE_PREFLIGHT=1` is specific to the two documented unreadable processes on this machine.

### Kickoff prompt for a fresh agent

```text
Continue verification of https://github.com/sgl-project/rbg/pull/650 from branch
verify/pr650-restart-budget-status-codex on https://github.com/cheyang/rbg.
Read docs/verification/pr650-restart-budget-status-codex/README.md and
verify-manifest.json. Run scripts/re-verify.sh with no ref, review the delta from
.last-reviewed, and expect B1 to become FIXED while A1 stays green. If a real
cluster is available, repeat the scoped live A/B using KUBECONFIG and the base
worktree described in the README. Clean up only owned resources, do not publish
GitHub comments without explicit approval, and do not modify production code in
the verification branch.
```
