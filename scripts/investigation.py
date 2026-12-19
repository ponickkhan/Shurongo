"""Exercise Shurongo's local investigation entry point with ephemeral MCP configuration."""
import argparse
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import time

os.umask(0o077)
parser = argparse.ArgumentParser()
parser.add_argument("bundle", type=Path)
parser.add_argument("client", choices=["claude", "codex", "both"])
parser.add_argument("--test", choices=["allow", "deny"])
options = parser.parse_args()
sdk = Path(os.environ["OLONGHON_SOURCE"]) / "examples/shurongo-investigation"
tools = runpy.run_path(str(sdk / "try-clients.py"))
app = options.bundle.resolve() / "Contents/MacOS/Shurongo"
root = Path(tempfile.mkdtemp(prefix="shurongo-review-"))
print("Private results", root, flush=True)
names = ["claude", "codex"] if options.client == "both" else [options.client]
sessions, projects = set(), set()
for name in names:
    work = root / ("empty-" + name)
    work.mkdir(mode=0o700)
    folder = root / name
    args = ["--investigate", str(folder)]
    if options.test:
        args.append("test-" + options.test)
    # An unsigned process using exactly the same arguments must fail before the dialog.
    attempt = subprocess.run([app, *args], cwd=work, capture_output=True, timeout=10)
    if attempt.returncode != 3 or folder.exists() or attempt.stdout:
        raise SystemExit("Unexpected direct launch result")
    print("PASS unverified parent rejected. Starting", name, flush=True)
    cmd = tools["client_command"](name, str(app), args)
    result = subprocess.run(cmd, cwd=work, stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, env={**os.environ, "MCP_TIMEOUT":"60000"}, timeout=180)
    if any(x in result.stdout + result.stderr for x in tools["PRIVATE"]):
        raise SystemExit("Unexpected restricted field in client output")
    record = folder / "decision.json"
    if not record.exists():
        print("No verified native decision. Client exit", result.returncode)
        print((result.stderr or result.stdout)[-500:])
        raise SystemExit(1)
    decision = json.loads(record.read_text())
    if decision["client"] != name or decision["verification"] != "signed-parent":
        raise SystemExit("Wrong verified client")
    projects.add(decision["project"])
    if decision["decision"] == "denied":
        if (folder / "audit").exists() or (folder / "ssh-reads.json").exists():
            raise SystemExit("Unexpected access following denial")
        print("Denied. No grant, SSH service or reads.")
        if options.test == "allow":
            raise SystemExit("Expected an approved test")
        continue
    if options.test == "deny" or result.returncode:
        print(result.stderr[-500:])
        raise SystemExit("Unexpected client or approval status")
    answer = result.stdout.strip()
    if name == "claude":
        answer = json.loads(answer).get("result", "")
    print(answer, flush=True)
    audit = folder / "audit/events.json"
    session = tools["check_audit"](audit)
    if session in sessions:
        raise SystemExit("Reused session")
    sessions.add(session)
    ssh = folder / "ssh-reads.json"
    for _ in range(60):
        if ssh.exists():
            break
        time.sleep(.1)
    if not ssh.exists() or sorted(json.loads(ssh.read_text())) != sorted(tools["TOOLS"]):
        raise SystemExit("SSH records or teardown did not match")
    if not all(v in answer.lower() for v in ("worker", "h7", "l9", "j42")):
        raise SystemExit("Review missing diagnosis or evidence")
    (folder / "answer.txt").write_text(answer + "\n")
    print("PASS verified", name, "· three matching SSH reads · revoked · temporary resources removed")
if len(projects) != len(names):
    raise SystemExit("Reused project")
