<p align="center"><img src="Assets/Shurongo-Midnight.png" width="108" alt="Shurongo"></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>SSH terminals, SFTP, Amazon S3 and database tunnels for Mac</strong></p>
<p align="center"><a href="LICENSE">Open source · MIT</a> &nbsp; · &nbsp; Beta 2 &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel</p>
<p align="center"><a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.2">Download Beta 2</a> &nbsp;·&nbsp; <a href="BETA.md">Installation</a> &nbsp;·&nbsp; <a href="docs/Guide.md">User guide</a> &nbsp;·&nbsp; <a href="SECURITY.md">Security and privacy</a></p>

Save an SSH host once. Open a shell in your project directory, browse files in a separate pane or forward a database port without a terminal tab. Shurongo uses SwiftUI, system OpenSSH and a local terminal renderer. S3 works without the AWS CLI.

> **Beta preview** · Use a test account and disposable data. The preview is ad hoc signed and has not been notarized by Apple. macOS may block launch. See [Beta 2 notes](BETA.md) before installing.

<img src="site/hosts.png" alt="Shurongo’s Hosts workspace in Midnight with sample SSH, SFTP and Amazon S3 connections">

Shurongo takes its name from the Bangla word **সুড়ঙ্গ**, meaning tunnel.

## New in Beta 2

Use **+** to open a saved SSH host in a new tab. Press **⌥⌘T** to try Studio with inline suggestions and a Git-aware prompt. Use **⌘,** to adjust terminal settings. You can now star and group every host type, drag files from Finder and check for future releases from the app menu.

## Explore the workspace

| Workspace | What you can do |
| --- | --- |
| **Hosts** · ⌘1 | Save SSH, SFTP and S3 connections. Split terminal sessions or browse a host over SFTP. |
| **Keychain** · ⌘2 | Link an existing identity, import a private key or generate an Ed25519 pair. |
| **Port forwarding** · ⌘3 | Start background tunnels for PostgreSQL, MySQL, SQL Server or Redis. Configure local, remote or SOCKS forwarding. |
| **Files** · ⌘4 | Copy between two panes, review name conflicts and manage parallel S3 downloads. |
| **Activity log** · ⌘5 | Search the last 500 events on this Mac. Filter, export, pause or clear recording. |

Choose **Workspace → Appearance** for Midnight, Lagoon, Graphite or Clean. Open **Help → Shurongo Guide** for a quick tour.

## Build from source

On macOS, install current Apple Command Line Tools with a Swift 6 compiler. The build uses Swift 5 language mode. No external package manager or cloud account is required.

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
