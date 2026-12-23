#!/bin/bash
# Build the normal workspace with a separate preview ID and an isolated lab.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${OLONGHON_SOURCE:?Set OLONGHON_SOURCE to the embedded Olonghon checkout}"
if ! grep -q '"shurongo-dynamic"' "$OLONGHON_SOURCE/examples/shurongo-investigation/main.go"; then
    echo "This preview requires Olonghon's on-demand MCP helper." >&2
    exit 1
fi
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
export COPYFILE_DISABLE=1
umask 077
mkdir -p build
name=ShurongoWorkspace
labtags=manual
flags=(-D OLONGHON_WORKSPACE -D OLONGHON_PREVIEW)
case "${1:-manual}" in
    manual) ;;
    test) name=ShurongoWorkspaceTest; labtags=shurongo_test; flags+=(-D OLONGHON_DIALOG_TEST) ;;
    *) exit 2 ;;
esac
root=$(mktemp -d "$PWD/build/workspace.XXXXXXXX")
app="$root/$name.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res/Terminal/Studio"
cp -X Assets/Shurongo-Midnight.icns "$res/Shurongo.icns"
cp -X Assets/Shurongo-Midnight.png "$res/Brand.png"
cp -X Assets/GoogleSignIn{,Dark}@2x.png "$res/"
cp -X Terminal/Studio/.zshrc "$res/Terminal/Studio/"
cp -X Terminal/{LICENSE,index.html,search.js,session.js,xterm.css,xterm.js} "$res/Terminal/"
cp -X Tools/ServerWatch.py "$res/ServerWatch.py"
cp -X Assets/Olonghon.svg "$res/Olonghon.svg"
cp -X "$OLONGHON_SOURCE/examples/shurongo-investigation/diagnostics.py" "$res/"
target="$(uname -m)-apple-macosx14.0"
clang -target "$target" -c Sources/PTY.c -o "$root/pty.o"
swiftc -target "$target" -Onone -whole-module-optimization -import-objc-header Sources/PTY.h "$root/pty.o" -swift-version 5 -parse-as-library \
    -module-name Shurongo "${flags[@]}" Sources/*.swift -o "$bin/Shurongo"
(cd ThirdParty/Olonghon && go build -trimpath -o "$bin/olonghon-mcp" ./cmd/olonghon-mcp)
(cd "$OLONGHON_SOURCE" && go build -trimpath -o "$bin/project-service" ./examples/mcp-workflow)
(cd "$OLONGHON_SOURCE" && go build -trimpath -o "$bin/policy-mcp" ./examples/shurongo-investigation)
(cd Tools/InvestigationLab && go build -tags "$labtags" -trimpath -o "$bin/lab-ssh" . && go build -trimpath -o "$bin/investigation-relay" ./relay)
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shurongo.beta11.$name</string>
<key>CFBundleExecutable</key><string>Shurongo</string>
<key>CFBundleName</key><string>Shurongo Beta 18 Preview</string>
<key>CFBundleIconFile</key><string>Shurongo.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.1</string>
<key>ShurongoReleaseTag</key><string>v0.1.1-beta.18-preview</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
for item in "$bin/olonghon-mcp" "$bin/project-service" "$bin/lab-ssh" "$bin/policy-mcp" "$bin/investigation-relay" "$app"; do
    codesign --force --options runtime --sign - "$item"
done
codesign --verify --strict --deep "$app"
echo "$app"
