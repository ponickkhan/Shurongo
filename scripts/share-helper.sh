#!/bin/bash
# Build from pinned upstream source for distribution. No install step on the user's Mac.
set -euo pipefail
out=$1
shift
version=11.5.4
tmp=$(mktemp -d "$PWD/build/croc.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out/Helpers"
cp -X ThirdParty/croc-LICENSE "$out/Resources/croc-LICENSE"
# Use the same source and toolchain for native and universal builds.
# A Homebrew croc version alone does not identify its linked Go runtime.
export GOTOOLCHAIN=go1.27.5
go version
archive="$PWD/build/croc-v$version.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl --proto '=https' --retry 2 --connect-timeout 15 -fL "https://github.com/schollz/croc/archive/refs/tags/v$version.tar.gz" -o "$tmp/source.tar.gz"
  echo "16910b594704b40e9df35eb3bc637db675fe3d770a4588bd32b5a12c5ff174ff  $tmp/source.tar.gz" | shasum -a 256 -c -
  mv "$tmp/source.tar.gz" "$archive"
fi
echo "16910b594704b40e9df35eb3bc637db675fe3d770a4588bd32b5a12c5ff174ff  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$tmp"
cmp ThirdParty/croc-LICENSE "$tmp/croc-$version/LICENSE"
(
  cd "$tmp/croc-$version"
  export GOOS=darwin CGO_ENABLED=0
  echo "Resolving croc dependencies with the Go module cache…"
  go mod download
  go mod verify
  bins=()
  for arch in "$@"; do
    echo "Compiling croc for ${arch}..."
    goarch=$arch
    if [[ "$arch" == x86_64 ]]; then goarch=amd64; fi
    GOARCH="$goarch" go build -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$tmp/$arch" .
    bins+=("$tmp/$arch")
  done
  lipo -create "${bins[@]}" -output "$out/Helpers/croc"
  lipo "$out/Helpers/croc" -verify_arch "$@"
)
bash scripts/share-helper-check.sh "$out/Helpers/croc" "$@"
