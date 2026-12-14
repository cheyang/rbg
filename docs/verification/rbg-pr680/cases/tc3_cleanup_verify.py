#!/usr/bin/env python3
import os, subprocess
ns = os.environ["AC_NAMESPACE"]
proc = subprocess.run(["kubectl", "get", "ns", ns, "--ignore-not-found", "-o", "name"], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
if proc.returncode == 0 and not proc.stdout.strip():
    print("namespace absent:", ns)
    raise SystemExit(0)
print("namespace still present or indeterminate:", ns, proc.stdout)
raise SystemExit(1)
