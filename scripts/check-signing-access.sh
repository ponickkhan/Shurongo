#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--require-password" ) ]]; then
    echo "Usage: bash scripts/check-signing-access.sh [--require-password]" >&2
    exit 2
fi
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
swiftc -O -suppress-warnings -D SIGNING_ACCESS_TOOL Tools/SignUpdate.swift -o "$temp/ShurongoReleaseSigner"
echo "Signing the temporary permissions checker."
codesign --force --options runtime --sign - "$temp/ShurongoReleaseSigner"
if [[ $# -eq 1 ]]; then
    echo "Requiring a password for local.shurongo.release-signing (Ed25519) in your login keychain."
    "$temp/ShurongoReleaseSigner" require-password
    echo "Checking the saved permissions in a fresh process…"
fi
"$temp/ShurongoReleaseSigner" check-access
