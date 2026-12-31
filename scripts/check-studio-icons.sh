#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
folder=$(mktemp -d "$PWD/build/icon-check.XXXXXXXX")
swiftc -parse-as-library -module-cache-path "$PWD/build/modules" Studio/StudioPalette.swift Studio/FileMarks.swift Studio/Tests/FileIconsProof.swift -o "$folder/FileIconsProof"
"$folder/FileIconsProof"
