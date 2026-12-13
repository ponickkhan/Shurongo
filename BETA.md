# Shurongo 0.1.0-beta.7

This release supports Apple silicon and Intel Macs on macOS 14 or later. Use test data and keep backups.

## What’s new

- Keep a saved SSH tunnel running after closing the workspace. Pin it to the menu bar to start, stop or copy its address.
- Enable **Reconnect after network loss** to recover on the same port. Shurongo stops after five failed attempts and asks for help when login or host verification is needed.
- Choose **MySQL** under **Manual destination check** on a local forward. **Check MySQL** reads one greeting and shows when the database answered.
- Review release notes in Software Update, download in the background and restart when your sessions and transfers finish. Choose a reminder or skip one release.
- Update through Homebrew with one command. Shurongo also checks the public cask when it can’t reach the GitHub releases list.

Existing tunnels keep their original behavior. Both background options start off. Restarting Shurongo leaves all tunnels stopped. After a network drop, open a new client connection and check any interrupted transactions.

## Install on your Mac

**Beta 7 · macOS 14 Sonoma or later · Apple silicon and Intel**

Shurongo is 100% open source under the [MIT license](https://github.com/ponickkhan/Shurongo/blob/main/LICENSE). It uses macOS’s built-in OpenSSH client and stores saved SFTP passwords and S3 keys in Keychain. No account is required. [Audit the source](https://github.com/ponickkhan/Shurongo) or [build it yourself](https://github.com/ponickkhan/Shurongo#build-from-source) with Xcode Command Line Tools and Go.

### Homebrew 7+

Run the first line to install. Use the second **only if macOS can’t verify the developer** and you trust the installed copy.

```sh
brew install --cask ponickkhan/tap/shurongo
xattr -dr com.apple.quarantine /Applications/Shurongo.app
```

Beta 7 is ad hoc signed and hasn’t been notarized by Apple. Homebrew 7 no longer offers the `--no-quarantine` flag. The second line removes the quarantine attribute from Shurongo and its contents, bypassing the usual first-open check for this copy.

Prefer to keep the macOS review step? After trying to open Shurongo, choose [System Settings → Privacy & Security → Open Anyway](https://support.apple.com/en-us/102445). Stop if macOS reports malware or damage.

### Manual install with a DMG or ZIP

1. Download the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.7/Shurongo-0.1.0-beta.7-macOS-universal.dmg) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.7/Shurongo-0.1.0-beta.7-macOS-universal.dmg.sha256), or the [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.7/Shurongo-0.1.0-beta.7-macOS-universal.zip) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.7/Shurongo-0.1.0-beta.7-macOS-universal.zip.sha256). Save both files in Downloads.
2. In Terminal, run the matching command. Continue only if it reports **OK**.

   **DMG**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.7-macOS-universal.dmg.sha256
   ```

   **ZIP**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.7-macOS-universal.zip.sha256
   ```

3. Open the DMG or extract the ZIP. Drag **Shurongo.app** into **Applications**. Eject the disk image if you used one.
4. Open Shurongo from Applications. If macOS can’t verify the developer and you trust the download, use **Open Anyway** or run the following command and reopen Shurongo.

   ```sh
   xattr -dr com.apple.quarantine /Applications/Shurongo.app
   ```

## Updates

Choose **Shurongo → Check for Updates**. Finish transfers and stop active tunnels before choosing **Install & Restart**. Homebrew installations use the cask. Official DMG and ZIP installations verify the publisher’s signature on the downloaded update.

If the Homebrew refresh fails in Beta 6, quit Shurongo and run

```sh
brew upgrade --cask ponickkhan/tap/shurongo
```

## Limits to consider

- Use test accounts and backups. Testing covered SSH and MySQL on disposable servers. Third-party storage, Keychain prompts and clean Mac upgrades still need wider testing.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
