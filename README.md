<p align="center"><img src="Assets/Shurongo-Midnight.png" width="108" alt="Shurongo"></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>SSH terminals, SFTP, Amazon S3 and database tunnels for Mac</strong></p>
<p align="center"><a href="LICENSE">Open source · MIT</a> &nbsp; · &nbsp; Beta 5 &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel</p>
<p align="center"><a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.5">Download Beta 5</a> &nbsp;·&nbsp; <a href="BETA.md">Installation</a> &nbsp;·&nbsp; <a href="docs/Guide.md">User guide</a> &nbsp;·&nbsp; <a href="SECURITY.md">Security and privacy</a></p>

Save an SSH host once. Open a shell in your project directory, browse files in a separate pane or forward a database port without a terminal tab. Shurongo uses SwiftUI, system OpenSSH and a local terminal renderer. S3 works without the AWS CLI.

[**Download the Mac disk image (.dmg)**](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.5/Shurongo-0.1.0-beta.5-macOS-universal.dmg) · [Verify the download](BETA.md)

> **Beta preview** · Use a test account and disposable data. The preview is ad hoc signed and has not been notarized by Apple. macOS may block launch. See [Beta 5 notes](BETA.md) before installing.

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

[Download the universal ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.5/Shurongo-0.1.0-beta.5-macOS-universal.zip), [verify its checksum](BETA.md), unzip and move **Shurongo.app** into Applications. Open it from Finder. The official app checks for updates on GitHub.

<img src="site/hosts.png" alt="Shurongo’s Hosts workspace in Midnight with sample SSH, SFTP and Amazon S3 connections">

Shurongo takes its name from the Bangla word **সুড়ঙ্গ**, meaning tunnel.

## New in Beta 5

Press **⌘6** to send files with a private code. Start more sends or downloads while others run. Both computers must be online. Shurongo includes croc, so there is no separate tool to install. [How to share](docs/Guide.md)

<img src="site/share.png" alt="Share in Midnight with two simulated transfers and a masked code">

## Explore the workspace

| Workspace | What you can do |
| --- | --- |
| **Hosts** · ⌘1 | Save SSH, SFTP and S3 connections. Split terminal sessions or browse a host over SFTP. |
| **Keychain** · ⌘2 | Link an existing identity, import a private key or generate an Ed25519 pair. |
| **Port forwarding** · ⌘3 | Start background tunnels for PostgreSQL, MySQL, SQL Server or Redis. Configure local, remote or SOCKS forwarding. |
| **Files** · ⌘4 | Copy between two panes, review name conflicts and manage parallel S3 downloads. |
| **Activity log** · ⌘5 | Search the last 500 events on this Mac. Filter, export, pause or clear recording. |
| **Share** · ⌘6 | Exchange files by code, monitor concurrent transfers and reveal completed downloads in Finder. |

Choose **Workspace → Appearance** for Midnight, Lagoon, Graphite or Clean. Open **Help → Shurongo Guide** for a quick tour.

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
