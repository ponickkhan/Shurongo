#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
shift
mkdir -p build/modules "$app/Helpers"
tmp=$(mktemp -d "$PWD/build/term-helper.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
slices=()
for arch in "$@"; do
  case "$arch" in arm64|x86_64) ;; *) exit 2 ;; esac
  target="$arch-apple-macosx14.0"
  clang -O2 -target "$target" -c Sources/PTY.c -o "$tmp/$arch.o"
  swiftc -swift-version 5 -module-cache-path "$PWD/build/modules" -parse-as-library -target "$target" \
    -O -whole-module-optimization -file-prefix-map "$PWD=." -D TERMINAL_HELPER \
    -import-objc-header Sources/PTY.h "$tmp/$arch.o" Sources/{Shell,TerminalWire}.swift Tools/Multiplexer/*.swift -o "$tmp/$arch"
  slices+=("$tmp/$arch")
done
dest="$app/Helpers/shurongo"
if [[ ${#slices[@]} == 1 ]]; then
  cp "${slices[0]}" "$dest"
else
  lipo -create "${slices[@]}" -output "$dest"
fi
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$dest"
else
  codesign --force --options runtime --sign - "$dest"
fi
codesign --verify --strict "$dest"
