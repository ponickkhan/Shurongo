# Shurongo for Homebrew

This tap distributes [Shurongo](https://github.com/ponickkhan/Shurongo), a native SSH, SFTP and Amazon S3 client for macOS 14 or later. [Release notes](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.9)

## Install

If you installed manually, quit Shurongo and move the old copy out of Applications before switching to Homebrew.

```sh
brew install --cask ponickkhan/tap/shurongo
```

**First launch** — Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

For a manual ZIP install, [verify the publisher signature](https://github.com/ponickkhan/Shurongo/blob/main/SECURITY.md#verify-a-release-zip) before opening the app.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

## Update

Finish transfers, stop tunnels and quit Shurongo before upgrading.

```sh
brew upgrade --cask ponickkhan/tap/shurongo
```

## Remove

```sh
brew uninstall --cask ponickkhan/tap/shurongo
```

A regular uninstall keeps your settings. Adding `--zap` moves the app’s preferences, saved connection and tunnel settings, and Activity history to the Trash. SSH private keys and Keychain entries stay on your Mac.
