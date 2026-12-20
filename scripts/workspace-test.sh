#!/bin/bash
# Run the isolated UI test bundle, never the installed app.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
bundle=${1:-$(./scripts/workspace-build.sh test)}
mode=${2:-all}
[[ "$mode" == all || "$mode" == mcp || "$mode" == tools || "$mode" == chats ]]
[[ "$(basename "$bundle")" == ShurongoWorkspaceTest.app ]]
codesign --verify --strict --deep "$bundle"
/usr/bin/python3 -I Tests/InvestigationSSH.py "$bundle"
output=$(mktemp -d "$PWD/build/workspace-check.XXXXXXXX")
echo "$output"
/usr/bin/python3 -I - "$bundle" "$output" "$mode" <<'PY'
from pathlib import Path
import subprocess,sys
binary=Path(sys.argv[1])/"Contents/MacOS/Shurongo"
if sys.argv[3]=="chats":
    subprocess.run([binary,"--workspace-chats",sys.argv[2]],timeout=720,check=True)
    sys.exit(0)
test, verify = ("--workspace-tools","--verify-tools-audit") if sys.argv[3]=="tools" else ("--workspace-mcp","--verify-mcp-audit") if sys.argv[3] == "mcp" else ("--workspace-test","--verify-agent-audit")
subprocess.run([binary,test,sys.argv[2]],timeout=720,check=True)
subprocess.run([binary,verify,sys.argv[2]],timeout=45,check=True)
PY
