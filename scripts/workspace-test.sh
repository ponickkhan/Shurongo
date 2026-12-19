#!/bin/bash
# Run the isolated UI test bundle, never the installed app.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
bundle=${1:-$(./scripts/workspace-build.sh test)}
[[ "$(basename "$bundle")" == ShurongoWorkspaceTest.app ]]
codesign --verify --strict --deep "$bundle"
/usr/bin/python3 -I Tests/InvestigationSSH.py "$bundle"
output=$(mktemp -d "$PWD/build/workspace-check.XXXXXXXX")
echo "$output"
/usr/bin/python3 -I - "$bundle" "$output" <<'PY'
from pathlib import Path
import subprocess,sys
binary=Path(sys.argv[1])/"Contents/MacOS/Shurongo"
subprocess.run([binary,"--workspace-test",sys.argv[2]],timeout=720,check=True)
subprocess.run([binary,"--verify-agent-audit",sys.argv[2]],timeout=45,check=True)
PY
