#!/usr/bin/env python3
import os, subprocess
out = os.environ["AC_OUTPUT_DIR"]
ns = os.environ["AC_NAMESPACE"]
for name in ("base", "head"):
    pid_file = os.path.join(out, name+".pid")
    if os.path.exists(pid_file):
        pid = open(pid_file).read().strip()
        if pid:
            try:
                cmdline = open("/proc/"+pid+"/cmdline", "rb").read().replace(b"\x00", b" ")
            except OSError:
                cmdline = b""
            if out.encode() in cmdline and (b"rbgs-base" in cmdline or b"rbgs-head" in cmdline):
                subprocess.run(["kill", pid], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.unlink(pid_file)
env = dict(os.environ, RBG_VERIFY_STATE_DIR=os.path.join(out, "state"))
script = os.path.join(os.environ["AC_TARGET_WORKTREE"], ".agents/skills/rbg-conventions/scripts/rbg-fixtures.sh")
state_dir = os.path.join(out, "state")
if os.path.isdir(state_dir) and any(os.path.isfile(os.path.join(state_dir, f)) for f in os.listdir(state_dir)):
    proc = subprocess.run([script, "delete", "-n", ns], env=env)
    raise SystemExit(proc.returncode)
probe = subprocess.run(["kubectl", "get", "ns", ns, "--ignore-not-found", "-o", "name"], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
raise SystemExit(0 if probe.returncode == 0 and not probe.stdout.strip() else 1)
