# Shared Kubernetes environment

- KUBECONFIG is supplied only by the runner environment; no credentials are stored here.
- Every live case uses the runner-assigned `rbg680ac-*` namespace.
- CRD replacement checks use `--dry-run=server` only.
- No CRD replace/delete, clusterRole mutation, or other cluster-scoped write is allowed.
- Local controllers use namespace field selectors and a nonexistent ClusterEngineRuntimeProfile name selector.
