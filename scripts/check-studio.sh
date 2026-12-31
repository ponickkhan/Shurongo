#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-build/Shurongo.app}
export STUDIO_TEST_APP="$(cd "$app" && pwd)"
export SHURONGO_STUDIO_RUNTIME="$STUDIO_TEST_APP/Contents/MacOS/studio-runtime"
for helper in studio-gate studio-index studio-runtime; do
  lipo "$app/Contents/MacOS/$helper" -verify_arch "$(uname -m)"
  codesign --verify --strict "$app/Contents/MacOS/$helper"
done
for helper in git git-remote-https; do
  codesign --verify --strict "$app/Contents/Helpers/$helper"
done
(cd Studio/Runtime && go test ./...)
(cd Studio/Gate && go test ./...)
python3 scripts/check-studio-portable.py "$app"
python3 -B Studio/project_test.py
python3 -B Studio/graph_test.py
python3 -B Studio/web_test.py -v
bash scripts/check-studio-editor.sh
bash scripts/check-studio-tabs.sh
bash scripts/check-studio-icons.sh
if [[ ${STUDIO_DOCKER_CHECKS:-} == 1 ]]; then
  for test in git_test regression_test test; do
    python3 -I "Studio/$test.py"
  done
fi
