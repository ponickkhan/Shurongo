# Shurongo 0.1.0-beta.2

**Moving from Beta 1?** Download this build manually. Quit Shurongo after transfers finish and replace the app. Beta 2 adds update notices for future releases.

## What’s new

- Click **+** to choose a saved SSH host, your usual shell or Studio. Search hosts by name, address or group.
- Try **⌥⌘T** for Studio, an optional zsh profile with Tab completion, inline command hints and a Git-aware prompt. It skips personal startup files. Press **⌘,** for themes, typeface, cursor and scrollback.
- Star any host. Group and filter SSH, SFTP and S3 connections together.
- Drag files from one Finder folder into either pane and review before copying. Parallel S3 downloads use variable-size ranges and write into a private staging file.
- If macOS refuses a saved S3 Keychain item, retry or connect once with temporary input. Existing keys stay unchanged unless you explicitly save replacements.
- Automatic update checks contact GitHub once a day while active. Turn them off under **Shurongo → Check for Updates**. Installation stays manual.

## Download and verify

The release package contains `Shurongo-0.1.0-beta.2-macOS-universal.zip` and its matching `.zip.sha256` file. Download both files from the [GitHub prerelease](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.2).

Save both files to the same directory. In Terminal, run the following from that directory.

```sh
shasum -a 256 -c Shurongo-0.1.0-beta.2-macOS-universal.zip.sha256
```

A matching digest checks the downloaded bytes. It cannot establish the publisher’s identity by itself.

## Install

This preview is ad hoc signed. It has **no Developer ID signature or Apple notarization**. macOS may block downloaded copies. Follow [Apple’s guidance on opening apps safely](https://support.apple.com/en-us/102445). You can also build from the reviewed source using the README.

The universal binary targets macOS 14 or later on Apple silicon and Intel. Quit any running development copy after completing transfers. Unzip the download and move Shurongo.app to Applications. Launch it and open **Help → Shurongo Guide**. The beta shares local preferences with earlier Shurongo builds.

## Limits to consider

- Use test accounts and backups. Live server, third-party storage, Keychain prompt and clean Mac compatibility checks remain outstanding.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
