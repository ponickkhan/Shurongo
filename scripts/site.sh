#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's|.*ShurongoReleaseTag</key><string>v\([^<]*\).*|\1|p' build.sh)
name="Shurongo-$version-macOS-universal.zip"
(cd dist && shasum -a 256 -c "$name.sha256")
python3 scripts/audit.py --zip "dist/$name"
staging=$(mktemp -d "$PWD/build/pages.XXXXXXXX")
mkdir -p "$staging/docs" "$staging/Terminal"
sed 's|../Assets/Shurongo-Midnight.png|brand.png|g;s|href="../LICENSE"|href="LICENSE"|g' site/index.html > "$staging"/index.html
cp -X LICENSE site/hosts.png site/share.png site/picker.png site/tunnels.png site/style.css site/preview.js "$staging"/
cp -X Assets/Shurongo-Midnight.png "$staging"/brand.png
cp -X "dist/$name" "dist/$name.sha256" BETA.md SECURITY.md "$staging"/
cp -X docs/Guide.md "$staging"/docs/
touch "$staging"/.nojekyll
cp -X Terminal/LICENSE "$staging/Terminal/"
if [[ -e dist/pages ]]; then
  backup=$(mktemp -d "$PWD/build/old-pages.XXXXXXXX")
  mv dist/pages "$backup/"
fi
mv "$staging" dist/pages
