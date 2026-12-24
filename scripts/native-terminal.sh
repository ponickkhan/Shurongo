#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=2ac12e98beadedc67cd56e622285a38f369075b8
sha=74d6ddfedc234daae0b2c72eb3ddbb93a6a9e058d21f3e69e7e070faff0114fa
mkdir -p build/modules
archive="$PWD/build/SwiftTerm-1.99.6.tar.gz"
tmp=$(mktemp -d "$PWD/build/swiftterm.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
if [[ ! -f "$archive" ]]; then
  curl -fsSL --proto '=https' --retry 2 "https://codeload.github.com/migueldeicaza/SwiftTerm/tar.gz/$rev" -o "$tmp/source.tar.gz"
  echo "$sha  $tmp/source.tar.gz" | shasum -a 256 -c -
  mv "$tmp/source.tar.gz" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
tar xzf "$archive" -C "$tmp" --strip-components=1
cmp ThirdParty/SwiftTerm-LICENSE "$tmp/LICENSE"
patch -s -d "$tmp" -p1 < Tools/Studio/Bangla.patch
swiftc -module-cache-path "$PWD/build/modules" -parse-as-library "$tmp"/Sources/SwiftTermBuildInfoGenerator/*.swift -o "$tmp/generator"
SWIFTTERM_BUILD_BRANCH=release SWIFTTERM_BUILD_TAG=v1.99.6 SWIFTTERM_BUILD_COMMIT="$rev" SWIFTTERM_BUILD_DIRTY=false "$tmp/generator" "$tmp" "$tmp/Version.swift" "$tmp/Terminfo.swift"
for arch in "$@"; do
  case "$arch" in arm64|x86_64) ;; *) exit 2;; esac
  out="$PWD/build/native-$arch"
  mkdir -p "$out"
  key="$(shasum -a 256 scripts/native-terminal.sh Tools/Studio/Selection.swift Tools/Studio/Bangla.patch) $(swiftc --version 2>&1)"
  if [[ -s "$out/SwiftTerm.swiftmodule" && -s "$out/libSwiftTerm.a" && -f "$out/key" && $(cat "$out/key") = "$key" ]]; then continue; fi
  (
    cd "$tmp"
    swiftc -module-cache-path "$OLDPWD/build/modules" -target "$arch-apple-macosx14.0" -swift-version 6 -O -whole-module-optimization -num-threads 5 -parse-as-library -module-name SwiftTerm -emit-module -emit-module-path "$out/SwiftTerm.swiftmodule" -emit-library -static -file-prefix-map "$tmp=." -debug-prefix-map "$tmp=." Version.swift Terminfo.swift "$OLDPWD/Tools/Studio/Selection.swift" $(find Sources/SwiftTerm -type f -name '*.swift' ! -path '*Documentation.docc*' ! -path '*/iOS/*' |sort) -o "$out/libSwiftTerm.a"
  )
  echo "$key" > "$out/key"
done
