<p align="center"><img src="Assets/Shurongo-Midnight.png" width="108" alt="Shurongo"></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>SSH terminals, SFTP, Amazon S3 and database tunnels for Mac</strong></p>
<p align="center"><a href="LICENSE">Open source · MIT</a> &nbsp; · &nbsp; Beta 6 &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel</p>
<p align="center"><a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.6">Download Beta 6</a> &nbsp;·&nbsp; <a href="BETA.md">Installation</a> &nbsp;·&nbsp; <a href="docs/Guide.md">User guide</a> &nbsp;·&nbsp; <a href="SECURITY.md">Security and privacy</a></p>

Save an SSH host once. Open a shell in your project directory, browse files in a separate pane or forward a database port without a terminal tab. Shurongo uses SwiftUI, system OpenSSH and a local terminal renderer. S3 works without the AWS CLI.

[**Download the Mac disk image (.dmg)**](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.6/Shurongo-0.1.0-beta.6-macOS-universal.dmg) · [Verify the download](BETA.md)

> **Beta preview** · Use a test account and disposable data. The preview is ad hoc signed and has not been notarized by Apple. macOS may block launch. See [Beta 6 notes](BETA.md) before installing.

## Install on your Mac

Open the DMG, drag Shurongo onto Applications and eject the disk image. Open Shurongo from Applications. Both Apple silicon and Intel Macs are supported on macOS 14 or later.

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

### Alternative ZIP download

[Download the universal ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.6/Shurongo-0.1.0-beta.6-macOS-universal.zip), [verify its checksum](BETA.md), unzip and move **Shurongo.app** into Applications. Open it from Finder. The official app checks for updates on GitHub.

<img src="site/hosts.png" alt="Shurongo’s Hosts workspace in Midnight with sample SSH, SFTP and Amazon S3 connections">

Shurongo takes its name from the Bangla word **সুড়ঙ্গ**, meaning tunnel.

## New in Beta 6

- Press **⌘K** to find a connection, open a terminal, browse files or start a tunnel.
- Test SSH login, SFTP folder access or S3 listing access before saving. Duplicate connections and port forwards, save a reusable template or select multiple connections to organize together.
- Check local listening ports before starting a tunnel and choose a suggested alternative when a port is busy.
- Sign in with Google or email for optional online backups. **Stay signed in on this Mac** uses macOS Keychain. Encrypted file backups work without an account.
- Follow macOS appearance or choose a theme. The [website](https://ponickkhan.github.io/Shurongo/) includes light and dark screenshots and a 24-second tour.

<img src="site/palette.png" alt="Shurongo’s command palette over sample connections">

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

Use **Auto** in the sidebar to follow macOS Light and Dark Mode. Choose **Workspace → Appearance** to keep a fixed theme or switch between Midnight, Lagoon, Graphite and Clean. Open **Help → Shurongo Guide** for a quick tour.

## Build from source

Install Apple Command Line Tools with Swift 6. The app builds in Swift 5 language mode. For the bundled sharing helper, install Go and allow the build to fetch pinned croc sources and Go modules. Native development builds can also reuse a matching local croc 11.5.4 executable. Both paths embed the helper in the app. End users need no separate tools.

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

## Feedback

Include the app build, macOS version, Mac architecture and a short reproduction with synthetic data. Remove identifying information. Report security issues privately.

The bundled terminal uses xterm.js and FitAddon under their [MIT license](Terminal/LICENSE). See [third-party notices](NOTICE.md).
