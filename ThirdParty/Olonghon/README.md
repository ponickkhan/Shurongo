# Bundled Olonghon bridge

The source snapshot is from Olonghon commit `22187b9` on `feature/embedded-v03`. Shurongo builds the private helper for each target architecture. Users need no Go, Olonghon checkout or background daemon.

The command, bridge and tests match the upstream files at the same paths. The local module retains only the build dependencies. For an update, copy those files and LICENSE from a reviewed revision, refresh the dependency checksums, then run `go test -race ./...` in this directory. Review any changes to the private approval protocol before packaging.
