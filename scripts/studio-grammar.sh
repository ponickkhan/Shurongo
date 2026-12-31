#!/bin/bash
set -euo pipefail
out=$1
root=Studio/Web/node_modules/prismjs
cp "$root/LICENSE" "$out/Prism-LICENSE"
{
  for grammar in core markup css clike javascript markup-templating php typescript jsx tsx python swift json bash sql go rust ruby java c cpp yaml toml markdown; do
    cat "$root/components/prism-$grammar.min.js"
    echo ';'
  done
  cat Studio/Web/Highlight.js
} > "$out/StudioGrammar.js"
