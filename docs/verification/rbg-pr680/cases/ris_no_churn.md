# RIS-only controller no-churn regression

Builds review-only, namespace-scoped controller binaries. The base cell proves a same-build restart is stable. The head cell creates the RBG fixtures with the base binary and swaps to head. RBG conventions snapshot/compare covers revisions, object identities, Pod metadata, restarts, Services, and endpoints. Namespace deletion uses the fixture token and UID guard.
