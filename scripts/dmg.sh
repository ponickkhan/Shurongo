#!/bin/bash
set -euo pipefail
app=$1
target=$2
[[ -d "$app" && "$target" == *.dmg ]] || exit 1
codesign --verify --deep --strict "$app"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/volume"
ditto "$app" "$tmp/volume/Shurongo.app"
ln -s /Applications "$tmp/volume/Applications"
echo "Building drag-to-Applications disk image..."
hdiutil makehybrid -hfs -hfs-volume-name Shurongo -o "$tmp/base.dmg" "$tmp/volume"
hdiutil convert "$tmp/base.dmg" -format UDZO -o "$tmp/Shurongo.dmg"
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$tmp/Shurongo.dmg"
  if [[ -n ${SHURONGO_NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$tmp/Shurongo.dmg" --keychain-profile "$SHURONGO_NOTARY_PROFILE" --wait
    xcrun stapler staple "$tmp/Shurongo.dmg"
  fi
fi
hdiutil verify "$tmp/Shurongo.dmg"
mv "$tmp/Shurongo.dmg" "$target"
(cd "$(dirname "$target")" && shasum -a 256 "$(basename "$target")" >"$(basename "$target").sha256")
