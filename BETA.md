# Shurongo 0.1.0-beta.3

Quit Shurongo after finishing transfers and saving drafts. Download the universal ZIP below and replace the previous app.

## What’s new

- Choose **New → New file** in either Files pane. Create local files, SFTP files or new text objects in S3.
- Double-click a local or SFTP text file to edit it. Press **⌘S** to save. In the local sort menu, enable **Show hidden files** to find files like `.env`.
- Right-click **Open With** to work on a temporary copy. Save and close it in the other editor, then choose **Review changes** and save in Shurongo. Other editors may keep their own copies. Use the built-in editor for secrets.
- Saves check the original for changes and stage a replacement. New local and SFTP files use owner-only permissions. Ordinary script execute permissions are preserved.

Editing supports UTF-8 files up to 1 MB. Remote replacement requires the OpenSSH atomic rename extension. Avoid concurrent edits and files with custom ACLs or hard links. Download existing S3 objects before editing.

## Download and verify

The release package contains `Shurongo-0.1.0-beta.3-macOS-universal.zip` and its matching `.zip.sha256` file. Download both files from the [GitHub prerelease](https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.3).

Save both files to the same directory. In Terminal, run the following from that directory.

```sh
shasum -a 256 -c Shurongo-0.1.0-beta.3-macOS-universal.zip.sha256
```

A matching digest checks the downloaded bytes. It cannot establish the publisher’s identity by itself.

## Install

This preview is ad hoc signed. It has **no Developer ID signature or Apple notarization**. macOS may block downloaded copies. Follow [Apple’s guidance on opening apps safely](https://support.apple.com/en-us/102445). You can also build from the reviewed source using the README.

The universal binary targets macOS 14 or later on Apple silicon and Intel. Quit any running development copy after completing transfers. Unzip the download and move Shurongo.app to Applications. Launch it and open **Help → Shurongo Guide**. The beta shares local preferences with earlier Shurongo builds.

## Limits to consider

- Use test accounts and backups. Live server, third-party storage, Keychain prompt and clean Mac compatibility checks remain outstanding.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
