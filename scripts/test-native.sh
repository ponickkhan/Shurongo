#!/bin/bash
# Foreground check for a logged-in macOS desktop with a Metal device.
set -euo pipefail
cd "$(dirname "$0")/.."
arch=$(uname -m)
bash scripts/native-terminal.sh "$arch"
root=$(mktemp -d "$PWD/build/native-check.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
dir="$root/Check.app/Contents"
mkdir -p "$dir/MacOS" "$dir/Resources" "$root/src" "$root/fixture/Projects/store/.git" "$root/fixture/Projects/worker"
echo 'ref: refs/heads/main' > "$root/fixture/Projects/store/.git/HEAD"
cp Tools/TerminalLab/response.py "$root/fixture/"
echo "PROMPT='%F{green}❯%f '" > "$root/fixture/.zshrc"
cp Sources/*.swift Tests/NativeStudioSmoke.swift "$root/src/"
ditto Terminal "$dir/Resources/Terminal"
bash scripts/studio-index.sh "$dir/Resources/Terminal/Studio"
cat > "$dir/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shurongo.nativecheck</string>
<key>CFBundleExecutable</key><string>Check</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
clang -target "$arch-apple-macosx14.0" -O2 -c Sources/PTY.c -o "$root/pty.o"
swiftc -module-cache-path "$PWD/build/modules" -target "$arch-apple-macosx14.0" -Onone -whole-module-optimization -num-threads 6 \
  -import-objc-header Sources/PTY.h "$root/pty.o" -swift-version 5 -parse-as-library -module-name StudioCheck \
  -D PROJECT_TEST -D TESTING -D OLONGHON_WORKSPACE -I "$PWD/build/native-$arch" "$PWD/build/native-$arch/libSwiftTerm.a" \
  "$root/src/"*.swift -o "$dir/MacOS/Check"
codesign --force --sign - "$root/Check.app"
run_check() {
    env -i HOME="$root/fixture" CFFIXED_USER_HOME="$root/fixture" ZDOTDIR="$root/fixture" LANG=en_US.UTF-8 PATH=/bin:/usr/bin TMPDIR="$TMPDIR" "$dir/MacOS/Check" "$@"
}
run_check "$@"
if [[ "$*" == "--capture both" ]]; then run_check --capture Porcelain; fi
