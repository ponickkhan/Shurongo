# Bundled Olonghon bridge

The source snapshot is based on Olonghon commit `22187b9` on `feature/embedded-v03`. Shurongo builds the private helper for each target architecture. Users need no Go, Olonghon checkout or background daemon.

The internal workflow package matches the upstream snapshot. The command has a Shurongo-specific extension in main.go and actions.go for typed project actions over the existing private channel. Both regular and preview builds use this copy. Keep the adapter and its tests when refreshing the upstream command. The local module retains only the build dependencies. For an update, copy those files and LICENSE from a reviewed revision, refresh the dependency checksums, then run `go test -race ./...` in this directory. Review any changes to the private approval protocol before packaging.
