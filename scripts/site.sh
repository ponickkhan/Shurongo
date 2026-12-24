#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's|.*ShurongoReleaseTag</key><string>v\([^<]*\).*|\1|p' build.sh)
name="Shurongo-$version-macOS-universal.zip"
(cd dist && shasum -a 256 -c "$name.sha256")
python3 scripts/audit.py --zip "dist/$name"
staging=$(mktemp -d "$PWD/build/pages.XXXXXXXX")
mkdir -p "$staging/docs" "$staging/Terminal"
for page in site/*.html; do
  sed 's|../Assets/Shurongo-Midnight.png|brand.png|g;s|href="../LICENSE"|href="LICENSE"|g' "$page" > "$staging/$(basename "$page")"
done
cp -X LICENSE site/*.png site/*.mp4 site/*.vtt site/style.css site/install.js "$staging"/
cp -X Assets/Shurongo-Midnight.png "$staging"/brand.png
dmg="${name%.zip}.dmg"
(cd dist && shasum -a 256 -c "$dmg.sha256")
cp -X "dist/$dmg" "dist/$dmg.sha256" "dist/$name" "dist/$name.sha256" BETA.md SECURITY.md "$staging"/
cp -X docs/Guide.md docs/Persistent-Terminals.md "$staging"/docs/
python3 scripts/update_feed.py "v$version" "$staging/updates.json" --archive "dist/$name" --previous dist/pages/updates.json
touch "$staging"/.nojekyll
cp -X Terminal/LICENSE "$staging/Terminal/"
if [[ -e dist/pages ]]; then
  backup=$(mktemp -d "$PWD/build/old-pages.XXXXXXXX")
  mv dist/pages "$backup/"
fi
mv "$staging" dist/pages
