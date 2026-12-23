#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
version=1.1.0
sha=b5f38b438b152a9814ecb17b97b8303e61a56533613034f4486af4395def236a
out=build/vt-lab
src=Tools/TerminalLab
mkdir -p "$out"
archive="$out/ghostty-vt-$version.xcframework.zip"
if [[ ! -f "$archive" ]]; then
  curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 \
    "https://release.files.ghostty.org/libghostty-vt/$version/ghostty-vt-$version.xcframework.zip" -o "$archive.part"
  echo "$sha  $archive.part" | shasum -a 256 -c -
  mv "$archive.part" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
unzip -oq "$archive" 'ghostty-vt.xcframework/macos-arm64_x86_64/*' -d "$out"
lib="$out/ghostty-vt.xcframework/macos-arm64_x86_64"
arch=$(uname -m)
if [[ -n "${LAB_ARCH:-}" ]]; then arch="$LAB_ARCH"; fi
case "$arch" in arm64|x86_64);; *) exit 2;; esac
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
clang -target "$arch-apple-macosx14.0" -O2 -Wall -Wextra -Werror -I "$lib/Headers" -c "$src/Grid.c" -o "$out/grid-$arch.o"
swiftc -target "$arch-apple-macosx14.0" -O -import-objc-header "$src/Grid.h" "$src/main.swift" \
  "$out/grid-$arch.o" "$lib/libghostty-vt.a" -o "$out/TerminalLab-$arch"
if [[ "$#" == 0 || "$1" != --build-only ]]; then exec "$out/TerminalLab-$arch" "$@"; fi
