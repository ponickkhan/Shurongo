<p align="center"><img src="Assets/Shurongo-Midnight.png" width="88" alt=""></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>A native SSH client for macOS with project workspaces, SFTP, Amazon S3 and port forwarding.</strong></p>
<p align="center">Free · <a href="LICENSE">MIT</a> · macOS 14+ · Apple silicon and Intel · No account required</p>
<p align="center"><a href="https://ponickkhan.github.io/Shurongo/">Website</a> · <a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.10">Beta 10 downloads</a> · <a href="https://ponickkhan.github.io/Shurongo/#tour">50-second tour</a> · <a href="#install-on-your-mac">Install</a> · <a href="docs/Guide.md">Guide</a> · <a href="SECURITY.md">Security and privacy</a></p>

Open a project to see its SSH sessions, folders and tunnels together. Select a job ID in one terminal and press **⇧⌘L** to follow it across the others. Search stays on your Mac.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/overview-light.png">
  <img src="site/overview.png" alt="Invoice service workspace with SSH sessions, file locations and a database tunnel">
</picture>

**New in [Beta 10](BETA.md)** · Transfer whole folders between your Mac and SFTP or S3, [resume supported transfers](docs/Guide.md#resume-a-transfer) after a restart, reconnect SSH in the same split and manage pinned tunnels from the menu bar.

## Install on your Mac

```sh
brew install --cask ponickkhan/tap/shurongo
```

If Homebrew reports an untrusted tap, [review the cask](https://github.com/ponickkhan/homebrew-tap/blob/main/Casks/shurongo.rb). If you trust it, run `brew trust --cask ponickkhan/tap/shurongo` and repeat the install.

Prefer a direct download? Drag Shurongo from the [Beta 10 DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.10/Shurongo-0.1.1-beta.10-macOS-universal.dmg) into Applications. A [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.10/Shurongo-0.1.1-beta.10-macOS-universal.zip), [checksums](BETA.md) and [signature verification instructions](SECURITY.md#verify-a-release-zip) are also available.

**First launch** — This beta is ad hoc signed and has no Apple notarization. Open it once. If macOS can’t verify the developer and you trust the download, choose **System Settings → Privacy & Security → Open Anyway**. Stop if macOS reports malware or damage.

**Updating from Beta 9.1?** Finish active transfers before quitting. Earlier versions kept their queues in memory. Choose **Shurongo → Check for Updates** or quit the app and run `brew upgrade --cask ponickkhan/tap/shurongo`. Check the [release notes](BETA.md) first.

## Try a workflow

| When you need to… | In Shurongo |
| --- | --- |
| Return to a service | Open a project. Review the saved layout and choose which SSH sessions and tunnels to start. |
| Find a request across terminals | Press **⇧⌘F** to search retained output locally. Follow a selection with **⇧⌘L** and pause on a match while the shells keep running. |
| Move an export | Drag a folder into SFTP or Amazon S3, review conflicts and track progress in Transfers. S3 works without the AWS CLI. |
| Edit a server file | Open a text file over SFTP, find the line you need and save from the built-in editor. Save a password in Keychain only if you want to reuse it. |
| Reach a private database | Start a tunnel without opening a shell. Pin it to the menu bar and copy its local address into your database client. |
| Send a file to another Mac | Share by code with the bundled croc helper. Both devices must stay online. |

Use a disposable project first. Check SSH fingerprints with the server administrator. Save credentials in macOS Keychain only on a trusted Mac. [How Shurongo handles data](SECURITY.md) · [Optional accounts and backups](docs/Accounts.md)

## Why I built it

I’m a software engineer from Bangladesh. When I switched services, I had to remember which shell belonged to which server, where the exports lived and which port my database client expected. I wanted to save those details together and still decide when to connect to production.

That’s the idea behind Projects. The name Shurongo comes from **সুড়ঙ্গ**, the Bangla word for tunnel.

## Build from source

Install Apple’s Command Line Tools with Swift 6. For Share, install Go and allow the build to fetch Go 1.27.5, croc 11.5.4 and its pinned dependencies. Node.js runs the terminal renderer tests.

```sh
git clone https://github.com/ponickkhan/Shurongo.git
cd Shurongo
bash test.sh
bash build.sh
open build/Shurongo.app
```

Use `bash build.sh --without-share` for an offline build without Share. The app uses SwiftUI, system OpenSSH and a bundled xterm.js renderer. See [third-party notices](NOTICE.md) and [release checks](docs/Releasing.md).

## Help improve Shurongo

[Report a bug or suggest a workflow](https://github.com/ponickkhan/Shurongo/issues/new/choose) · [Contributing](CONTRIBUTING.md) · [Roadmap](ROADMAP.md)

Use sample data in public issues. [Report suspected security problems privately](SECURITY.md#reporting-issues).
