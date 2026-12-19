#!/bin/bash
set -euo pipefail
app=$1
target=$2
[[ -d "$app" && "$target" == *.dmg ]] || exit 1
codesign --verify --deep --strict "$app"
tmp=$(mktemp -d)
mounted=0
cleanup() {
  if [[ $mounted == 1 ]]; then hdiutil detach "$tmp/mounted" >/dev/null || return 1; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/volume"
ditto "$app" "$tmp/volume/Shurongo.app"
ln -s /Applications "$tmp/volume/Applications"
echo "Building drag-to-Applications disk image..."
# makehybrid can add Finder metadata to signed executables. Preserve the
# original bundle and check a copy from the final mounted image below.
hdiutil create -srcfolder "$tmp/volume" -volname Shurongo -fs HFS+ -format UDZO "$tmp/Shurongo.dmg"
if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
  codesign --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$tmp/Shurongo.dmg"
  if [[ -n ${SHURONGO_NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$tmp/Shurongo.dmg" --keychain-profile "$SHURONGO_NOTARY_PROFILE" --wait
    xcrun stapler staple "$tmp/Shurongo.dmg"
  fi
fi
hdiutil verify "$tmp/Shurongo.dmg"
mkdir "$tmp/mounted"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$tmp/mounted" "$tmp/Shurongo.dmg" >/dev/null
mounted=1
[[ $(readlink "$tmp/mounted/Applications") == /Applications ]]
codesign --verify --deep --strict "$tmp/mounted/Shurongo.app"
ditto "$tmp/mounted/Shurongo.app" "$tmp/InstalledCopy.app"
codesign --verify --deep --strict "$tmp/InstalledCopy.app"
diff -qr "$app" "$tmp/InstalledCopy.app"
hdiutil detach "$tmp/mounted" >/dev/null
mounted=0
echo "Verified mounted app and installed copy against the ZIP."
mv "$tmp/Shurongo.dmg" "$target"
(cd "$(dirname "$target")" && shasum -a 256 "$(basename "$target")" >"$(basename "$target").sha256")
