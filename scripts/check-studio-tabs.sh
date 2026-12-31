#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
folder=$(mktemp -d "$PWD/build/tab-check.XXXXXXXX")
{
  echo "import SwiftUI"
  sed -n '/^extension TerminalTabColors/,/^}/p' Studio/Components.swift
} > "$folder/TabPalette.swift"
swiftc -parse-as-library -module-cache-path "$PWD/build/modules" Studio/StudioPalette.swift Sources/TerminalTabStyle.swift \
    "$folder/TabPalette.swift" Studio/TabStrip.swift Studio/ShellProfile.swift Studio/Tests/TabStripProof.swift -o "$folder/TabStripProof"
"$folder/TabStripProof"

swiftc -parse-as-library -module-cache-path "$PWD/build/modules" Studio/EditorLayout.swift Studio/Tests/EditorLayoutProof.swift -o "$folder/EditorLayoutProof"
"$folder/EditorLayoutProof"
