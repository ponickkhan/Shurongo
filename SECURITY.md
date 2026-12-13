# Security and privacy

This is a beta. Use disposable test data, restricted credentials and a trusted Mac account. No public security audit is claimed.

## Live file sharing

Starting a share launches the bundled croc helper. It may use LAN discovery and public croc relays. Treat transfer codes as secrets. Shurongo passes them in the child environment, never as command arguments, and discards the helper’s raw output. Copying a code puts it on the system clipboard where other apps and clipboard history may retain it. The Share page keeps up to 20 recent transfers in memory for the current window. Clear them with **Clear recent**. Codes are removed from the transfer list when each transfer ends.

Starting a download accepts every file offered by the sender. Only use trusted codes and check available space. Shurongo receives into a private staging folder and renames it on success. Forced shutdowns can leave partial files. Do not run untrusted downloads.

## Editing files

The built-in editor keeps unsaved text in memory. Local and SFTP saves stage a temporary file beside the original. A crash or lost connection can leave a staged file. **Open With** writes a temporary copy on this Mac and shares it with the app you select. That app may sync or retain the contents. Use the built-in editor for sensitive files. Review [editing limits](docs/Guide.md) before working on shared servers.

## What stays on this Mac

- Hostnames, usernames, ports, paths, profile names, key references and snippets are saved in local preferences. Snippets are plain text. Never put credentials in a snippet or connection label.
- Linked SSH private keys stay at their original paths. Generated and imported keys use `~/.ssh/shurongo/`. Passphrase protection defaults to on. Anyone with a readable unencrypted key can use it. Unlinking an identity does not delete its files or saved passphrase.
- Saved S3 keys use macOS Keychain. Existing AWS profiles can be read from local configuration. One-time credentials stay with the open pane and any transfers using them.
- Activity recording starts enabled. The local JSON history includes host and bucket names. It excludes terminal content, raw errors, credentials, filenames and paths. Disable or clear it from **Activity log**. Exported copies are separate.
- OpenSSH can read your SSH configuration and update known hosts. Confirm fingerprints before trusting new servers. Saved SSH hosts can query the remote operating system on first login. Disable that option under Advanced settings if needed.
- Use only trusted HTTPS endpoints for S3-compatible storage. Keep credentials scoped to the intended service.

## Update checks

By default, the active app checks the public Shurongo releases feed on api.github.com once a day. GitHub receives normal network metadata such as your IP address. The app compares versions locally and sends no host list, activity history, keys or account credentials. Check times, the available version and any skipped version stay in local preferences. Disable automatic requests in **Shurongo → Check for Updates**. Download and installation are manual.

## Reporting issues

For a suspected security issue, use GitHub private vulnerability reporting if enabled or contact the maintainer privately. Do not post credentials, private keys, raw logs or real server details in public. Revoke exposed credentials at their issuer. Removing a local reference does not revoke access.

## Installing app updates

Daily checks only look for releases. Installing requires your approval. Homebrew installations fetch and verify the cask through Homebrew and check its version again before upgrading. Official ZIP installations use the Ed25519 public key in the installed app to verify a signature covering the release tag and archive digest before extraction. The updater checks bundle identity, version and code integrity. Trust in the first download still matters. A publisher signature does not replace Apple notarization.
