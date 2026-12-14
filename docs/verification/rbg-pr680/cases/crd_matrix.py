#!/usr/bin/env python3
import hashlib, json, os, subprocess, sys
NAMES = ["rolebasedgroups", "rolebasedgroupsets", "rolebasedgroupscalingadapters", "clusterengineruntimeprofiles"]

def run(args, cwd=None):
    return subprocess.run(args, cwd=cwd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

def main():
    target = os.environ["AC_TARGET_WORKTREE"]
    out = os.environ["AC_OUTPUT_DIR"]
    os.makedirs(out, exist_ok=True)
    records, failures, mutation_failures = [], [], []
    for name in NAMES:
        path = os.path.join(target, "config/crd/bases/workloads.x-k8s.io_"+name+".yaml")
        crd = name + ".workloads.x-k8s.io"
        before = run(["kubectl", "get", "crd", crd, "-o", "jsonpath={.metadata.resourceVersion}"])
        if before.returncode:
            return 2, {"assertions": [], "message": before.stdout}
        proc = run(["kubectl", "replace", "--dry-run=server", "-f", path, "-o", "json"])
        after = run(["kubectl", "get", "crd", crd, "-o", "jsonpath={.metadata.resourceVersion}"])
        if proc.returncode or after.returncode:
            return 2, {"assertions": [], "message": proc.stdout + after.stdout}
        doc = json.loads(proc.stdout)
        versions = {v["name"]: v for v in doc["spec"]["versions"]}
        old, new = versions["v1alpha1"], versions["v1alpha2"]
        cutoff = (not old["served"] and not old["storage"] and new["served"] and new["storage"])
        if not cutoff:
            failures.append(name+": v1alpha1 served/storage=%s/%s, v1alpha2 served/storage=%s/%s" % (
                old["served"], old["storage"], new["served"], new["storage"]))
        unchanged = before.stdout == after.stdout
        if not unchanged:
            mutation_failures.append(name+": %s -> %s" % (before.stdout, after.stdout))
        records.append({"name": name, "cutoff": cutoff, "liveResourceVersionUnchanged": unchanged,
                        "before": before.stdout, "after": after.stdout})
    legacy_missing = all(not os.path.exists(os.path.join(target, "config/crd/bases/workloads.x-k8s.io_"+n+".yaml"))
                         for n in ("instances", "instancesets"))
    legacy_actual = "both Instance and InstanceSet manifests are absent" if legacy_missing else "one or both legacy manifests still exist"
    assertions = [
        {"assertionId": "A1", "status": "fail" if failures else "pass",
         "actual": "; ".join(failures) if failures else "all four dual-version CRDs are v1alpha2-only served/storage"},
        {"assertionId": "A2", "status": "pass" if legacy_missing else "fail", "actual": legacy_actual},
        {"assertionId": "A3", "status": "fail" if mutation_failures else "pass",
         "actual": "; ".join(mutation_failures) if mutation_failures else "all live resourceVersions stayed unchanged"},
    ]
    with open(os.path.join(out, "crd-matrix.json"), "w") as f:
        json.dump({"records": records, "legacyManifestsAbsent": legacy_missing}, f, indent=2)
    digest = hashlib.sha256()
    for name in NAMES:
        digest.update(open(os.path.join(target, "config/crd/bases/workloads.x-k8s.io_"+name+".yaml"), "rb").read())
    result = {"assertions": assertions, "message": "real API-server server-side dry-run replacement; no live CRD mutation",
              "subjectArtifacts": [{"name": "dual-version-crd-bundle", "digest": "sha256:"+digest.hexdigest(), "buildSource": "target config/crd/bases"}]}
    return (1 if failures or not legacy_missing or mutation_failures else 0), result

code, result = main()
with open(os.environ["AC_RESULT_FILE"], "w") as f:
    json.dump(result, f)
print(json.dumps(result, indent=2))
sys.exit(code)
