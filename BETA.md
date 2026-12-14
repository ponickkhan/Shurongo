# Shurongo 0.1.0-beta.9

## Projects for the services you manage

Save a working layout once. Open it later with your terminal pairs, file locations and tunnel shortcuts in place. Opening a saved project starts no connections. Choose **Start workspace** to review terminals and tunnels, then open the file locations you need separately.

[Watch the workflow](https://ponickkhan.github.io/Shurongo/#tour) · [Project guide](docs/Beta9-Projects.md)

## What’s new

- Switch projects in the same window. Running sessions and transfers continue in the background. Closing a saved terminal leaves its slot available for reconnecting.
- Bookmark several S3 prefixes, SFTP paths or Mac folders. Use **+** in Files to open another pair of panes.
- Cycle terminals with **Control-Tab**, focus the other pane with **⌥⌘]** and maximize or restore it with **⇧⌘Return**. Change text size per pane and use **Latest** to return to live output.
- **⌘F** in a terminal finds individual occurrences, including repeats on wrapped lines. **⇧⌘F** searches matching lines across terminals in the current workspace.
- Mark a saved SSH host as **Production** to enable multiline paste confirmation by default. Review each command before you approve it.
- Choose separate light and dark themes and select **System** to follow macOS. Use **⌘F** in Connections to filter saved items without replacing your Quick SSH draft.

## Before updating

Finish transfers and check active terminals and tunnels in every project. Layouts save references to connections. They do not save running processes, command history or terminal output. Restoring a backup on another Mac can require remapping connections and local folders.

## Install on your Mac

**Beta 9 · macOS 14 Sonoma or later · Apple silicon and Intel**

Shurongo is 100% open source under the [MIT license](https://github.com/ponickkhan/Shurongo/blob/main/LICENSE). It uses macOS’s built-in OpenSSH client and stores saved SFTP passwords and S3 keys in Keychain. No account is required. [Audit the source](https://github.com/ponickkhan/Shurongo) or [build it yourself](https://github.com/ponickkhan/Shurongo#build-from-source) with Xcode Command Line Tools and Go.

### Homebrew 7+

```sh
brew install --cask ponickkhan/tap/shurongo
```

**First launch** — Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

### Manual install with a DMG or ZIP

1. Download the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.9/Shurongo-0.1.0-beta.9-macOS-universal.dmg) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.9/Shurongo-0.1.0-beta.9-macOS-universal.dmg.sha256), or the [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.9/Shurongo-0.1.0-beta.9-macOS-universal.zip) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.9/Shurongo-0.1.0-beta.9-macOS-universal.zip.sha256). Save both files in Downloads.
2. In Terminal, run the matching command. Continue only if it reports **OK**.

   **DMG**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.9-macOS-universal.dmg.sha256
   ```

   **ZIP**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.9-macOS-universal.zip.sha256
   ```

3. Open the DMG or extract the ZIP. Drag **Shurongo.app** into **Applications**. Eject the disk image if you used one.
4. Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

<details>
<summary>Optional Terminal alternative for a trusted copy</summary>

If macOS can’t verify the developer, this removes the quarantine attribute from Shurongo and its contents. It bypasses the first-open check for this copy.

```sh
xattr -dr com.apple.quarantine /Applications/Shurongo.app
```

</details>

## Updates

Choose **Shurongo → Check for Updates**. Finish transfers and stop active tunnels before choosing **Install & Restart**. Homebrew installations use the cask. Official DMG and ZIP installations verify the publisher’s signature on the downloaded update.

To update from Terminal, quit Shurongo and run

```sh
brew upgrade --cask ponickkhan/tap/shurongo
```

## Limits to consider

- Use test accounts and backups. The search fixtures used disposable SSH streams. The earlier MySQL checks covered tunnels. Third-party storage, Keychain prompts and clean Mac upgrades still need wider testing.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
