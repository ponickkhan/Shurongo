# Shurongo 0.1.0-beta.8

This release supports Apple silicon and Intel Macs on macOS 14 or later. Use test data and keep backups.

## What’s new

- Press **⇧⌘F** to find text in this window’s open terminals. Narrow the search by host or session, toggle **Aa** for case, then press **Return** to reveal the original line.
- Select an ID and choose **Follow across sessions** or press **⇧⌘L**. Matching lines arrive from background tabs while you read. Pause and resume while your shells keep running.
- See counts on each included tab. The panel moves below the terminal when space is tight. Press **Escape** in the panel to clear the search.

- Drag saved connections, tunnels and keys into place. Sort connections and tunnels by recent or frequent use. Pinning a tunnel and displaying a long address keep the same row height.
- Switch between lists and grids in the three directories, either file pane, Share transfers and the Activity log.
- Fix a crash on disconnect during output, preserve the selected split pane after Escape, and keep scrollback intact when changing tabs.

Search reads retained terminal output locally. It shows the latest 500 matching lines, with excerpts up to 240 UTF-16 units. Timestamps come from the terminal. Full-screen applications temporarily suspend scanning in their pane.

This beta focuses on literal search. Regex, saved highlighting rules, environment labels and production paste prompts are deferred. Existing host settings and paste behavior are unchanged.

## Install on your Mac

**Beta 8 · macOS 14 Sonoma or later · Apple silicon and Intel**

Shurongo is 100% open source under the [MIT license](https://github.com/ponickkhan/Shurongo/blob/main/LICENSE). It uses macOS’s built-in OpenSSH client and stores saved SFTP passwords and S3 keys in Keychain. No account is required. [Audit the source](https://github.com/ponickkhan/Shurongo) or [build it yourself](https://github.com/ponickkhan/Shurongo#build-from-source) with Xcode Command Line Tools and Go.

### Homebrew 7+

```sh
brew install --cask ponickkhan/tap/shurongo
```

**First launch** — Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

### Manual install with a DMG or ZIP

1. Download the [DMG](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.8/Shurongo-0.1.0-beta.8-macOS-universal.dmg) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.8/Shurongo-0.1.0-beta.8-macOS-universal.dmg.sha256), or the [ZIP](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.8/Shurongo-0.1.0-beta.8-macOS-universal.zip) and its [SHA-256 checksum](https://github.com/ponickkhan/Shurongo/releases/download/v0.1.0-beta.8/Shurongo-0.1.0-beta.8-macOS-universal.zip.sha256). Save both files in Downloads.
2. In Terminal, run the matching command. Continue only if it reports **OK**.

   **DMG**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.8-macOS-universal.dmg.sha256
   ```

   **ZIP**

   ```sh
   cd ~/Downloads && shasum -a 256 -c Shurongo-0.1.0-beta.8-macOS-universal.zip.sha256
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

If the Homebrew refresh fails in Beta 6, quit Shurongo and run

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
