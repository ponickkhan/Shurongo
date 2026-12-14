# Shurongo 0.1.1-beta.9

## Beta 9.1 security update

### What’s new

- Saved S3 keys now work only with the original connection and server. Before upgrading, make sure you can access your keys. On first use, check the server address and enter your keys again. Choose **Save replacement keys in macOS Keychain** to remember them, or **Connect once** for a single session. AWS profiles are unchanged.
- The terminal checks the active pane again when input arrives. On production hosts, choose **Review pasted text** to inspect a multiline paste before sending it. Longer previews are truncated.
- The bundled Share helper now uses Go 1.27.5 on Apple silicon and Intel.
- For manual installs, you can [verify the ZIP signature](https://github.com/ponickkhan/Shurongo/blob/main/SECURITY.md#verify-a-release-zip) with a trusted publisher key.
- Pasted control characters are removed. Review the warning before sending filtered text, including on local terminals. The confirmation shows when a preview is incomplete.
- SFTP, S3 and Share downloads receive macOS quarantine metadata. Share uses fresh settings for each transfer.
- In-app Homebrew updates verify the publisher signature and cask checksum before installation. Direct updates check the signed ZIP again after the app quits.
- The terminal restores keyboard focus after maximizing and restoring a split. Backup previews highlight the creation date.

## Before updating

Finish transfers and check active terminals and tunnels in every project. Saved layouts retain connection references. Running processes, terminal output and queued transfers end when you quit.

## Install or update

See the [installation guide](https://github.com/ponickkhan/Shurongo#install-on-your-mac). This beta is ad hoc signed and has no Apple notarization. If macOS can’t verify the developer, verify your download before choosing **System Settings → Privacy & Security → Open Anyway**.

For a manual install, keep the checksum file beside the matching [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.zip) or [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.dmg). In Downloads, run the command for your package.

```sh
shasum -a 256 -c Shurongo-0.1.1-beta.9-macOS-universal.zip.sha256
```

```sh
shasum -a 256 -c Shurongo-0.1.1-beta.9-macOS-universal.dmg.sha256
```

## Limits to consider

- The keyboard routing check passed with two local terminal recorders in both split orientations. It covered Find, workspace search, maximizing and restoring a pane, switching projects and cancelling a production paste.
- The Firebase tests use simulated responses. Emulator tests and confirmation of the deployed Firestore rules remain open. Keep a separate local backup.
- The release audit checks the bundled terminal renderer and stylesheet against pinned file digests. The exact upstream xterm.js and FitAddon versions remain unconfirmed.
- Use test accounts and backups. The search fixtures used disposable SSH streams. The earlier MySQL checks covered tunnels. Third-party storage, Keychain prompts and clean Mac upgrades still need wider testing.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
