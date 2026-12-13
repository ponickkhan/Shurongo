# Shurongo 0.1.0-beta.6

This beta is ad hoc signed and has no Apple notarization. macOS may block launch. Use test data and keep backups.

## What’s new

- Use **⌘K** to find connections, jump to a terminal or start a tunnel.
- Choose **Test connection** before saving an SSH, SFTP or S3 connection. SFTP supports password login and optional Keychain storage.
- Duplicate a connection or tunnel, save connection templates, and use **Select** for batch grouping, favorites and copies.
- Check local and SOCKS listening ports and switch to an available alternative when there’s a conflict.
- Follow macOS light and dark appearance. Review file properties, edit text files and check the activity log.
- Save encrypted connection backups to a file or sign in with Google or email for an optional online snapshot. **Stay signed in on this Mac** saves a refresh token in Keychain. Keep your separate backup password safe.

## First install

[Download the universal disk image](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.6/Shurongo-0.1.0-beta.6-macOS-universal.dmg) and its matching .dmg.sha256 file. In their folder, run `shasum -a 256 -c Shurongo-0.1.0-beta.6-macOS-universal.dmg.sha256`. Open the DMG, drag Shurongo to Applications, eject the image and launch the app from Applications. Existing Homebrew users should use the upgrade command below.

## Install with Homebrew

On macOS 14 or later, install the app from the [Shurongo tap](https://github.com/ponickkhan/homebrew-tap). If you installed manually, quit Shurongo and move the old copy out of Applications first.

```sh
brew install --cask ponickkhan/tap/shurongo
```

Already installed through Homebrew? Finish transfers, quit the app and run

```sh
brew update && brew upgrade --cask ponickkhan/tap/shurongo
```

From Beta 5 onward, use **Shurongo → Check for Updates → Download update**. When ready, choose **Install & Restart**. Homebrew manages cask updates in the background. Official ZIP builds verify a signed update before installation.

## Download and verify

The release package contains `Shurongo-0.1.0-beta.6-macOS-universal.zip` and its matching `.zip.sha256` file. Download both files from the [GitHub prerelease](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.6).

Save both files to the same directory. In Terminal, run the following from that directory.

```sh
shasum -a 256 -c Shurongo-0.1.0-beta.6-macOS-universal.zip.sha256
```

A matching digest checks the downloaded bytes. It cannot establish the publisher’s identity by itself.

## Install the ZIP manually

This preview is ad hoc signed. It has **no Developer ID signature or Apple notarization**. macOS may block downloaded copies. Follow [Apple’s guidance on opening apps safely](https://support.apple.com/en-us/102445). You can also build from the reviewed source using the README.

The universal binary targets macOS 14 or later on Apple silicon and Intel. Quit any running development copy after completing transfers. Unzip the download and move Shurongo.app to Applications. Launch it and open **Help → Shurongo Guide**. The beta shares local preferences with earlier Shurongo builds.

## Limits to consider

- Use test accounts and backups. Live server, third-party storage, Keychain prompt and clean Mac compatibility checks remain outstanding.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
