#!/bin/bash
# Build an immutable index from macOS's system completion definitions only.
set -euo pipefail
mkdir -p "$1"
tmp=$(mktemp -d "$1/.index.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
env -i HOME="$tmp" PATH=/usr/bin:/bin LANG=en_US.UTF-8 /bin/zsh -dfc '
  fpath=(/usr/share/zsh/$ZSH_VERSION/functions)
  autoload -Uz compinit
  compinit -i -d "$HOME/completions"
'
test -s "$tmp/completions"
mv "$tmp/completions" "$1/completions"
