"""Exercise the disposable appliance directly. It must enforce its own restrictions."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile

app = Path(sys.argv[1]).resolve() / "Contents/MacOS"
with tempfile.TemporaryDirectory() as scratch:
    root = Path(scratch)
    instances = []
    try:
        for name in ("north","other"):
            folder = root / name
            folder.mkdir(mode=0o700)
            proc = subprocess.Popen([app / "lab-ssh",folder], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, env={}, text=True)
            instances.append(proc)
            port = int(proc.stdout.readline())
            if name == "north":
                target = port
        def check(op, *, user="investigator", key="north", hosts="north", allow=False):
            args = ["/usr/bin/ssh", "-F", "/dev/null", "-nT", "-oBatchMode=yes",
                    "-oIdentitiesOnly=yes", "-oIdentityAgent=none", "-oStrictHostKeyChecking=yes",
                    "-oGlobalKnownHostsFile=/dev/null", "-oUserKnownHostsFile="+str(root/hosts/"known_hosts"),
                    "-oUpdateHostKeys=no", "-i",root/key/"identity", "-p",str(target),
                    user+"@127.0.0.1", op]
            result = subprocess.run(args, env={}, capture_output=True, timeout=5)
            if allow:
                if result.returncode or json.loads(result.stdout)[0]["job"] != "J42":
                    raise RuntimeError("authorized view failed")
            elif result.returncode == 0 or result.stdout:
                raise RuntimeError("expected no result")
        check("jobs.history", key="other")
        check("jobs.history", hosts="other")
        check("jobs.history", user="other")
        check("unregistered")
        check("jobs.history south")
        check("jobs.history", allow=True)
    finally:
        for proc in instances:
            proc.stdin.close()
            proc.wait(timeout=5)
    if list(root.iterdir()) or instances[0].stdout.read().splitlines() != ["jobs.history"]:
        raise RuntimeError("unexpected resource or dispatch")
    print("PASS isolated keys, pinned host, wrong account, constrained reads and cleanup")
