<p align="center"><img src="Assets/Shurongo-Midnight.png" width="108" alt="Shurongo"></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>SSH terminals, SFTP, Amazon S3 and database tunnels for Mac</strong></p>
<p align="center"><a href="LICENSE">Open source · MIT</a> &nbsp; · &nbsp; Beta 9.1 &nbsp; · &nbsp; macOS 14+ &nbsp; · &nbsp; Apple silicon and Intel</p>
<p align="center"><a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.9">Download Beta 9.1</a> &nbsp;·&nbsp; <a href="BETA.md">Installation</a> &nbsp;·&nbsp; <a href="docs/Guide.md">User guide</a> &nbsp;·&nbsp; <a href="SECURITY.md">Security and privacy</a></p>

Save an SSH host once. Open a shell in your project directory, browse files in a separate pane or forward a database port without a terminal tab. Shurongo uses SwiftUI, system OpenSSH and a local terminal renderer. S3 works without the AWS CLI.

## Install on your Mac

macOS 14 Sonoma or later, Apple silicon or Intel. No account required.

```sh
brew install --cask ponickkhan/tap/shurongo
```

Or [download the DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.dmg) and drag Shurongo into Applications. For a [ZIP installation](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.9/Shurongo-0.1.1-beta.9-macOS-universal.zip), [verify the publisher signature](SECURITY.md#verify-a-release-zip) before opening the app.

**First launch** — This beta is ad hoc signed and hasn’t been notarized by Apple. Open Shurongo once. If macOS can’t verify the developer and you trust your copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Stop if macOS reports malware or damage.

**Updates** — Choose **Shurongo → Check for Updates** or run `brew upgrade --cask ponickkhan/tap/shurongo`. Read the [release notes](BETA.md) before upgrading saved S3 connections.

## Explore Shurongo

[Watch the workflow](https://ponickkhan.github.io/Shurongo/#tour) · [Projects](docs/Beta9-Projects.md) · [User guide](docs/Guide.md) · [Account and backup](docs/Accounts.md)

![Shurongo project overview](site/overview.png)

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
