#!/bin/bash
# Only updates repository metadata when explicitly requested.
set -euo pipefail
export GH_PAGER=cat GH_HOST=github.com
repo=ponickkhan/Shurongo
description='Open-source SSH workspace for macOS with Linux monitoring, project permissions for Claude Code and Codex, terminal search, SFTP, Amazon S3 and tunnels.'
site=https://ponickkhan.github.io/Shurongo/
topics=(macos swift swiftui ssh ssh-client terminal sftp amazon-s3 port-forwarding file-transfer developer-tools mcp server-monitoring)
case "${1:---preview}" in
  --preview) printf '%s\n' "$repo" "$description" "$site" "${topics[*]}"; exit 0 ;;
  --apply) ;;
  *) echo 'Usage: bash scripts/github-about.sh [--preview | --apply]' >&2; exit 2 ;;
esac
args=(--description "$description" --homepage "$site")
for topic in "${topics[@]}"; do args+=(--add-topic "$topic"); done
gh repo edit "$repo" "${args[@]}"
gh api "repos/$repo" --jq '{description,homepage,topics}' | python3 -c '
import json,sys
entry=json.load(sys.stdin)
description,site,*topics=sys.argv[1:]
if entry.get("description") != description or entry.get("homepage") != site:
    sys.exit("GitHub About did not match the expected description and website.")
missing=set(topics)-set(entry.get("topics") or [])
if missing:
    sys.exit("Missing GitHub topics: "+", ".join(sorted(missing)))
print("Verified GitHub About, website and topics. "+site)
' "$description" "$site" "${topics[@]}"
