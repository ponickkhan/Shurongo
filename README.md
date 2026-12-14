<p align="center"><img src="Assets/Shurongo-Midnight.png" width="108" alt="Shurongo"></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>SSH terminals, SFTP, Amazon S3 and database tunnels for Mac</strong></p>
<p align="center"><a href="LICENSE">Open source · MIT</a> &nbsp; · &nbsp; Beta 9.1 &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel</p>
<p align="center"><a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.9">Download Beta 9.1</a> &nbsp;·&nbsp; <a href="BETA.md">Installation</a> &nbsp;·&nbsp; <a href="docs/Guide.md">User guide</a> &nbsp;·&nbsp; <a href="SECURITY.md">Security and privacy</a></p>

Save an SSH host once. Open a shell in your project directory, browse files in a separate pane or forward a database port without a terminal tab. Shurongo uses SwiftUI, system OpenSSH and a local terminal renderer. S3 works without the AWS CLI.

## Install on your Mac

**Beta 9.1 · macOS 14 Sonoma or later · Apple silicon and Intel**

Shurongo is 100% open source under the [MIT license](https://github.com/ponickkhan/Shurongo/blob/main/LICENSE). It uses macOS’s built-in OpenSSH client and stores saved SFTP passwords and S3 keys in Keychain. No account is required. [Audit the source](https://github.com/ponickkhan/Shurongo) or [build it yourself](https://github.com/ponickkhan/Shurongo#build-from-source) with Xcode Command Line Tools and Go.

### Homebrew 7+

```sh
brew install --cask ponickkhan/tap/shurongo
```

**First launch** — Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

For a manual ZIP install, [verify the publisher signature](https://github.com/ponickkhan/Shurongo/blob/main/SECURITY.md#verify-a-release-zip) before opening the app.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

### Manual install with a DMG or ZIP

1. Download the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.dmg) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.dmg.sha256), or the [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.zip) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.zip.sha256). Save both files in Downloads.
2. In Terminal, run the matching command. Continue only if it reports **OK**.

   **DMG**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.9-macOS-universal.dmg.sha256
   ```

   **ZIP**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.9-macOS-universal.zip.sha256
   ```

3. Open the DMG or extract the ZIP. Drag **Shurongo.app** into **Applications**. Eject the disk image if you used one.
4. Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

## Updates

Choose **Shurongo → Check for Updates**. Finish transfers and stop active tunnels before choosing **Install & Restart**. Homebrew installations use the cask. Official DMG and ZIP installations verify the publisher’s signature on the downloaded update.

To update from Terminal, quit Shurongo and run

```sh
brew upgrade --cask ponickkhan/tap/shurongo
```

[![Shurongo project overview with saved SSH terminals, file locations and a PostgreSQL tunnel](site/overview.png)](https://ponickkhan.github.io/Shurongo/)

## Upgrading to Beta 9.1

Have your S3 keys available before updating. Verify the server address and re-enter your keys the first time you open each saved S3 connection. Choose **Save replacement keys in macOS Keychain** to remember them. AWS profiles are unchanged.

## Projects in Beta 9

**Projects** keep the tools for one service together. Add a pair of SSH hosts, a Studio shell, several S3 and SFTP locations, and a database tunnel. Opening a project restores the layout offline. Choose **Start workspace** to review what to connect.

- Switch between projects in the sidebar. Disconnect one shell and its saved slot stays in place.
- Press **⌥⌘]** to change panes or **⇧⌘Return** to maximize and restore a split. Change text size per pane with **⌘=**, **⌘−** and **⌘0**.
- Label an SSH host **Production** for a confirmation before multiline pastes. Check the destination before approving.
- Press **⌘F** on Connections to filter the list, or **⌘K** to search across the app.

[Watch the project workflow](https://ponickkhan.github.io/Shurongo/#tour) · [Set up a project](docs/Beta9-Projects.md) · [Read the release notes](BETA.md)

## Find across sessions

Select a job ID in one terminal and press **⇧⌘L** to follow it across this window. Open the timeout in a worker tab and stay there while the next worker reports success. Choose **Pause** to read, then **Resume** to catch up with output still in scrollback.

**⇧⌘F** searches open SSH, Local and Studio terminals. **⌘F** searches the active terminal or editor. On Connections it filters the saved list. Search runs locally on output already received. No server agent or additional login is needed.

Drag connections, SSH keys and saved tunnels into your preferred order. Choose **Recently used** or **Most used** to bring active connections and tunnels to the top. Each directory remembers its own list or grid view.

[Try the three-terminal walkthrough](docs/Beta8-Validation.md#three-terminal-walkthrough) · [Search controls and limits](docs/Guide.md#find-across-sessions)

## Explore the workspace

| Workspace | What you can do |
| --- | --- |
| **Connections** · ⌘1 | Use **New connection** to save SSH, SFTP and S3 connections. Split terminal sessions or browse a host over SFTP. |
| **Keychain** · ⌘2 | Link an existing identity, import a private key or generate an Ed25519 pair. |
| **Port forwarding** · ⌘3 | Start background tunnels for PostgreSQL, MySQL, SQL Server or Redis. Configure local, remote or SOCKS forwarding. |
| **Files** · ⌘4 | Copy between two panes, review name conflicts and manage parallel S3 downloads. |
| **Activity log** · ⌘5 | Search the last 500 events on this Mac. Filter, export, pause or clear recording. |
| **Share** · ⌘6 | Exchange files by code, monitor concurrent transfers and reveal completed downloads in Finder. |
| **Account** · ⌘7 | [Encrypted connection backups](docs/Accounts.md) work offline. Google and email accounts are optional in Firebase-enabled builds. |

Click the icon beside **Account** or choose **Workspace → Appearance**. The sun selects Light, the moon selects Dark and the display selects System. System follows macOS and remembers your preferred light and dark themes. Open **Help → Shurongo Guide** for a quick tour.

## Build from source

Install Apple Command Line Tools with Swift 6. The app builds in Swift 5 language mode. For Share, install Go and allow the build to fetch Go 1.27.5, the pinned croc 11.5.4 source and its modules. The app bundles the helper. For an offline development build without Share, use `bash build.sh --without-share`.

```sh
bash test.sh
bash build.sh
open build/Shurongo.app
```

The smoke suite uses temporary test keys, a local SFTP subprocess and simulated network responses. It does not require production credentials. For universal packaging, checksums and release checks, see [Preparing a release](docs/Releasing.md).

## Before using a real server

- Verify its SSH fingerprint through a trusted channel. Back up private keys separately.
- Test a small transfer first. Keep the app open until transfers finish. The queue does not survive a restart.
- Use a restricted AWS identity. Temporary keys work until they expire. Automatic SSO and role assumption are unavailable.
- Read [how data is stored](SECURITY.md) before sharing a log or troubleshooting a connection.

Shurongo takes its name from the Bangla word **সুড়ঙ্গ**, meaning tunnel.

## Feedback

Include the app build, macOS version, Mac architecture and a short reproduction with synthetic data. Remove identifying information. Report security issues privately.

The bundled terminal uses xterm.js and FitAddon under their [MIT license](Terminal/LICENSE). See [third-party notices](NOTICE.md).
