# Draft review for PR #650

## Verdict

REQUEST_CHANGES. B1 is fixed on `ba5ce87f9c10fb9b523f49aaf3ddbef8d6b878f5`, but two new precedence contract tests reproduce `RestartBudgetExceeded` masking a higher-priority `PermissionDenied`. The current results are `B1=FIXED`, `A1=FIXED`, `B2=STILL-BROKEN`, and `B3=STILL-BROKEN`.

## Problem being solved

Issue #630 originally reported `Progressing=True/Recovering` at RI, RIS, and RBG after restart-budget exhaustion. The current merge-base already includes #637, so the live base result is different: RI reports `GroupRestartBudgetExceeded`, RIS reports `InstancesNotReady`, and RBG reports `RolesNotReady`. The parent-level propagation gap is still present, and the PR addresses it.

On the PR controller, both parents report `RestartBudgetExceeded`. After `recover=true`, both old Pods are replaced and all three levels return to current-generation `False/Converged`.

## Findings

| ID | Severity | Location | Finding and concrete fix | Evidence |
| --- | --- | --- | --- | --- |
| B1 | Fixed | `internal/controller/workloads/rolebasedgroup_progressing.go` | `7f7a1f4a` refreshes `entryBlockers.child` and retains it through `reportRoleObservationError`. The contract test and the author's new regression tests pass on `ba5ce87f`. | Verified by `scripts/re-verify.sh`: `B1=FIXED`. |
| D1 | Minor | `keps/502-workload-status-model/README.md:202` | The precedence block places `RestartBudget` immediately after `Configuration`, contradicting the new residual-reason text and the implementation. Move it below operation blockers, activity, and pause, or rewrite the block to separate blocker precedence from the residual budget reason. | Direct documentation review, introduced by this PR. |
| B2 | Major / Should | `internal/controller/workloads/rolebasedgroup_progressing.go:228` | A runtime-fact read failure takes the retained-budget early return without consulting higher-priority blockers from successful RIS reads. With one RIS reporting PermissionDenied and another reporting budget exhaustion, a CoordinatedPolicy timeout returns RestartBudgetExceeded. Compute confirmed blockers from the successful observations before retaining the residual budget fact. | Unit reproduction on `ba5ce87f`; see `results/ba5-b2-b3-contract-red.log`. |
| B3 | Major / Should | `internal/controller/workloads/rolebasedgroup_progressing.go:427` | An unclassified own operation error replaces the condition with the child budget fact even when every RIS read succeeds and one reports PermissionDenied. Run the documented family-precedence computation first and use the budget fact only when no higher-priority confirmed blocker is available. | Unit reproduction on `ba5ce87f`; see `results/ba5-b2-b3-contract-red.log`. |
| P1 | Fixed | `pkg/reconciler/roleinstance/sync/restart_budget.go` | A newly written RI `Degraded` condition previously omitted `observedGeneration`. Latest code sets it for every budget condition type. | Previously reproduced on base and the earlier PR head; fixed in `ba5ce87f`. |

The stale v0.9.0 release guidance found in the first round was fixed by `ecf70f59`, which reverts that paragraph. The PR body still mentions the removed guidance in Modifications and Special notes; updating the description would be an optional cleanup.

## Assessment of existing review points

| Point | Assessment |
| --- | --- |
| Observation-error retention at `reportRoleObservationError` | Fixed in `7f7a1f4a` and verified on `ba5ce87f`: the independent contract test passes. |
| Initial Degraded `observedGeneration` | Fixed in `ba5ce87f` for every budget condition type. |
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
- On `ba5ce87f`, `scripts/re-verify.sh` reports `B1=FIXED`, `A1=FIXED (pass=2)`, and `RESULT: all findings fixed`.
- All CI checks were green at the latest read of `ba5ce87f`. I did not rerun the full envtest/e2e matrix, lint, or the CRD-deleting upgrade suite locally.
- Follow-up precedence verification on `ba5ce87f`: B1 and A1 pass, B2 and B3 fail. Raw output: `results/ba5-b2-b3-contract-red.log`.

The verification harness, raw objects, logs, and rerun instructions are in `docs/verification/pr650-restart-budget-status-codex/` on `verify/pr650-restart-budget-status-codex` at `https://github.com/cheyang/rbg`.

## Status

Draft only. Two B1 reproduction notes were posted to the existing thread on 2026-12-15. B2/B3 evidence was posted to their existing threads on 2026-12-16 (`discussion_r4942865650`, `discussion_r4942867653`). No standalone review verdict has been published. The release-guide issue is fixed, although its existing thread remains open and can be resolved by the author.
