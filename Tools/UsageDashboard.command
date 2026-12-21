#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
report=$(python3 -B Tools/firebase_dashboard.py "$@")
open "$report"
