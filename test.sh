#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
clang -c Sources/PTY.c -o build/PTY-test.o
common=(-import-objc-header Sources/PTY.h build/PTY-test.o -parse-as-library Sources/{Storage,FolderTransfer,TextFile,SFTP,SSHIdentity,S3Access,AWS,Host,Shell,SSHRun,VaultKeychain}.swift)
compiler=$(swiftc --version 2>&1)
suite() {
  local output="build/$1" start=$SECONDS key
  shift
  key=$( { printf '%s\n' "$compiler" "$@"; for file in Sources/PTY.h Sources/PTY.c "$@"; do
    if [[ "$file" == *.swift || "$file" == *.h || "$file" == *.c ]]; then shasum -a 256 "$file"; fi
  done; } | shasum -a 256)
  if [[ -x "$output" && -f "$output.key" && "$(cat "$output.key")" == "$key" ]]; then
    echo "Running $output (cached compilation)"
  else
    echo "Compiling ${output}…"
    swiftc "$@" -o "$output"
    echo "$key" > "$output.key"
  fi
  # ssh-keygen prefers the controlling terminal even when stdin is a pipe.
  # Give each suite a separate session so fixture prompts never reach the user.
  echo "Testing $output (120s limit)"
  python3 -u - "$output" <<'PYTHON'
import os, signal, subprocess, sys, time
suite = sys.argv[1]
child = subprocess.Popen([suite], stdin=subprocess.DEVNULL, start_new_session=True)
started = time.monotonic()
try:
    while True:
        try:
            status = child.wait(timeout=15)
            if status:
                sys.exit(f"{suite} failed (status {status})")
            break
        except subprocess.TimeoutExpired:
            elapsed = int(time.monotonic() - started)
            if elapsed >= 120:
                print(f"{suite} exceeded 120 seconds. Stopping this test and its subprocesses.", file=sys.stderr)
                sys.exit(124)
            print(f"  Testing {suite} · {elapsed}s elapsed")
except KeyboardInterrupt:
    sys.exit(130)
finally:
    if child.poll() is None:
        try:
            os.killpg(child.pid, signal.SIGTERM)
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()
        except ProcessLookupError:
            pass
PYTHON
  echo "Finished $output in $((SECONDS-start))s"
}
bash scripts/terminal-helper.sh build/test-terminal "$(uname -m)"
mkdir -p build/test-terminal/Resources/Terminal/Studio
cp Terminal/Studio/.zshrc build/test-terminal/Resources/Terminal/Studio/
bash scripts/studio-index.sh build/test-terminal/Resources/Terminal/Studio
python3 -IB Tests/StudioProfile.py build/test-terminal/Resources/Terminal/Studio
python3 -IB Tests/TerminalServer.py build/test-terminal/Helpers/shurongo
suite usage-smoke -parse-as-library Sources/Usage.swift Sources/FirebaseUsage.swift Tests/UsageSmoke.swift
python3 -IB Tests/UsageReceiver.py
python3 -IB Tests/HomebrewCask.py
suite signing-policy -suppress-warnings -D SIGNING_POLICY_TEST Tools/SignUpdate.swift
suite pty-lifecycle -D TESTING "${common[@]}" Tests/PTYLifecycle.swift
suite folder-smoke -D TESTING "${common[@]}" Tests/FolderSmoke.swift
suite project-smoke -j 2 -enable-batch-mode -driver-batch-count 8 -D TESTING -D PROJECT_TEST -D OLONGHON_WORKSPACE -parse-as-library -import-objc-header Sources/PTY.h build/PTY-test.o Sources/*.swift Tests/ProjectSmoke.swift Tests/RecoverySmoke.swift Tests/SecuritySmoke.swift Tests/SecurityChannelSmoke.swift Tests/WatchPersistenceSmoke.swift
python3 -I Tests/MonitorRanking.py
python3 -IB Tests/SecurityCollector.py
python3 -IB Tests/ServerWatch.py
suite search-smoke -parse-as-library Sources/SessionSearch.swift Sources/TerminalMount.swift Tests/SearchWorkspaceSmoke.swift
if command -v node >/dev/null; then
  node Tests/SessionSearch.js
  node Tests/TerminalViewport.js
  node Tests/PilotDashboard.js
else
  echo 'SKIP terminal renderer tests (Node.js is required for these fixtures)'
fi
suite smoke -D TESTING "${common[@]}" Sources/HostDirectory.swift Tests/Smoke.swift
suite tunnel-smoke -D TESTING "${common[@]}" Sources/{HostDirectory,Activity,MySQLCheck,TunnelManager}.swift Tests/TunnelSmoke.swift
suite share-smoke -D TESTING "${common[@]}" Sources/Share.swift Tests/ShareSmoke.swift
suite shell-smoke -D TESTING "${common[@]}" Sources/{Browser,Activity,HostDirectory,Project}.swift Tests/{ShellSmoke,ActivitySmoke}.swift
suite storage-smoke "${common[@]}" Tests/StorageSmoke.swift
suite update-smoke -parse-as-library Sources/Updates.swift Sources/UpdateInstall.swift Tests/UpdateSmoke.swift
suite account-smoke -D TESTING "${common[@]}" Sources/{HostDirectory,CloudAccount,ConnectionBackup,Project}.swift Tests/AccountSmoke.swift
suite appearance-smoke -parse-as-library Sources/Appearance.swift Tests/AppearanceSmoke.swift
