#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
version=$(sed -n 's|.*ShurongoReleaseTag</key><string>v\([^<]*\).*|\1|p' build.sh)
name="Shurongo-$version-macOS-universal"
if [[ ${1:-} != --reviewed ]]; then python3 scripts/audit.py --staged .; fi
bash test.sh
bash build.sh --release
app=build/release/Shurongo.app
python3 scripts/check-studio-portable.py "$app"
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/Shurongo" -verify_arch arm64 x86_64
lipo "$app/Contents/MacOS/studio-gate" -verify_arch arm64 x86_64
lipo "$app/Contents/MacOS/studio-index" -verify_arch arm64 x86_64
for helper in MacOS/studio-runtime Helpers/git Helpers/git-remote-https; do
    lipo "$app/Contents/$helper" -verify_arch arm64 x86_64
    codesign --verify --strict "$app/Contents/$helper"
done
lipo "$app/Contents/MacOS/olonghon-mcp" -verify_arch arm64 x86_64
lipo "$app/Contents/MacOS/investigation-relay" -verify_arch arm64 x86_64
lipo "$app/Contents/Helpers/ShurongoUpdater" -verify_arch arm64 x86_64
lipo "$app/Contents/Helpers/shurongo" -verify_arch arm64 x86_64
lipo "$app/Contents/Helpers/croc" -verify_arch arm64 x86_64
bash scripts/check-studio.sh "$app"
mkdir -p dist
package() {
  local temp
  temp=$(mktemp -d "$PWD/build/zip.XXXXXXXX")
  (cd build/release && /usr/bin/zip -Xqr "$temp/app.zip" Shurongo.app)
  mv "$temp/app.zip" "dist/$name.zip"
  rmdir "$temp"
}
package
if [[ -n ${SHURONGO_NOTARY_PROFILE:-} ]]; then
  : "${SHURONGO_SIGN_IDENTITY:?Developer ID signing identity required for notarization}"
  xcrun notarytool submit "dist/$name.zip" --keychain-profile "$SHURONGO_NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute "$app"
  package
else
  echo "Local preview only. No Apple notarization requested."
fi
python3 scripts/audit.py --zip "dist/$name.zip"
(cd dist && shasum -a 256 "$name.zip" > "$name.zip.sha256" && shasum -a 256 -c "$name.zip.sha256")
