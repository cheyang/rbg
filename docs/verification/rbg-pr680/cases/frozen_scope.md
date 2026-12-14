# Frozen snapshot scope regression

Runs the scoped comparison on base and head, then checks out broken intermediate commit `ba091362` as a revert control. The mixed-scope caller must fail with `RoleBasedGroup "up-standalone" appeared`; the symmetric control must pass. The temporary worktree is removed.
