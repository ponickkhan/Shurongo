#!/bin/bash
# Independent test build. Never invoke the publisher, updater, cloud configuration or signing identities.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${OLONGHON_SOURCE:?Set OLONGHON_SOURCE to the Olonghon embedded checkout}"
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
export COPYFILE_DISABLE=1
umask 077
mkdir -p build
name=ShurongoLab
flags=(-D OLONGHON_LAB)
case "${1:-manual}" in
    manual) ;;
    test) name=ShurongoLabTest; flags+=(-D OLONGHON_DIALOG_TEST) ;;
    *) exit 2 ;;
esac
root=$(mktemp -d "$PWD/build/lab.XXXXXXXX")
app="$root/$name.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
cp -X Assets/Shurongo-Midnight.icns "$res/Shurongo.icns"
cp -X "$OLONGHON_SOURCE/examples/shurongo-investigation/diagnostics.py" "$res/"
target="$(uname -m)-apple-macosx14.0"
clang -target "$target" -c Sources/PTY.c -o "$root/pty.o"
swiftc -target "$target" -Onone -whole-module-optimization -import-objc-header Sources/PTY.h "$root/pty.o" -swift-version 5 -parse-as-library \
    -module-name Shurongo "${flags[@]}" Sources/*.swift -o "$bin/Shurongo"
(cd "$OLONGHON_SOURCE" && go build -trimpath -o "$bin/policy-mcp" ./examples/shurongo-investigation)
(cd Tools/InvestigationLab && go build -trimpath -o "$bin/lab-ssh" .)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shurongo.beta11.$name</string>
<key>CFBundleExecutable</key><string>Shurongo</string>
<key>CFBundleName</key><string>Shurongo Beta 16 Lab</string>
<key>CFBundleIconFile</key><string>Shurongo.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
for item in "$bin/lab-ssh" "$bin/policy-mcp" "$app"; do
    codesign --force --options runtime --sign - "$item"
done
codesign --verify --strict --deep "$app"
echo "$app"
