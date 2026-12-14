# CRD cutoff premise and acceptance

Runs `kubectl replace --dry-run=server` against the real API server for all four dual-version CRDs. It asserts v1alpha1 is unserved/non-storage, v1alpha2 is served/storage, the legacy Instance/InstanceSet manifests are absent, and live resourceVersions do not change. The base is expected to fail the cutoff assertions; head must pass.
