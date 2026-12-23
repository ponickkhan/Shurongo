# Shurongo Beta 17

**0.1.1-beta.17** · macOS 14 Sonoma or later · Apple silicon and Intel

[Website](https://ponickkhan.github.io/Shurongo/) · [Watch the 60-second tour](https://ponickkhan.github.io/Shurongo/#tour) · [User guide](docs/Guide.md)

## What’s new

- **Security Watch** checks Linux sign-ins, account changes and SSH keys. Review changes against a saved reference. No AI account is needed.
- **Monitor** keeps 30 days of usage history on your Mac. Set alerts when CPU, memory, root disk or network use stays above a threshold.
- **Always On** can keep checks running on a Linux server when your Mac is offline. **External availability** uses a separate server to detect an SSH outage or a failing website or API.
- **Phone alerts** support Telegram, ntfy and webhooks. Choose how many failed checks should trigger an alert. If a channel loses a delivery receipt, review it before later availability messages go out on that channel.

## Try it on a test server

Open **Security → Check now** in a saved project. Review the initial account and key readings, then choose **Watch on Mac**. To try phone alerts, open **Channels** and send a test with your phone locked. Check the lock screen before opening the receiving app.

For coverage when the Mac sleeps, choose **Always On** or **External availability**. Both require a Linux account with Python 3.8 or newer and cron. Scheduled checks copy selected notification credentials to the machine that runs them. Remove them there before retiring the connection.

## Timing and coverage

At one-minute intervals, two consecutive failed checks usually detect an outage in one to two minutes. Notifications take additional time. Devices and providers can delay delivery. Verify your setup before relying on it. A server cannot report its own power loss. Choose an observer on a separate network.

## Try the pilot

Try one test server and one question. If you want to help measure the first session, choose **Shurongo → Usage & Privacy → Start & share automatically** before connecting. You can inspect the reported fields or choose **Stop & clear**. Reports contain your opt-in day, SSH login and Agents milestones and return visits around days 7 and 30. A separate anonymous login links updates. Google receives your IP address. Previously sent reports may remain. See the [privacy guide](https://ponickkhan.github.io/Shurongo/privacy.html).

## Using Agents

Open **Agents** in a saved project and choose Claude Code or Codex. One signed-in client is enough. [Olonghon](https://github.com/ponickkhan/olonghon) powers agent permissions inside Shurongo. There’s no separate gateway to install. The rest of Shurongo still works without an AI account.

- **Start with a read.** Enable a test SSH host, then ask “Which services have failed on development?” Check the result and the decision in **Activity log → Agents**.
- **Keep your existing chat.** Link a project folder in MCP settings. After reconnecting, your client can call Shurongo from that folder even when the workspace window is closed.
- **Choose when to ask.** Set an environment policy and tighten individual actions with Allow, Ask or Block. Review the destination and operation in the Mac dialog before approving a change.
- **Check live resources.** Discover PostgreSQL columns and grants, systemd services and Docker containers. Supported changes include guarded SQL updates, service operations and verified container starts, stops and restarts.
- **Diagnose containers separately.** Recent logs and non-root diagnostic commands each have their own switch. You can enable either while leaving lifecycle changes off.

[Set up project permissions](docs/ProjectTools.md) and try them with disposable data first. Only calls through Shurongo follow these rules. Direct shell access, other MCP servers and vendor APIs have their own permissions. Metadata and results can reach your AI provider. Filtering cannot catch every secret. Use restricted accounts and trusted images.

## Before updating

Save edits and finish transfers, then close sessions and stop tunnels. Choose **Shurongo → Check for Updates → Update Now** and select **Install & Restart** when ready.

Homebrew users can check **About Shurongo** for Beta 17 (build 19). If Homebrew still lists an older build after an in-app update, refresh the tap with `brew update` and run `brew upgrade --cask ponickkhan/tap/shurongo`. Homebrew 7 can refresh a matching receipt without reinstalling the app.

## Install

```sh
brew install --cask ponickkhan/tap/shurongo
```

If Homebrew reports an untrusted tap, [review the cask](https://github.com/ponickkhan/homebrew-tap/blob/main/Casks/shurongo.rb). If you trust it, run `brew trust --cask ponickkhan/tap/shurongo` and repeat the install.

For a manual install, save the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.17/Shurongo-0.1.1-beta.17-macOS-universal.dmg) or [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.17/Shurongo-0.1.1-beta.17-macOS-universal.zip) and the matching `.sha256` file in Downloads. Run the matching command and check for **OK**.

```sh
cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.17-macOS-universal.dmg.sha256
```

```sh
cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.17-macOS-universal.zip.sha256
```

For ZIP publisher verification, follow the [security guide](https://github.com/ponickkhan/Shurongo/blob/v0.1.1-beta.17/SECURITY.md#verify-a-release-zip). Open the disk image or extract the ZIP and drag Shurongo into Applications.

**First launch** — This beta is ad hoc signed and has no Apple notarization. Open Shurongo once. If macOS can’t verify the developer and you trust your download, choose **System Settings → Privacy & Security → Open Anyway**. Stop if macOS reports malware or damage.

## Limits to check before using real data

- The live Monitor chart shows up to 60 readings. History keeps up to 30 days of recorded summaries on your Mac. Only processes visible to the SSH user across both samples are eligible. A brief snapshot cannot establish a sustained trend.
- Temporary chats disappear when you quit. Review the history included with follow-ups. Never put secrets into saved commands.
- Verified recovery covers supported transfers between your Mac and SFTP or S3. Keep the original connection and source available. SFTP verification needs read access and may transfer extra data. Multipart uploads need compatible checksum support and may incur storage charges until cleaned up.
- Discard removes verified partials. Completed files and created directories stay. Uncertain remote placement requires inspection before retrying.
- Inside an Amazon S3 bucket, Delete supports files and folders together. Review includes hidden objects and folder markers, up to 100,000 objects. Shurongo checks the listing again before deletion and sends a conditional request per object. Stopping leaves earlier deletions in effect. Bucket deletion and folder rename are unavailable. Renaming one object up to 5 GB uses copy, verification and deletion. Both names may remain after an interruption. Custom S3 endpoints do not support rename or deletion.
- AWS SSO and automatic role assumption are unavailable. A connected SSH tunnel does not confirm database availability.

[Read the user guide](docs/Guide.md) · [Report feedback with sample data](https://github.com/ponickkhan/Shurongo/issues/new/choose)
