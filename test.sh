#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
clang -c Sources/PTY.c -o build/PTY-test.o
common=(-import-objc-header Sources/PTY.h build/PTY-test.o -parse-as-library Sources/{Storage,TextFile,SFTP,SSHIdentity,S3Access,AWS,Host,Shell,SSHRun}.swift)
swiftc -D TESTING "${common[@]}" Sources/HostDirectory.swift Sources/VaultKeychain.swift Tests/Smoke.swift -o build/smoke
build/smoke
swiftc -D TESTING "${common[@]}" Sources/Share.swift Tests/ShareSmoke.swift -o build/share-smoke
build/share-smoke
swiftc -D TESTING "${common[@]}" Sources/{Browser,Activity}.swift Tests/{ShellSmoke,ActivitySmoke}.swift -o build/shell-smoke
build/shell-smoke
swiftc "${common[@]}" Tests/StorageSmoke.swift -o build/storage-smoke
build/storage-smoke
swiftc -parse-as-library Sources/Updates.swift Tests/UpdateSmoke.swift -o build/update-smoke
build/update-smoke
