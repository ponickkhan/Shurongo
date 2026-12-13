#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/modules"
clang -c Sources/PTY.c -o build/PTY-download-test.o
swiftc -O -import-objc-header Sources/PTY.h build/PTY-download-test.o -parse-as-library \
  Sources/{Storage,TextFile,SFTP,SSHIdentity,S3Access,AWS,Host,Shell,SSHRun,VaultKeychain}.swift Tests/DownloadBenchmark.swift -o build/download-benchmark
build/download-benchmark
