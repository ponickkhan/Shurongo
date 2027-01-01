<p align="center"><img src="Assets/Shurongo-Midnight.png" width="88" alt=""></p>
<h1 align="center">Shurongo</h1>
<p align="center"><strong>A native SSH client for macOS with project permissions for Claude Code and Codex, SFTP, Amazon S3 and port forwarding.</strong></p>
<p align="center">Free · <a href="LICENSE">MIT</a> · macOS 14+ · Apple silicon and Intel · No account required</p>
<p align="center"><a href="https://ponickkhan.github.io/Shurongo/">Website</a> · <a href="https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.1-beta.22">Beta 22 downloads</a> · <a href="https://ponickkhan.github.io/Shurongo/tour.html">1:05 product tour</a> · <a href="#install-on-your-mac">Install</a> · <a href="docs/Guide.md">Guide</a> · <a href="SECURITY.md">Security and privacy</a></p>

Open a project to see its SSH sessions, folders and tunnels together. Select a job ID in one terminal and press **⇧⌘L** to follow it across the others. Search stays on your Mac.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/overview-light.png">
  <img src="site/overview.png" alt="Invoice service workspace with SSH sessions, file locations and a database tunnel">
</picture>

**New in [Beta 22](BETA.md)** · Shurongo now has one Workspace menu. Press **⌥⌘O** to open [Studio](#studio-workspace) or bring its window forward. While Studio is active, choose **Workspace → Studio** for editor and task commands. [Watch the Studio editor](https://ponickkhan.github.io/Shurongo/studio-work.mp4).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/studio-light.png">
  <img src="site/studio.png" alt="Studio completing worker.log from three files in a sample folder">
</picture>

Try [persistent terminals](docs/Persistent-Terminals.md) with disposable local work. A detached shell keeps running after the app quits. Programs running as your Mac user can read and control those sessions.

**Join the first 50 developers** · Try it on a test server. [Tell us where you got stuck](https://github.com/ponickkhan/Shurongo/issues/new/choose) using sample data. To help us measure first connections and return visits, open **Shurongo → Usage & Privacy** before connecting. [Reporting](docs/Guide.md#optional-usage-report) is optional and off by default.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/monitor-light.png">
  <img src="site/monitor.png" alt="Monitor shows live CPU, memory, disk, network and process readings for a sample queue worker">
</picture>

**Agent permissions powered by [Olonghon](https://github.com/ponickkhan/olonghon).** Shurongo bundles Olonghon’s MCP bridge to check tool requests against your project rules. No separate service is required. [How the integration works](docs/ProjectTools.md) · [Source and license](NOTICE.md#olonghon)

## Install on your Mac

```sh
brew install --cask ponickkhan/tap/shurongo
```

If Homebrew reports an untrusted tap, [review the cask](https://github.com/ponickkhan/homebrew-tap/blob/main/Casks/shurongo.rb). If you trust it, run `brew trust --cask ponickkhan/tap/shurongo` and repeat the install.

Prefer a direct download? Drag Shurongo from the [Beta 22 DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.22/Shurongo-0.1.1-beta.22-macOS-universal.dmg) into Applications. A [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.22/Shurongo-0.1.1-beta.22-macOS-universal.zip), [checksums](BETA.md) and [signature verification instructions](SECURITY.md#verify-a-release-zip) are also available.

**First launch** — This beta is ad hoc signed and has no Apple notarization. Open it once. If macOS can’t verify the developer and you trust the download, choose **System Settings → Privacy & Security → Open Anyway**. Stop if macOS reports malware or damage.

**Updating from Beta 15?** Finish transfers, save edits and close active sessions. Choose **Shurongo → Check for Updates** and let the installer reopen the app. See the [release notes](BETA.md) for Homebrew instructions.

## Try a workflow

| When you need to… | In Shurongo |
| --- | --- |
| Check a service from chat | Choose **Agents**, select a signed-in client and review access for a disposable project. Start with a read such as uptime. |
| Return to a service | Open a project. Review the saved layout and choose which SSH sessions and tunnels to start. |
| Find a request across terminals | Press **⇧⌘F** to search retained output locally. Follow a selection with **⇧⌘L** and pause on a match while the shells keep running. |
| Move an export | Drag a folder into SFTP or Amazon S3, review conflicts and track progress in Transfers. S3 works without the AWS CLI. |
| Edit a server file | Open a text file over SFTP, find the line you need and save from the built-in editor. Save a password in Keychain only if you want to reuse it. |
| Reach a private database | Start a tunnel without opening a shell. Pin it to the menu bar and copy its local address into your database client. |
| Send a file to another Mac | Share by code with the bundled croc helper. Both devices must stay online. |

Use a disposable project first. Check SSH fingerprints with the server administrator. Save credentials in macOS Keychain only on a trusted Mac. [How Shurongo handles data](SECURITY.md) · [Optional accounts and backups](docs/Accounts.md)

### Monitor a Linux server

Open **Monitor** in a saved project, choose a server and start live SSH readings for CPU, RAM, root disk, network rates and busy processes. Monitoring works without an AI client. **Ask about this server** opens a draft in Agents for a separate, permission-checked reading. [Monitoring and agent setup](docs/ProjectTools.md#monitor-a-linux-server)

Open **Security** to compare Linux sign-ins, accounts and SSH keys with saved readings. Choose **Watch on Mac** for local checks or **Always On** for scheduled checks on the server. **External availability** uses a second Linux server to check SSH, websites and APIs when your Mac is offline. [Set up checks and phone alerts](docs/Guide.md)

### Keep separate issues in Agents

Use **+** to start another conversation in the project. Check **Include history** before a follow-up. Choose **Save chat** to keep an encrypted copy on your Mac, then find it with the clock. [Chat history and tool access](docs/ProjectTools.md#work-on-multiple-issues-in-agents)

### Reuse a command with ⌘K

1. Open the intended terminal. Press **⌘K**, choose **Snippets** and select **New snippet**. You can also use the snippet button in a terminal pane.
2. Name it “Recent service logs” and enter `journalctl -u {{service}} -n {{lines:number}}`. Choose **Save & preview**.
3. Check the project, terminal, environment and address. Enter `queue-worker` and `80`. The preview shows `journalctl -u 'queue-worker' -n 80`.
4. At an empty shell prompt, choose **Insert into terminal** or press **⌘Return**. Check the resulting line and press **Return** in the terminal to run it. Reopen the snippet with **⌘K** by searching its name or command.

Use a separate space-delimited argument for each variable. Text values are quoted for POSIX-style shells. Repeated names share one field. Use `{{@host}}`, `{{@environment}}` or `{{@project}}` to insert a value from the selected session. Existing snippets stay literal unless you enable variables in **Edit**.

This is manual terminal input. Shurongo can identify the original connection, but a nested SSH session, running program or existing command line can change what receives the text. Check the prompt first. For complex shell syntax or literal braces, turn off variables. [Snippet privacy and limitations](SECURITY.md#what-stays-on-this-mac)

## Why I built it

I’m a software engineer from Bangladesh. When I switched services, I had to remember which shell belonged to which server, where the exports lived and which port my database client expected. I wanted to save those details together and still decide when to connect to production.

That’s the idea behind Projects. The name Shurongo comes from **সুড়ঙ্গ**, the Bangla word for tunnel.

## Studio workspace

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/studio-work-light.png">
  <img src="site/studio-work.png" alt="Studio editing code alongside an unsent Codex question in the sample workspace">
</picture>

Open **Studio** in the sidebar or press **⌥⌘O** to work on code. **⌥⌘T** still opens a Studio terminal. Use **⌘O → Open Folder** to edit local files directly. **Initialize Git** starts a repository only when you choose it. Studio includes Git and runs without a separate Python, Homebrew, Xcode or Command Line Tools installation.

For agent sessions, choose **Import Copy** to work on isolated branches from a committed revision. You can also explore the included Parcel sample. Connect a provider for chat or start Docker for isolated tests when needed.

Start with **Ask** for a read-only walkthrough. Choose **Assist** to review individual edits or **Agent** to apply changes within the configured permissions. Use **Review → Tests** to see what actually ran before you approve or share a revision. [Read the Studio guide](Studio/README.md) for setup, task isolation and limits.

## Build from source

Install Apple’s Command Line Tools with Swift 6.2 or newer. Install Go for the bundled agent helpers and Share. Allow the build to fetch Go 1.27.5, croc 11.5.4, SwiftTerm 1.99.6, Git 2.56.0 source and the pinned dependencies. Install Node.js and npm to build Studio’s bundled grammars and run the terminal renderer tests.

```sh
git clone https://github.com/ponickkhan/Shurongo.git
cd Shurongo
bash test.sh
bash build.sh
open build/Shurongo.app
```

Use `bash build.sh --without-share` to omit Share. An offline build also needs the Go toolchain and agent dependencies in your cache. Studio uses SwiftTerm with Metal when available. Regular local shells and system OpenSSH sessions use bundled xterm.js. Run **bash scripts/test-native.sh** on a logged-in Mac for the foreground Metal checks. See [third-party notices](NOTICE.md) and [release checks](docs/Releasing.md).

## Help improve Shurongo

[Report a bug or suggest a workflow](https://github.com/ponickkhan/Shurongo/issues/new/choose) · [Contributing](CONTRIBUTING.md) · [Roadmap](ROADMAP.md)

Use sample data in public issues. [Report suspected security problems privately](SECURITY.md#reporting-issues).
