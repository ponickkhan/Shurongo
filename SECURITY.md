# Security and privacy

This is a beta. Use disposable test data, restricted credentials and a trusted Mac account. No public security audit is claimed.

## Project agents

Shurongo uses the [bundled Olonghon bridge](ThirdParty/Olonghon) and local policy checks to enforce permissions for its own agent tools. Access is opt-in for a project and client. Use a restricted SSH identity, classify the host correctly and check permissions before linking a folder. Linking applies to chats started by that client in that exact folder. External MCP programs execute with your local account permissions. Only connect programs you trust.

Tool descriptions, authorized results and prompts can reach the AI provider. Treat logs and other remote output as untrusted and potentially sensitive. Activity records decisions and result sizes. Avoid putting secrets in tool names. Review [agent permissions and limits](docs/ProjectTools.md) before granting access. Independent client tools and direct connections can bypass Shurongo. Revocation cannot reverse an action that was already sent.

Each in-app conversation belongs to a project and client. By default the app keeps conversation text in memory until quit. Explicitly saved conversations use AES-GCM with a local Keychain key. This protects files at rest within the limits of the Mac account. The app can read them when that key is available. Shurongo connection backups exclude chat files. Mac backups may retain copies.

Recent exchanges can be sent back to the same provider on a follow-up. A transcript can include untrusted instructions or secrets. Use the context toggle or start a fresh tab to avoid forwarding it. History does not renew an access grant. Each turn launches a new client process and goes through the current policy. See [chat controls](docs/ProjectTools.md#work-on-multiple-issues-in-agents).

## Verify a release ZIP

Obtain the Ed25519 **public** update key over a separate trusted channel, for example from an administrator who has already verified a previous install. A checksum or key served beside a download cannot independently identify its publisher. If you have no trusted key, publisher identity remains unverified.

Download the ZIP and its matching `.zip.sig` from the release. Keep them together. From a reviewed source checkout, use the expected release tag and a trusted key. This example reads the key from a **previously trusted** installation before replacing it. For a first install, substitute the independently obtained Base64 public key for the first line.

```sh
publisher=$(plutil -extract ShurongoUpdateKey raw /Applications/Shurongo.app/Contents/Info.plist)
swift Tools/VerifyUpdate.swift v0.1.1-beta.19 ~/Downloads/Shurongo-0.1.1-beta.19-macOS-universal.zip "$publisher"
```

Stop if verification fails. This verifies the ZIP and tag only. The DMG has a separate checksum. The beta is ad hoc signed and has no Apple notarization.

## Saved credentials

This build uses the file-based macOS Keychain for SFTP passwords, S3 keys and optional account refresh tokens. Access follows the item's permissions and the Keychain lock state. Locking the screen alone does not guarantee that Keychain is locked. Use session-only credentials if you require that protection.

Since Beta 9.1, Shurongo checks the S3 connection ID, provider and exact custom HTTPS endpoint before returning credentials. The default AWS endpoint allows region changes. Older entries have no server binding, so check the destination and enter keys again. **Connect once** leaves the old record untouched. Saving replacement keys updates the existing item.

## Monitoring and alerts

Mac checks use your saved SSH access. Security references, event history, pending notifications and usage summaries are stored locally. Metric history excludes process names and IDs. Channel credentials are saved in Keychain. Notification providers receive the configured label and selected events. Use a label that is safe to display on a locked phone.

**Always On** installs a scheduled Python check on the selected Linux server. **External availability** installs the check on a separate observer. Both copy the selected notification credentials to private files readable by the remote account and its administrators. Use dedicated credentials and trusted accounts. The observer also stores the URL or SSH address it checks. Keep secrets out of URLs. The monitored server’s SSH key is never copied to the observer.

Pausing a Mac channel, quitting Shurongo and forgetting a connection do not stop remote checks. Remove scheduled checks before retiring a server. If you lose access, revoke the notification credentials with the provider and arrange for the server administrator to remove the job and its files. [Setup, limitations and removal](docs/ProjectTools.md#keep-checking-when-the-mac-is-offline)

## Tunnel alerts

The bell in the forwarding panel controls optional macOS notifications. Banners describe the event without server names, ports or credentials. Shurongo uses the tunnel’s local identifier to open the corresponding row when you click an alert. Notifications can appear on the lock screen depending on your Mac settings.

## Studio and persistent terminals

Studio is an optional local zsh profile. It uses a bundled completion index on the matching system zsh version. Project hints inspect filenames only. Commands typed in the shell stay in its memory by default. Drafts explicitly saved through Compose are plain text in project preferences. Use **Clear saved** before sharing a Mac. Never save credentials.

A persistent shell keeps running after its window closes. The local helper uses a private Unix socket. Any process with the same Mac user identity can inspect its output, submit commands and end it. This includes agents running as that user. Project permissions for agent tools do not govern that socket. Keep secrets and privileged sessions out of this preview. Choose **End terminal** to stop a persistent shell. See [persistent terminals](docs/Persistent-Terminals.md).

## Terminal search

Find across sessions and Follow read normal terminal buffers in the current workspace. Switching projects keeps running sessions and their in-memory search state. A search sends the literal query to included local renderers. They return temporary excerpts and line references. These actions do not write to a shell, start another login or store queries and excerpts in Activity, preferences or connection backups. Excerpts can reveal sensitive output from background tabs. Close the panel before sharing your screen. Closing search leaves the original scrollback and any shell history intact.

## Optional pilot measurement

Off by default. Enabling the report creates a fresh random identifier in local preferences. It links that enrollment’s updates and is separate from account data and backups. The [pilot guide](docs/Pilot.md) documents the entire payload. There are no host identifiers, machine identifiers, client names, arbitrary event fields, prompts or tool results. Local mode never uploads. If this build includes a receiver, automatic reporting requires separate explicit consent for that exact destination. The receiver and network infrastructure can see the source IP while handling requests. Disable access logs and keep the database and exports private. Clearing the local report stops future uploads but does not recall prior submissions.

In Firebase pilot builds, automatic reporting uses an independent anonymous login and the shurongoPilotV1 collection. Google can see IP addresses and write timestamps. Rules restrict client writes to the owner’s cumulative milestones and deny client reads. The private maintainer tool uses Google Cloud access to query counts only. An opted-in app can retry an unsent report when it returns to the foreground.

## Optional accounts and backups

Shurongo sends no personal account requests on launch. Google sign-in uses a regular system browser session, a random state and PKCE. The browser can reuse its Google login. Signing out of Shurongo leaves the browser session intact. Email sign-in sends credentials to Firebase Authentication over HTTPS. Firebase processes account identity, email and login metadata. By default, session tokens stay in memory until sign-out or quit. If you opt into **Stay signed in on this Mac**, the Firebase refresh token is stored in this Mac’s login Keychain. Opening Account uses it to renew the session. Sign out to remove it. Connection templates are local preferences and can contain server details and SSH key references. They exclude passwords and S3 access keys. There is no analytics SDK. The Firebase Apple client configuration is public and cannot replace server-side access controls.

Connections and Port forwarding keep local usage counts and last successful connection times by ID. These preferences are separate from Activity and excluded from connection backups. Turn off **Remember usage on this Mac** in each sort menu to clear and disable that history. Manual ordering stores only item IDs.

Project definitions include names, local and remote folder paths, layout positions and saved target references in local preferences. Encrypted backups include layouts, remote file bookmarks, environment labels and display names. Local paths, original identifiers, fingerprints, key references, tunnel rules and commands are excluded. Restored targets require explicit selection. Treat labels and folder names as sensitive. A shell can report its own working directory via OSC 7. Shurongo only offers matching host paths in the SFTP menu and requires an explicit click.

Manual backups use AES-256-GCM with a random nonce and a key derived locally from a separate password using PBKDF2-HMAC-SHA256, 600,000 iterations and a random 16-byte salt. Online backups authenticate the Firebase user ID as additional data. Firestore stores an encrypted blob under the account ID and can observe timestamps and size. The supplied rules require verified ownership. Account compromise can still result in deletion, replacement or offline password guessing. Use strong unique passwords and keep a separate copy. Encryption does not protect an unlocked Mac, local preferences or secrets typed into metadata fields. See [configuration and verification](docs/Accounts.md).

## Live file sharing

Starting a share launches the bundled croc helper. It may use LAN discovery and public croc relays. Treat transfer codes as secrets. Shurongo passes them in the child environment, never as command arguments, and discards the helper’s raw output. Copying a code puts it on the system clipboard where other apps and clipboard history may retain it. The Share page keeps up to 20 recent transfers in memory for the current workspace. Clear them with **Clear recent**. Codes are removed from the transfer list when each transfer ends.

Starting a download accepts every file offered by the sender. Only use trusted codes and check available space. Shurongo receives into a private staging folder and renames it on success. Forced shutdowns can leave partial files. Do not run untrusted downloads.

## Editing files

The built-in editor keeps unsaved text in memory. Local and SFTP saves stage a temporary file beside the original. A crash or lost connection can leave a staged file. **Open With** writes a temporary copy on this Mac and shares it with the app you select. That app may sync or retain the contents. Use the built-in editor for sensitive files. Review [editing limits](docs/Guide.md) before working on shared servers.

## Transfer recovery in Beta 10

The transfer journal lives in the current account’s Application Support folder under Shurongo/Transfers. It stores filenames, paths, project and connection identifiers, endpoint fingerprints, object tags, multipart IDs and integrity checkpoints. Directory permissions restrict access to the account. These records are not encrypted against software running as you. The journal is separate from project preferences, account backup and Activity exports. No queue login occurs on launch.

Partial files can outlive the app. Do not share the journal, staging files or private diagnostic output. Resume only on trusted endpoints. An S3 object tag is a condition for reading the same version, never proof of a whole-file digest. SFTP verification requires remote read access. Other writers can race filesystem operations, so use a private destination. Review completed files and outstanding multipart charges after a transport failure.

## What stays on this Mac

- Hostnames, usernames, ports, paths, profile names, key references and snippets are saved in local preferences. Snippets are plain text. Never put credentials in a snippet or connection label. Filled values are excluded from the saved template. Inserting text can expose it to the shell, terminal scrollback or a remote program. Use trusted commands and inputs. Shell quoting does not prevent a program from treating arguments as options, code or sensitive paths. Manual terminal snippets bypass the Agents policy checks.
- Linked SSH private keys stay at their original paths. Generated and imported keys use `~/.ssh/shurongo/`. Passphrase protection defaults to on. Anyone with a readable unencrypted key can use it. Unlinking an identity does not delete its files or saved passphrase.
- SFTP password mode uses a direct OpenSSH connection and asks before trusting new host keys. Verify the fingerprint with the server administrator. Only opt in to **Remember password** on a trusted Mac. The Keychain entry is bound to the username, server and port. Turning off Remember password and saving, or removing the host, removes the saved password.
- Saved S3 keys use macOS Keychain. Existing AWS profiles can be read from local configuration. One-time credentials stay with the open pane and any transfers using them.
- Activity recording starts enabled. The local JSON history includes host and bucket names. It excludes terminal content, raw errors, credentials, filenames and paths. Disable or clear it from **Activity log**. Exported copies are separate.
- OpenSSH can read your SSH configuration and update known hosts. Confirm fingerprints before trusting new servers. Saved SSH hosts can query the remote operating system on first login. Disable that option under Advanced settings if needed.
- Use only trusted HTTPS endpoints for S3-compatible storage. Keep credentials scoped to the intended service.

## Saved tunnels

A standalone tunnel can stay active after closing the window if you choose that behavior. Stop it from the menu bar or quit Shurongo. Automatic retries recheck the saved connection, use strict SSH host verification and disable interactive password prompts. Interactive login responses remain outside saved tunnel settings. Reconnect and background settings stay on this Mac.

MySQL checks read a single bounded packet from the configured loopback listener. The app never sends a MySQL login or a query. The result is a protocol indication only. A server may count an incomplete handshake. Activity records the check outcome and local port without the packet contents or raw SSH diagnostics.

## Update checks

By default, the active app checks the public [Shurongo release list](https://ponickkhan.github.io/Shurongo/updates.json) on GitHub Pages once a day and retries failed checks with increasing delays. GitHub receives normal network metadata such as your IP address. The app compares versions locally and sends no host list, activity history, keys or account credentials. Local preferences store check and retry times, the available version, release highlights, package size, and reminder and skip choices. Disable automatic requests in **Shurongo → Check for Updates**. Download and installation are manual.

## Reporting issues

For a suspected security issue, use GitHub private vulnerability reporting if enabled or contact the maintainer privately. Do not post credentials, private keys, raw logs or real server details in public. Revoke exposed credentials at their issuer. Removing a local reference does not revoke access.

## Downloaded files

Shurongo applies macOS quarantine metadata to files received over SFTP, S3 or Share before moving them out of the staging folder. Destinations must support this metadata. Share accepts regular files and folders and uses a private temporary home for each transfer. Inspect unfamiliar files before opening them.

SFTP and S3 downloads use the listed file size as a ceiling. For a missing size the limit is 256 MiB. This does not reserve disk space across concurrent jobs. Review a backup’s creation date before restoring. Authentication of encrypted data alone cannot establish that a backup is the newest copy.

## Installing app updates

In-app updates require approval. The HTTPS feed provides release tags, display notes and optional archive sizes. It cannot select a download host, supply a signing key or run code. A stale or compromised feed can hide an update or present misleading notes. Shurongo constructs package and signature URLs from validated tags on its fixed GitHub Releases path.

Shurongo verifies the Ed25519 signature over the release tag and ZIP digest with the public key embedded in the installed app. The helper verifies the bytes again before extraction, checks the staged bundle identity, version, public key and code signature, then swaps the apps. It attempts to restore the old copy if reopening fails.

This path is the same for Homebrew and direct installs. The updater never calls Homebrew or edits its receipts. Installing or upgrading from the command line uses Homebrew’s own checks. Only use taps you trust.

The initial download requires independent trust. Publisher signatures and Apple notarization serve different purposes.
