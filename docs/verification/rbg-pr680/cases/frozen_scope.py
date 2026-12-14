#!/usr/bin/env python3
import json, os, shutil, subprocess, sys
BUGGY = "ba09136235e62eca61512185a09e10a68609c993"
TEST_NAME = "TestRBG680FrozenSnapshotScope"

def run(args, cwd, log):
    proc = subprocess.run(args, cwd=cwd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log.write("$ %s\n%s\n" % (" ".join(args), proc.stdout))
    return proc

def main():
    target = os.environ["AC_TARGET_WORKTREE"]
    out = os.environ["AC_OUTPUT_DIR"]
    package = os.environ["AC_PACKAGE_ROOT"]
    os.makedirs(out, exist_ok=True)
    test_src = os.path.join(package, "cases/frozen_snapshot_acceptance_test.go")
    test_rel = "test/e2e/upgrade/frozen_snapshot_acceptance_test.go"
    log_path = os.path.join(out, "frozen-scope.log")
    source = os.path.join(out, "current-source")
    if os.path.exists(source):
        shutil.rmtree(source)
    os.makedirs(source)
    subprocess.run(["cp", "-a", target+"/.", source], check=True)
    with open(log_path, "w") as log:
        shutil.copyfile(test_src, os.path.join(source, test_rel))
        tc_id = os.environ.get("AC_TEST_CASE_ID", "")
        target_name = os.environ.get("AC_TARGET", "")
        if tc_id == "TC4" and target_name == "base":
            # The author test did not exist on the merge-base. The base cell is
            # explicitly the revert-control execution, not a claim that the
            # author test ran on the merge-base.
            pass
        else:
            current = run(["go", "test", "-buildvcs=false", "./test/e2e/upgrade", "-run", "^"+TEST_NAME+"$", "-count=1", "-v"], source, log)
            if current.returncode:
                return 2, {"assertions": [], "message": "current target test failed/harness error; inspect "+log_path}
        if tc_id == "TC5":
            result = {"assertions": [{"assertionId": "A1", "status": "pass", "actual": "base/head symmetric comparison passed"}], "message": "frozen scope regression passed"}
            return 0, result
        buggy_dir = os.path.join(out, "buggy")
        os.makedirs(buggy_dir)
        archive = subprocess.run(["git", "-c", "safe.directory="+target, "archive", "--format=tar", BUGGY], cwd=target,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if archive.returncode:
            return 2, {"assertions": [], "message": "cannot read buggy control: "+archive.stderr.decode("utf-8", "replace")}
        extract = subprocess.run(["tar", "-xf", "-", "-C", buggy_dir], input=archive.stdout,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if extract.returncode:
            return 2, {"assertions": [], "message": "cannot unpack buggy control: "+extract.stdout.decode("utf-8", "replace")}
        try:
            shutil.copyfile(test_src, os.path.join(buggy_dir, test_rel))
            bad = run(["go", "test", "-buildvcs=false", "./test/e2e/upgrade", "-run", "^"+TEST_NAME+"$", "-count=1", "-v"], buggy_dir, log)
            if bad.returncode == 0:
                return 1, {"assertions": [{"assertionId": "A1", "status": "fail", "actual": "broken intermediate caller unexpectedly passed"}], "message": "revert control did not bite"}
            if "up-standalone" not in bad.stdout:
                return 2, {"assertions": [], "message": "broken control failed for an unrelated reason: "+bad.stdout}
            if tc_id == "TC4" and target_name == "base":
                result = {"assertions": [{"assertionId": "A1", "status": "fail", "actual": "ba091362 mixed-scope caller fails with up-standalone appeared"}, {"assertionId": "A2", "status": "pass", "actual": "revert control executed and removed"}], "message": "expected revert-control target failure"}
                return 1, result
        finally:
            shutil.rmtree(buggy_dir)
        result = {"assertions": [
            {"assertionId": "A1", "status": "pass", "actual": "base/head scoped comparisons pass; ba091362 mixed-scope control fails with up-standalone appeared"},
            {"assertionId": "A2", "status": "pass", "actual": "broken control was removed; current worktree test passed"},
        ], "message": "frozen snapshot regression and revert control passed"}
    return 0, result

code, result = main()
with open(os.environ["AC_RESULT_FILE"], "w") as f:
    json.dump(result, f)
print(json.dumps(result, indent=2))
sys.exit(code)
