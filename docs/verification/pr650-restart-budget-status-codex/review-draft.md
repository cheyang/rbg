# Draft review for PR #650

## Verdict

REQUEST_CHANGES. `reportRoleObservationError` still drops a current child-derived restart-budget blocker when role capacity or rollout observation fails. I reproduced it on `f417bdd7ffe0de7ac975dc482c25c9a7d38ae897`; `scripts/re-verify.sh` reports the same `STILL-BROKEN` result on current head `ecf70f59aa0490f8f2d5602d1cc8b8db15b91dce`.

## Problem being solved

Issue #630 originally reported `Progressing=True/Recovering` at RI, RIS, and RBG after restart-budget exhaustion. The current merge-base already includes #637, so the live base result is different: RI reports `GroupRestartBudgetExceeded`, RIS reports `InstancesNotReady`, and RBG reports `RolesNotReady`. The parent-level propagation gap is still present, and the PR addresses it.

On the PR controller, both parents report `RestartBudgetExceeded`. After `recover=true`, both old Pods are replaced and all three levels return to current-generation `False/Converged`.

## Findings

| ID | Severity | Location | Finding and concrete fix | Evidence |
| --- | --- | --- | --- | --- |
| B1 | Major / Should | `internal/controller/workloads/rolebasedgroup_progressing.go:289` | This error path ignores the collected child observations and retains only `entryBlockers.own`. A rollout-read failure therefore replaces `RestartBudgetExceeded=True` with `Unknown/ObservationIncomplete`, even when both fresh RIS reads still confirm exhaustion. Refresh `entryBlockers.child` and retain it with `childDerivedBlockerForObservationFailure`, using the same precedence as `updateRBGWorkloadConditions`. Add the supplied regression test. | Unit reproduction, introduced by this PR. Already raised in `discussion_r4927450533` and `discussion_r4927581038`; reply to the existing thread rather than duplicating it. |
| D1 | Minor | `keps/502-workload-status-model/README.md:202` | The precedence block places `RestartBudget` immediately after `Configuration`, contradicting the new residual-reason text and the implementation. Move it below operation blockers, activity, and pause, or rewrite the block to separate blocker precedence from the residual budget reason. | Direct documentation review, introduced by this PR. |
| P1 | Pre-existing follow-up | `pkg/reconciler/roleinstance/sync/restart_budget.go:126` | A newly written RI `Degraded` condition has no `observedGeneration`. The live base and PR objects both omitted it. Set it for every budget condition type in a separate fix. | Live A/B and base code. This is not introduced by the PR and should not gate it. |

The stale v0.9.0 release guidance found in the first round was fixed by `ecf70f59`, which reverts that paragraph. The PR body still mentions the removed guidance in Modifications and Special notes; updating the description would be an optional cleanup.

## Assessment of existing review points

| Point | Assessment |
| --- | --- |
| Observation-error retention at `reportRoleObservationError` | Agree with the diagnosis and proposed fix. My test fails on the unmodified head and passes with the temporary fix described above. I would keep it merge-blocking because it violates the PR's own condition-retention contract. |
| Initial Degraded `observedGeneration` | Diagnosis confirmed, but the same behavior exists on the merge-base. Treat it as a follow-up, not a new PR regression. |
| Release-note target wording | Fixed by the latest revert. Only the PR-description cleanup remains optional. |
| Dead `rbgBlockerFamilyRank(entryBlockers.child.Reason)` comparison | Agree, nit. The reason is intentionally absent from that priority list, so `entryBlockers.own == nil` expresses the actual rule more clearly. |
| RIS message sample limit | Partly agree. The output is deterministic and bounded by at most 100 valid Kubernetes names, but the comment references an API message limit that the custom RIS condition schema does not declare. Rewording or using the existing five-name summary would improve it; this is optional. |
| Historical stale-generation, never-written RI, establishment, ownership, and suffix-retention findings | The current code has the corresponding guards and regression tests. Focused tests pass, including the two-write establishment case. |
| Vendor metadata concern | Retracted correctly in the existing thread. On the current head, `go build -mod=vendor ./cmd/cli` and `go list -mod=vendor ./...` pass; the PR does not change `go.mod`, `go.sum`, or `vendor/modules.txt`. |
| Earlier live recovery result | Confirmed on the current head with a real container exit and controller swap. Details and raw objects are in `README.md`. |

## What looks solid

The generation checks prevent stale child conditions from proving current progress. RIS ownership observation now uses the same claimability rule as reconciliation. Restart-budget evidence is recomputed from children instead of being retained as controller-owned history, and the recovery path clears the budget-owned RI conditions. The RIS and RBG messages are deterministic and bounded.

The change fits the existing KEP-502 model: RI owns the exhaustion fact, RIS/RBG aggregate it, and `Degraded` remains the alerting condition. The extra entry-evidence machinery needs the B1 fix so every observation-error path follows that contract.

## Verification

- Existing unit suites pass on base and on the PR head, excluding the intentional B1 contract failure.
- `restart_policy` envtest passes in 366.499s.
- The focused RBG affinity envtest passes in 15.460s.
- Historical establishment and stale-generation regression tests pass.
- On Kubernetes v1.37.2, base produced RI=`GroupRestartBudgetExceeded`, RIS=`InstancesNotReady`, RBG=`RolesNotReady`; the PR produced `RestartBudgetExceeded` at both parents.
- `recover=true` replaced both initial Pod UIDs with two new UIDs and restored RI/RIS/RBG to current-generation `False/Converged`. The owned test namespace was deleted afterward.
- CI was green at `f417bdd7`. At `ecf70f59`, lint, unit, and build are green; the remaining envtest/e2e jobs are still running at draft time. I did not rerun the full envtest/e2e matrix, lint, or the CRD-deleting upgrade suite locally.

The verification harness, raw objects, logs, and rerun instructions are in `docs/verification/pr650-restart-budget-status-codex/` on `verify/pr650-restart-budget-status-codex` at `https://github.com/cheyang/rbg`.

## Status

Draft only. Nothing has been published to GitHub. B1 already has an open thread, so a later approved response should add this evidence there. The latest revert fixes the release-guide issue, although its existing thread is still open and can be resolved by the author. No duplicate inline comments are proposed.
