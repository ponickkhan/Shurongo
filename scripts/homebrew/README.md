# Shurongo for Homebrew

This tap distributes [Shurongo](https://github.com/ponickkhan/Shurongo), a native SSH, SFTP and Amazon S3 client for macOS 14 or later. [Website](https://ponickkhan.github.io/Shurongo/) · [Guide](https://github.com/ponickkhan/Shurongo/blob/main/docs/Guide.md) · [Release notes](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.14)

## Install

If you installed manually, quit Shurongo and move the old copy out of Applications before switching to Homebrew.

```sh
brew install --cask ponickkhan/tap/shurongo
```

If Homebrew reports an untrusted tap, [review the cask](https://github.com/ponickkhan/homebrew-tap/blob/main/Casks/shurongo.rb). If you trust it, run `brew trust --cask ponickkhan/tap/shurongo` and repeat the install.

**First launch** — Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

For a manual ZIP install, [verify the publisher signature](https://github.com/ponickkhan/Shurongo/blob/main/SECURITY.md#verify-a-release-zip) before opening the app.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

## Update

Choose **Shurongo → Check for Updates** and then **Update Now**. Shurongo verifies the signed download. Finish transfers, stop tunnels and save your work before choosing **Install & Restart**.

If Beta 12 restarts without updating, quit Shurongo, run `brew update` to fetch the corrected tap, then run `brew upgrade --cask ponickkhan/tap/shurongo`. Starting with Beta 13, the in-app updater works independently of Homebrew.

Homebrew lists the app version and build together. For example, `0.1.1,16` means Beta 14. **About Shurongo** shows the release name.

After an in-app update, Homebrew may still list the previous receipt until its next upgrade check. With Homebrew 7 and the current tap, `brew upgrade --cask ponickkhan/tap/shurongo` refreshes a matching installation without downloading the app again. If the tap has a newer build, that command upgrades the app. Use `--dry-run` first to preview the result without updating the receipt.

## Remove

```sh
brew uninstall --cask ponickkhan/tap/shurongo
```

A regular uninstall keeps your settings. Adding `--zap` moves the app’s preferences, saved connection and tunnel settings, and Activity history to the Trash. SSH private keys and Keychain entries stay on your Mac.
