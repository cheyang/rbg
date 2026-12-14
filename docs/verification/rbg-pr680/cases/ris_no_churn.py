#!/usr/bin/env python3
import hashlib, json, os, shutil, socket, subprocess, sys, time, urllib.request

def run(args, cwd=None, env=None, timeout=None):
    return subprocess.run(args, cwd=cwd, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close(); return port

def scope_and_build(worktree, binary, namespace, log):
    source = os.path.join(os.path.dirname(binary), "src-"+os.path.basename(binary))
    if os.path.exists(source):
        shutil.rmtree(source)
    os.makedirs(source)
    subprocess.run(["cp", "-a", worktree+"/.", source], check=True)
    path = os.path.join(source, "cmd/rbgs/main.go")
    original = open(path).read()
    # Detach the hardlink before editing the review-only copy.
    os.unlink(path)
    open(path, "w").write(original)
    s = original.replace('corev1 "k8s.io/api/core/v1"\n\t"k8s.io/apimachinery/pkg/labels"',
                         'corev1 "k8s.io/api/core/v1"\n\t"k8s.io/apimachinery/pkg/fields"\n\t"k8s.io/apimachinery/pkg/labels"', 1)
    start = s.index("func cacheOptions() cache.Options {")
    pos = s.index("\treturn cache.Options{", start)
    s = s[:pos] + s[pos:].replace("\treturn cache.Options{", "\topts := cache.Options{", 1)
    start = s.index("func cacheOptions() cache.Options {")
    end = s.index("\n\t}\n}\n", start)
    insert = "\n\t}\n\t// REVIEW-ONLY shared-cluster scope. Never include this patch in the harness branch.\n\topts.DefaultFieldSelector = fields.OneTermEqualSelector(\"metadata.namespace\", \"%s\")\n\treturn opts\n}\n" % namespace
    s = s[:end] + insert + s[end+len("\n\t}\n}\n"):]
    lines = []
    for line in s.splitlines():
        lines.append(line)
        if "\t\t\t&corev1.ConfigMap{}:" in line:
            lines.append("\t\t\t// Never observe or write real cluster-scoped profiles in this review build.")
            lines.append("\t\t\t&workloadsv1alpha2.ClusterEngineRuntimeProfile{}: {Field: fields.OneTermEqualSelector(\"metadata.name\", \""+namespace+"-disabled\")},")
    open(path, "w").write("\n".join(lines)+"\n")
    proc = run(["gofmt", "-w", path], source)
    if proc.returncode:
        raise RuntimeError(proc.stdout)
    proc = run(["go", "build", "-buildvcs=false", "-o", binary, "./cmd/rbgs"], source)
    log.write(proc.stdout)
    if proc.returncode:
        raise RuntimeError("go build failed in "+source)

def start(binary, port, log_path, pid_path):
    log = open(log_path, "a")
    proc = subprocess.Popen([binary, "--enable-webhooks=none", "--leader-elect=false", "--metrics-bind-address=0",
                             "--health-probe-bind-address=:%d" % port], stdout=log, stderr=subprocess.STDOUT)
    open(pid_path, "w").write(str(proc.pid))
    for _ in range(90):
        if proc.poll() is not None:
            raise RuntimeError("controller exited early; see "+log_path)
        try:
            with urllib.request.urlopen("http://127.0.0.1:%d/healthz" % port, timeout=1) as response:
                if response.status == 200:
                    return proc
        except Exception:
            time.sleep(1)
    raise RuntimeError("controller health timeout; see "+log_path)

def stop(proc, pid_path):
    try:
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=30)
            except subprocess.TimeoutExpired:
                proc.kill(); proc.wait()
    finally:
        if os.path.exists(pid_path):
            os.unlink(pid_path)

def main():
    target = os.environ["AC_TARGET_WORKTREE"]
    target_name = os.environ["AC_TARGET"]
    out = os.environ["AC_OUTPUT_DIR"]
    package = os.environ["AC_PACKAGE_ROOT"]
    ns = os.environ["AC_NAMESPACE"]
    os.makedirs(out, exist_ok=True)
    manifest = json.load(open(os.path.join(package, "verify-manifest.json")))
    revisions = manifest["revisions"]
    wt_list = run(["git", "-c", "safe.directory="+target, "worktree", "list", "--porcelain"], target)
    paths, current = {}, None
    for line in wt_list.stdout.splitlines():
        if line.startswith("worktree "):
            current = line.split(" ", 1)[1]
        elif line.startswith("HEAD ") and current:
            sha = line.split(" ", 1)[1]
            if sha in (revisions["baseSha"], revisions["headSha"]):
                paths[sha] = current
            current = None
    base_wt = paths.get(revisions["baseSha"])
    head_wt = paths.get(revisions["headSha"])
    if not base_wt or not head_wt:
        return 2, {"assertions": [], "message": "base/head worktrees not found: "+wt_list.stdout}
    procs = []
    binary_paths = [os.path.join(out, "rbgs-base"), os.path.join(out, "rbgs-head")]
    try:
        base_bin = binary_paths[0]
        with open(os.path.join(out, "build.log"), "a") as log:
            scope_and_build(base_wt, base_bin, ns, log)
        base = start(base_bin, free_port(), os.path.join(out, "base-controller.log"), os.path.join(out, "base.pid"))
        procs.append((base, os.path.join(out, "base.pid")))
        scripts = os.path.join(base_wt, ".agents/skills/rbg-conventions/scripts")
        env = dict(os.environ, RBG_VERIFY_STATE_DIR=os.path.join(out, "state"))
        apply = run([os.path.join(scripts, "rbg-fixtures.sh"), "apply", "-n", ns, "--image", "busybox:1.36", "--wait", "420"], env=env, timeout=480)
        open(os.path.join(out, "fixtures-apply.log"), "w").write(apply.stdout)
        if apply.returncode:
            return 2, {"assertions": [], "message": "fixtures did not become ready: "+apply.stdout}
        before = os.path.join(out, "before.txt")
        proc = run([os.path.join(scripts, "rbg-snapshot.sh"), "-n", ns, "--settle", "20", "--timeout", "180"], env=env, timeout=240)
        open(before, "w").write(proc.stdout)
        if proc.returncode or len(proc.stdout.splitlines()) < 300:
            return 2, {"assertions": [], "message": "invalid before snapshot: "+proc.stdout}
        stop(base, os.path.join(out, "base.pid")); procs.pop()
        if target_name == "head":
            head_bin = binary_paths[1]
            with open(os.path.join(out, "build.log"), "a") as log:
                scope_and_build(head_wt, head_bin, ns, log)
            controller = start(head_bin, free_port(), os.path.join(out, "head-controller.log"), os.path.join(out, "head.pid"))
            binary_label = "base->head"
        else:
            controller = start(base_bin, free_port(), os.path.join(out, "base-controller-restart.log"), os.path.join(out, "base.pid"))
            binary_label = "base restart"
        procs.append((controller, os.path.join(out, "head.pid" if target_name == "head" else "base.pid")))
        after = os.path.join(out, "after.txt")
        proc = run([os.path.join(scripts, "rbg-snapshot.sh"), "-n", ns, "--settle", "20", "--timeout", "180"], env=env, timeout=240)
        open(after, "w").write(proc.stdout)
        if proc.returncode or len(proc.stdout.splitlines()) < 300:
            return 2, {"assertions": [], "message": "invalid after snapshot: "+proc.stdout}
        compare = run([os.path.join(scripts, "rbg-compare.sh"), before, after], env=env)
        if compare.returncode:
            return 1, {"assertions": [{"assertionId": "A1", "status": "fail", "actual": compare.stdout}], "message": "workload churn detected"}
        digest = hashlib.sha256()
        for binary in ([base_bin, head_bin] if target_name == "head" else [base_bin]):
            digest.update(open(binary, "rb").read())
        return 0, {"assertions": [
            {"assertionId": "A1", "status": "pass", "actual": compare.stdout.strip()},
            {"assertionId": "A2", "status": "pass", "actual": "%d stable snapshot records compared across %s" % (len(open(after).read().splitlines()) - 1, binary_label)},
        ], "message": "RIS-only workloads remained unchanged",
        "subjectArtifacts": [{"name": "namespace-scoped-rbgs-binaries", "digest": "sha256:"+digest.hexdigest(), "buildSource": "go build ./cmd/rbgs with review-only namespace scope"}]}
    except Exception as exc:
        return 2, {"assertions": [], "message": str(exc)}
    finally:
        for proc, pid_path in procs:
            stop(proc, pid_path)
        # The digest is the evidence; the >80MB binaries are not artifacts.
        for binary in binary_paths:
            if os.path.exists(binary):
                os.unlink(binary)

code, result = main()
if code == 0:
    cleanup = subprocess.run([sys.executable, os.path.join(os.environ["AC_PACKAGE_ROOT"], "cases/tc3_cleanup.py")])
    if cleanup.returncode:
        code, result = 2, {"assertions": [], "message": "namespace cleanup failed"}
with open(os.environ["AC_RESULT_FILE"], "w") as f:
    json.dump(result, f)
print(json.dumps(result, indent=2))
sys.exit(code)
