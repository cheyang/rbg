# Acceptance package: rbg-pr680

PR: https://github.com/sgl-project/rbg/pull/680

This package pins the acceptance contract for the PR above: problem, root
causes, solution assessment, author-test audit, acceptance criteria, regression
risks, environments and executable test cases (`verify-manifest.json`), plus
the evidence produced by executing that contract (`results/<run-id>/`).

## Workflow

1. Fill the manifest until `validate_acceptance.py plan` exits 0.
2. Execute: `run_acceptance.py run verify-manifest.json --package-root . --target-repo <clone>`
3. Render: `render_acceptance_report.py render verify-manifest.json results --package-root .`
4. Gate: `validate_acceptance.py gate verify-manifest.json results --package-root . --current-head ... --current-base ... --current-harness ... --current-harness-repository owner/repo`
5. Publish (orchestrator): attach this package to the review's publication
   plan — `run_github_review_workflow.py plan --review-id <id> ... --acceptance-package <this dir>`.
   The publish guard independently re-runs the gate above at publish time and
   only a current attested PASS allows an APPROVE; a review-only plan cannot
   approve at all.

A clean run is an internal observation until PR-2b trusted provenance exists;
the public gate stays BLOCKED without it.
