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
        for name in ("north","other","recovery"):
            folder = root / name
            folder.mkdir(mode=0o700)
            cmd = [app / "lab-ssh",folder] + (["--recovery"] if name == "recovery" else [])
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, env={}, text=True)
            instances.append(proc)
            port = int(proc.stdout.readline())
            if name == "north":
                target = port
            elif name == "recovery":
                recovery = port
        def check(op, *, user="investigator", key=None, hosts=None, expected=None):
            default = "north" if target != recovery else "recovery"
            args = ["/usr/bin/ssh", "-F", "/dev/null", "-nT", "-oBatchMode=yes",
                    "-oIdentitiesOnly=yes", "-oIdentityAgent=none", "-oStrictHostKeyChecking=yes",
                    "-oGlobalKnownHostsFile=/dev/null", "-oUserKnownHostsFile="+str(root/(hosts or default)/"known_hosts"),
                    "-oUpdateHostKeys=no", "-i",root/(key or default)/"identity", "-p",str(target),
                    user+"@127.0.0.1", op]
            result = subprocess.run(args, env={}, capture_output=True, timeout=5)
            if expected:
                if result.returncode or not expected.items() <= json.loads(result.stdout)[0].items():
                    raise RuntimeError("authorized view failed")
            elif result.returncode == 0 or result.stdout:
                raise RuntimeError("expected no result")
        check("jobs.history", key="other")
        check("jobs.history", hosts="other")
        check("jobs.history", user="other")
        check("unregistered")
        check("jobs.history south")
        check("jobs.history", expected={"job":"J42"})
        key = "a" * 64
        restart = "worker.restart " + key
        check(restart)
        check("worker.preflight")
        target = recovery
        check("server.health")
        check("jobs.history")
        check("worker.verify")
        check(restart)
        check("worker.preflight", expected={"worker":"offline","starts":"0"})
        check("worker.preflight")
        check(restart + " extra")
        check("worker.restart bad-key")
        check(restart, expected={"dispatch":"accepted"})
        check(restart)
        check("worker.restart " + "b" * 64)
        check("worker.verify", expected={"key":key,"worker":"online","starts":"1","probes":"2"})
    finally:
        for proc in instances:
            proc.stdin.close()
            proc.wait(timeout=5)
    if list(root.iterdir()) or instances[0].stdout.read().splitlines() != ["jobs.history"]:
        raise RuntimeError("unexpected resource or dispatch")
    if instances[2].stdout.read().splitlines() != ["worker.preflight","worker.started","worker.restart","worker.verify"]:
        raise RuntimeError("recovery dispatch mismatch")
    print("PASS failed worker, preflight, duplicate rejection, one process start and two probes")
    print("PASS isolated keys, pinned host, wrong account, constrained reads and cleanup")
