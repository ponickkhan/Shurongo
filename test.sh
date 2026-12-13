#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
clang -c Sources/PTY.c -o build/PTY-test.o
common=(-import-objc-header Sources/PTY.h build/PTY-test.o -parse-as-library Sources/{Storage,TextFile,SFTP,SSHIdentity,S3Access,AWS,Host,Shell,SSHRun}.swift)
compiler=$(swiftc --version 2>&1)
suite() {
  local output="build/$1" start=$SECONDS key
  shift
  key=$( { printf '%s\n' "$compiler" "$@"; for file in Sources/PTY.h Sources/PTY.c "$@"; do
    if [[ "$file" == *.swift || "$file" == *.h || "$file" == *.c ]]; then shasum -a 256 "$file"; fi
  done; } | shasum -a 256)
  if [[ -x "$output" && -f "$output.key" && "$(cat "$output.key")" == "$key" ]]; then
    echo "Running $output (cached compilation)"
  else
    echo "Compiling ${output}…"
    swiftc "$@" -o "$output"
    echo "$key" > "$output.key"
  fi
  "$output"
  echo "Finished $output in $((SECONDS-start))s"
}
suite smoke -D TESTING "${common[@]}" Sources/HostDirectory.swift Sources/VaultKeychain.swift Tests/Smoke.swift
suite share-smoke -D TESTING "${common[@]}" Sources/Share.swift Tests/ShareSmoke.swift
suite shell-smoke -D TESTING "${common[@]}" Sources/{Browser,Activity}.swift Tests/{ShellSmoke,ActivitySmoke}.swift
suite storage-smoke "${common[@]}" Tests/StorageSmoke.swift
suite update-smoke -parse-as-library Sources/Updates.swift Sources/UpdateInstall.swift Tests/UpdateSmoke.swift
