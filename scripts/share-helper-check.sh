#!/bin/bash
# Inspect the actual Mach-O slices, including cached ZIPs, without launching croc.
set -euo pipefail
helper=$1
shift
[[ $# -gt 0 ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C GOTOOLCHAIN=local
# Sorted dependency records include module names, versions and Go checksums.
expected=8a003af5da02ad6179c516afbdc1c50d070533d9185a36a9b379ca116e309d98
for arch in "$@"; do
  lipo "$helper" -verify_arch "$arch"
  if [[ $(lipo -archs "$helper") == "$arch" ]]; then
    file="$helper"
  else
    file="$tmp/$arch"
    lipo "$helper" -thin "$arch" -output "$file"
  fi
  go version -m "$file" > "$tmp/info"
  version=$(awk 'NR==1 { print $NF }' "$tmp/info")
  grep -qE '^[[:space:]]+path[[:space:]]+github.com/schollz/croc/v11$' "$tmp/info"
  digest=$(awk '$1=="dep" || $1=="=>" {print}' "$tmp/info" | sort | shasum -a 256 | awk '{print $1}')
  if [[ "$version" != go1.27.5 || "$digest" != "$expected" ]]; then
    echo "Unexpected croc build for $arch ($version, dependency SHA-256 $digest)." >&2
    exit 1
  fi
  echo "Verified croc $arch ($version, 48 pinned dependencies)."
done
