#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
folder=$(mktemp -d "$PWD/build/editor-check.XXXXXXXX")
bash scripts/studio-grammar.sh "$folder"
# The same palette and language sources used by the app, without the SwiftTerm view layer.
sed '/^struct StudioPress/,$d; /import SwiftTerm/d; /func fileIcon/d' Studio/Components.swift > "$folder/Palette.swift"
swiftc -parse-as-library -module-cache-path "$PWD/build/modules" "$folder/Palette.swift" Studio/StudioPalette.swift Studio/Tests/EditorProof.swift Studio/LineNumbers.swift Studio/SyntaxStyle.swift Studio/EditorAppearance.swift Studio/SourceSyntax.swift Studio/EditorGrammar.swift -o "$folder/EditorProof"
"$folder/EditorProof"
