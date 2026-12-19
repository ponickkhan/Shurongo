#!/bin/bash
# Launch only the human-approval build. The test bundle has a distinct name and entry contract.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-both}" in
    both|claude|codex) ;;
    *) echo "Usage: $0 [claude|codex|both]" >&2; exit 2 ;;
esac
: "${OLONGHON_SOURCE:?Set OLONGHON_SOURCE to the Olonghon embedded checkout}"
bundle=${SHURONGO_LAB_BUNDLE:-}
if [[ -z "$bundle" ]]; then
    echo "Building the local investigation preview…"
    bundle=$(scripts/investigation-build.sh manual)
fi
[[ "$(basename "$bundle")" == ShurongoLab.app ]]
codesign --verify --strict --deep "$bundle"
echo "Review each request in Shurongo. Deny is the default. The client may use your AI subscription."
exec /usr/bin/python3 -I scripts/investigation.py "$bundle" "${1:-both}"
