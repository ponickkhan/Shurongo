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
flags=(-Onone)
if [[ ${1:-} == --release ]]; then
  archs=(arm64 x86_64)
  flags=(-O -whole-module-optimization)
  output="$PWD/build/release/Shurongo.app"
  mkdir -p build/release
fi
app="$tmp/Shurongo.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Terminal"
cp -X Assets/Shurongo-Midnight.icns "$app/Resources/Shurongo.icns"
cp -X Assets/Shurongo-Midnight.png "$app/Resources/Brand.png"
mkdir -p "$app/Resources/Terminal/Studio"
cp -X Terminal/Studio/.zshrc "$app/Resources/Terminal/Studio/.zshrc"
for file in LICENSE index.html session.js xterm.css xterm.js; do
  cp -X "Terminal/$file" "$app/Resources/Terminal/$file"
done
bash scripts/share-helper.sh "$app" "${archs[@]}"
helper="$app/Helpers/croc"
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$helper"
else
  codesign --force --options runtime --sign - "$helper"
fi
codesign --verify --strict "$helper"
"$helper" --version
binaries=()
for arch in "${archs[@]}"; do
  echo "Building Shurongo for $arch"
  target="$arch-apple-macosx14.0"
  clang -O2 -target "$target" -c Sources/PTY.c -o "$tmp/$arch.o"
  swiftc -target "$target" "${flags[@]}" -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
    -import-objc-header Sources/PTY.h "$tmp/$arch.o" -swift-version 5 -parse-as-library \
    -module-name Shurongo Sources/*.swift -o "$tmp/$arch"
  binaries+=("$tmp/$arch")
done
if [[ ${#binaries[@]} == 1 ]]; then
  cp "${binaries[0]}" "$app/MacOS/Shurongo"
else
  lipo -create "${binaries[@]}" -output "$app/MacOS/Shurongo"
  strip -S -x "$app/MacOS/Shurongo"
fi
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shurongo.workspace</string>
<key>CFBundleIconFile</key><string>Shurongo.icns</string>
<key>CFBundleName</key><string>Shurongo</string>
<key>CFBundleDisplayName</key><string>Shurongo</string>
<key>CFBundleExecutable</key><string>Shurongo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>ShurongoReleaseTag</key><string>v0.1.0-beta.4</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>Browse and transfer files in Downloads when you select that folder.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Browse and transfer files you select in Documents.</string>
<key>NSDesktopFolderUsageDescription</key><string>Browse and transfer files you select on the Desktop.</string>
</dict></plist>
PLIST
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
