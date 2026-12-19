# Shurongo Beta 10

**0.1.1-beta.10** · macOS 14 Sonoma or later · Apple silicon and Intel

[Website](https://ponickkhan.github.io/Shurongo/) · [Watch the 50-second tour](https://ponickkhan.github.io/Shurongo/#tour) · [User guide](docs/Guide.md)

## What changed

- **Move whole folders.** Drag a folder from Finder or between panes. Review conflicts before copying between your Mac and SFTP or Amazon S3. Transfers shows progress and lets you pause, resume or stop.
- **Resume an interrupted folder transfer.** Open Files → Transfers after relaunch. Jobs reopen paused. Reconnect the original service, review the destination and choose Resume. Shurongo checks saved progress before continuing.
- **Manage files in either pane.** Press F2 to rename one item or ⌘⌫ to review a removal. The sheet identifies locked selections and counts nested items separately. Local removals use Finder’s Trash. Remote deletion can be permanent.
- **Sign in to SFTP in either order.** Typing your username after the password no longer clears it. Verify the server fingerprint before trusting a new host. One-time logins end on disconnect. Enable Remember password on a saved connection to reuse it via macOS Keychain.
- **Keep your place when SFTP times out.** The last folder stays visible with a timestamp. Refresh or open a folder to reconnect. Shurongo checks the listing again before you can make changes.
- **Review S3 errors.** A rejected operation now shows the S3 action, HTTP status and available request ID. You can remove a stopped download’s verified partial files offline without deleting completed files.
- **Reconnect an SSH session in place.** Keep its split position and choose whether to return to a known folder. Shurongo never replays commands.
- **Manage forwarding from the menu bar.** Pin a tunnel, start or stop it from the panel and copy its local address. Expand a row for details. The bell offers optional notifications for problems or all state changes.

## Before updating

Finish active transfers on older versions. Beta 10 cannot recover queues from releases that kept them only in memory. Save edits, close sessions and stop tunnels. If upgrading from before Beta 9.1, check each saved S3 server address before saving its keys again.

Choose **Shurongo → Check for Updates** or quit and run `brew upgrade --cask ponickkhan/tap/shurongo`.

## Install

```sh
brew install --cask ponickkhan/tap/shurongo
```

If Homebrew reports an untrusted tap, [review the cask](https://github.com/ponickkhan/homebrew-tap/blob/main/Casks/shurongo.rb). If you trust it, run `brew trust --cask ponickkhan/tap/shurongo` and repeat the install.

For a manual install, save the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.10/Shurongo-0.1.1-beta.10-macOS-universal.dmg) or [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.1-beta.10/Shurongo-0.1.1-beta.10-macOS-universal.zip) and the matching `.sha256` file in Downloads. Run the matching command and check for **OK**.

```sh
cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.10-macOS-universal.dmg.sha256
```

```sh
cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.1-beta.10-macOS-universal.zip.sha256
```

For ZIP publisher verification, follow the [security guide](https://github.com/ponickkhan/Shurongo/blob/v0.1.1-beta.10/SECURITY.md#verify-a-release-zip). Open the disk image or extract the ZIP and drag Shurongo into Applications.

**First launch** — This beta is ad hoc signed and has no Apple notarization. Open Shurongo once. If macOS can’t verify the developer and you trust your download, choose **System Settings → Privacy & Security → Open Anyway**. Stop if macOS reports malware or damage.

## Limits to check before using real data

- Verified recovery covers supported transfers between your Mac and SFTP or S3. Keep the original connection and source available. SFTP verification needs read access and may transfer extra data. Multipart uploads need compatible checksum support and may incur storage charges until cleaned up.
- Discard removes verified partials. Completed files and created directories stay. Uncertain remote placement requires inspection before retrying.
- Inside an Amazon S3 bucket, Delete supports files and folders together. Review includes hidden objects and folder markers, up to 100,000 objects. Shurongo checks the listing again before deletion and sends a conditional request per object. Stopping leaves earlier deletions in effect. Bucket deletion and folder rename are unavailable. Renaming one object up to 5 GB uses copy, verification and deletion. Both names may remain after an interruption. Custom S3 endpoints do not support rename or deletion.
- AWS SSO and automatic role assumption are unavailable. A connected SSH tunnel does not confirm database availability.

[Read the user guide](docs/Guide.md) · [Report feedback with sample data](https://github.com/ponickkhan/Shurongo/issues/new/choose)
