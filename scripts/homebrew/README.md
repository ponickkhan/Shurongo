# Shurongo for Homebrew

This tap distributes [Shurongo](https://github.com/ponickkhan/Shurongo), a native SSH, SFTP and Amazon S3 client for macOS 14 or later. [Release notes](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.6)

## Install

If you installed manually, quit Shurongo and move the old copy out of Applications before switching to Homebrew.

Run the first line to install. Use the second **only if macOS can’t verify the developer** and you trust the installed copy.

```sh
brew install --cask ponickkhan/tap/shurongo
xattr -dr com.apple.quarantine /Applications/Shurongo.app
```

This beta is ad hoc signed and hasn’t been notarized by Apple. Homebrew 7 no longer offers the `--no-quarantine` flag. The second line removes the quarantine attribute from Shurongo and its contents, bypassing the usual first-open check for this copy.

Prefer to keep the macOS review step? After trying to open Shurongo, choose [System Settings → Privacy & Security → Open Anyway](https://support.apple.com/en-us/102445). Stop if macOS reports malware or damage.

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
