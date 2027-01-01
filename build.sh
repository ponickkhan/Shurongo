#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export COPYFILE_DISABLE=1
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
mkdir -p build
tmp=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
output="$PWD/build/Shurongo.app"
archs=("$(uname -m)")
flags=(-Onone -j 2 -enable-batch-mode -driver-batch-count 8)
if [[ ${1:-} == --studio-preview ]]; then
  output="$PWD/build/Shurongo Workspace Preview.app"
  flags+=(-D STUDIO_PREVIEW)
fi
if [[ ${1:-} == --release ]]; then
  archs=(arm64 x86_64)
  # Keep the optimizer working on one group of source files at a time.
  flags=(-O -j 1 -enable-batch-mode -driver-batch-count 12)
  output="$PWD/build/release/Shurongo.app"
  mkdir -p build/release
fi
app="$tmp/Shurongo.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Terminal"
cp -X Tools/ServerWatch.py "$app/Resources/ServerWatch.py"
cp -X Assets/Shurongo-Midnight.icns "$app/Resources/Shurongo.icns"
cp -X Assets/Shurongo-Midnight.png "$app/Resources/Brand.png"
cp -X Assets/GoogleSignIn{,Dark}@2x.png "$app/Resources/"
mkdir -p "$app/Resources/Terminal/Studio"
cp -X Terminal/Studio/.zshrc "$app/Resources/Terminal/Studio/.zshrc"
for file in LICENSE index.html search.js session.js xterm.css xterm.js; do
  cp -X "Terminal/$file" "$app/Resources/Terminal/$file"
done
if [[ $# == 1 && $1 == --without-share ]]; then
  echo "Local preview only. Share is disabled."
  mkdir -p "$app/Helpers"
else
  bash scripts/share-helper.sh "$app" "${archs[@]}"
  helper="$app/Helpers/croc"
  if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
    codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$helper"
  else
    codesign --force --options runtime --sign - "$helper"
  fi
  codesign --verify --strict "$helper"
  "$helper" --version
fi
bash scripts/agent-helpers.sh "$app" "${archs[@]}"
bash scripts/terminal-helper.sh "$app" "${archs[@]}"
bash scripts/native-terminal.sh "${archs[@]}"
bash scripts/build-studio.sh "$app" "${1:-}" "${archs[@]}"
bash scripts/studio-index.sh "$app/Resources/Terminal/Studio"
cp -X ThirdParty/SwiftTerm-LICENSE "$app/Resources/SwiftTerm-LICENSE"
compile_arch() {
  local arch="$1" target start=$SECONDS
  echo "Building Shurongo for ${arch}..."
  target="$arch-apple-macosx14.0"
  clang -O2 -target "$target" -c Sources/PTY.c -o "$tmp/$arch.o"
  # The Swift driver can generate mismatched temporary names for batched
  # objects and linker inputs. Give each source one explicit output path.
  python3 - "$tmp" "$arch" Sources/*.swift <<'PYOBJECTS'
import json, sys
from pathlib import Path
work, arch = Path(sys.argv[1]), sys.argv[2]
objects = {src: {"object": str(work / f"{arch}-{i}.o")} for i, src in enumerate(sys.argv[3:])}
(work / f"{arch}.json").write_text(json.dumps(objects))
PYOBJECTS
  swiftc -output-file-map "$tmp/$arch.json" -target "$target" "${flags[@]}" -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
    -import-objc-header Sources/PTY.h "$tmp/$arch.o" -swift-version 5 -parse-as-library \
    -D SHURONGO_STUDIO -I "$PWD/build/studio-$arch" "$PWD/build/studio-$arch/libShurongoStudio.a" -I "$PWD/build/native-$arch" "$PWD/build/native-$arch/libSwiftTerm.a" -D OLONGHON_WORKSPACE -module-name Shurongo Sources/*.swift -o "$tmp/$arch"
  swiftc -target "$target" -O -whole-module-optimization -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
    -swift-version 5 -parse-as-library Sources/Updates.swift Sources/UpdateInstall.swift Tools/Updater.swift -o "$tmp/update-$arch"
  echo "Built $arch in $((SECONDS-start))s"
}
binaries=()
updaters=()
for arch in "${archs[@]}"; do
  binaries+=("$tmp/$arch")
  updaters+=("$tmp/update-$arch")
done
# Avoid overlapping two large Swift builds on a developer Mac.
for arch in "${archs[@]}"; do
  compile_arch "$arch"
done
if [[ ${#binaries[@]} == 1 ]]; then
  cp "${binaries[0]}" "$app/MacOS/Shurongo"
else
  lipo -create "${binaries[@]}" -output "$app/MacOS/Shurongo"
  strip -S -x "$app/MacOS/Shurongo"
fi
updater="$app/Helpers/ShurongoUpdater"
if [[ ${#updaters[@]} == 1 ]]; then
  cp "${updaters[0]}" "$updater"
else
  lipo -create "${updaters[@]}" -output "$updater"
fi
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$updater"
else
  codesign --force --options runtime --sign - "$updater"
fi
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shurongo.workspace</string>
<key>CFBundleIconFile</key><string>Shurongo.icns</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleName</key><string>Shurongo</string>
<key>CFBundleDisplayName</key><string>Shurongo</string>
<key>CFBundleExecutable</key><string>Shurongo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.1</string>
<key>ShurongoReleaseTag</key><string>v0.1.1-beta.22</string>
<key>CFBundleVersion</key><string>24</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>Browse and transfer files in Downloads when you select that folder.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Browse and transfer files you select in Documents.</string>
<key>NSDesktopFolderUsageDescription</key><string>Browse and transfer files you select on the Desktop.</string>
</dict></plist>
PLIST
if [[ -n ${SHURONGO_UPDATE_PUBLIC_KEY:-} ]]; then
  plutil -insert ShurongoUpdateKey -string "$SHURONGO_UPDATE_PUBLIC_KEY" "$app/Info.plist"
fi
mkdir -p "$app/Resources/en.lproj"
printf '%s\n' '"CFBundleDisplayName" = "Shurongo";' '"CFBundleName" = "Shurongo";' > "$app/Resources/en.lproj/InfoPlist.strings"
if [[ -n ${SHURONGO_USAGE_URL:-} ]]; then
  plutil -insert ShurongoUsageURL -string "$SHURONGO_USAGE_URL" "$app/Info.plist"
fi
if [[ ${1:-} == --studio-preview ]]; then
  plutil -replace CFBundleIdentifier -string local.shurongo.workspace.integratedpreview "$app/Info.plist"
  for k in CFBundleName CFBundleDisplayName; do plutil -replace "$k" -string 'Shurongo Workspace Preview' "$app/Info.plist"; done
  printf '%s\n' '"CFBundleDisplayName" = "Shurongo Workspace Preview";' '"CFBundleName" = "Shurongo Workspace Preview";' > "$app/Resources/en.lproj/InfoPlist.strings"
else
  python3 scripts/firebase_config.py "$app/Info.plist"
fi
plutil -lint "$app/Info.plist"
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$tmp/Shurongo.app"
else
  codesign --force --options runtime --sign - "$tmp/Shurongo.app"
fi
codesign --verify --strict --deep "$tmp/Shurongo.app"
if [[ -e "$output" ]]; then mv "$output" "$tmp/previous.app"; fi
if ! mv "$tmp/Shurongo.app" "$output"; then
  if [[ -e "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$output"; fi
  exit 1
fi
