# Shurongo 0.1.0-beta.4

This beta is ad hoc signed and has no Apple notarization. macOS may block launch. Use test data and keep backups.

## What’s new

- Open **Share** with **⌘6**. Drop local files, create a code and send it privately. The other person enters the code in Receive and chooses a download folder.
- Run multiple sends and downloads together. Each transfer has its own progress and stop control. **Stop all** leaves completed files intact.
- Share includes croc 11.5.4. Both devices must stay online. Additional simultaneous sends use the public relay. Accept codes only from trusted people.
- Homebrew users can start future updates from the app after confirming. ZIP installations still update manually.

## Install with Homebrew

On macOS 14 or later, install the app from the [Shurongo tap](https://github.com/ponickkhan/homebrew-tap). If you installed manually, quit Shurongo and move the old copy out of Applications first.

```sh
brew install --cask ponickkhan/tap/shurongo
```

Already installed through Homebrew? Finish transfers, quit the app and run

```sh
brew update && brew upgrade --cask ponickkhan/tap/shurongo
```

Starting with Beta 4, Homebrew installations can start future upgrades from **Shurongo → Check for Updates → Quit & Update with Homebrew**. Confirm to run the upgrade in Terminal, then reopen Shurongo. The tap may update shortly after GitHub.

## Download and verify

The release package contains `Shurongo-0.1.0-beta.4-macOS-universal.zip` and its matching `.zip.sha256` file. Download both files from the [GitHub prerelease](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.4).

Save both files to the same directory. In Terminal, run the following from that directory.

```sh
shasum -a 256 -c Shurongo-0.1.0-beta.4-macOS-universal.zip.sha256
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
