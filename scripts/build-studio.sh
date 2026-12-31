#!/bin/bash
set -euo pipefail
app=$1
mode=$2
shift 2
bash scripts/studio-git.sh "$app" "$@"
cp Studio/Gate/embedded/LICENSE "$app/Resources/Studio-Olonghon-LICENSE"
cp Studio/Web/Dockerfile "$app/Resources/Studio-Web.Dockerfile"
flags=(-Onone)
if [[ $mode == --studio-preview ]]; then flags+=(-D STUDIO_PREVIEW); fi
if [[ $mode == --release ]]; then flags=(-O); fi
cp Studio/Web/check.cjs "$app/Resources/studio-check.cjs"
if [[ ! -f Studio/Web/node_modules/@lezer/python/LICENSE || ! -x Studio/Web/node_modules/.bin/esbuild || ! -f Studio/Web/node_modules/prismjs/LICENSE ]]; then
  (cd Studio/Web && npm ci --ignore-scripts --no-fund --no-audit)
fi
Studio/Web/node_modules/.bin/esbuild Studio/Web/parser.js --bundle --platform=browser --main-fields=main \
  --define:process.arch='"x64"' --define:process.env.NODE_ENV='"production"' --global-name=StudioIndex \
  --outfile="$app/Resources/studio-web.js"
bash scripts/studio-grammar.sh "$app/Resources"
for dep in @lezer/common @lezer/highlight @lezer/lr @lezer/python php-parser parse5 entities css-tree mdn-data source-map-js @babel/parser @babel/helper-string-parser @babel/helper-validator-identifier @babel/types; do
  printf '\n\n%s\n' "$dep"
  cat "Studio/Web/node_modules/$dep/LICENSE"
done > "$app/Resources/Studio-Web-LICENSES"
gates=()
parsers=()
runtimes=()
sources=(Sources/TerminalColors.swift Sources/TerminalBadge.swift Sources/TerminalTabStyle.swift)
for f in Studio/*.swift; do
  case "$f" in
    *Checks.swift|*Tests.swift|*/Verification.swift) if [[ $mode != --studio-preview ]]; then continue; fi;;
  esac
  sources+=("$f")
done
for arch in "$@"; do
  dest="$PWD/build/studio-$arch"
  mkdir -p "$dest"
  goarch=$arch
  if [[ $arch == x86_64 ]]; then goarch=amd64; fi
  (cd Studio/Runtime && CGO_ENABLED=0 GOOS=darwin GOARCH=$goarch go build -trimpath -mod=readonly -buildvcs=false -o "$dest/studio-runtime" .)
  runtimes+=("$dest/studio-runtime")
  (cd Studio/Gate && CGO_ENABLED=0 GOOS=darwin GOARCH=$goarch go build -trimpath -mod=readonly -buildvcs=false -o "$dest/studio-gate" .)
  swiftc -module-cache-path "$PWD/build/modules" -target "$arch-apple-macosx14.0" -swift-version 5 -O Studio/Web/Index.swift -o "$dest/studio-index"
  parsers+=("$dest/studio-index")
  gates+=("$dest/studio-gate")
  echo "Building Studio for $arch..."
  swiftc -module-cache-path "$PWD/build/modules" -target "$arch-apple-macosx14.0" -swift-version 5 -parse-as-library -whole-module-optimization "${flags[@]}" \
    -enable-bare-slash-regex -I "$PWD/build/native-$arch" -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
    -emit-library -static -emit-module -module-name ShurongoStudio -emit-module-path "$dest/ShurongoStudio.swiftmodule" "${sources[@]}" -o "$dest/libShurongoStudio.a"
done
install_helper() {
  local output="$app/MacOS/$1"
  shift
  if [[ $# == 1 ]]; then cp "$1" "$output"; else lipo -create "$@" -output "$output"; fi
  if [[ -n ${SHURONGO_SIGN_IDENTITY:-} ]]; then
    codesign --force --options runtime --timestamp --sign "$SHURONGO_SIGN_IDENTITY" "$output"
  else
    codesign --force --options runtime --sign - "$output"
  fi
}
install_helper studio-gate "${gates[@]}"
install_helper studio-runtime "${runtimes[@]}"
install_helper studio-index "${parsers[@]}"
