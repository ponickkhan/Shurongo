#!/bin/bash
# Build both private helpers from the checked-in sources. The user only
# installs Shurongo.app. Nothing is added to PATH or global MCP settings.
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
shift
tmp=$(mktemp -d "$PWD/build/agent-helpers.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
for name in olonghon-mcp investigation-relay; do
  if [[ $name == olonghon-mcp ]]; then
    module=ThirdParty/Olonghon
    pkg=./cmd/olonghon-mcp
  else
    module=Tools/InvestigationLab
    pkg=./relay
  fi
  slices=()
  for arch in "$@"; do
    case "$arch" in
      arm64) goarch=arm64 ;;
      x86_64) goarch=amd64 ;;
      *) exit 2 ;;
    esac
    part="$tmp/$name-$arch"
    (cd "$module" && CGO_ENABLED=0 GOOS=darwin GOARCH="$goarch" go build -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$part" "$pkg")
    slices+=("$part")
  done
  dest="$app/MacOS/$name"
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
done
cp ThirdParty/Olonghon/LICENSE "$app/Resources/Olonghon-LICENSE"
cp Assets/Olonghon.svg "$app/Resources/Olonghon.svg"
