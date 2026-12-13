# Shurongo 0.1.0-beta.1

The first preview combines SSH, SFTP, S3, background tunnels and a local activity log in one macOS workspace.

## Download and verify

The release package contains `Shurongo-0.1.0-beta.1-macOS-universal.zip` and its matching `.zip.sha256` file. Use the **Download Beta 1** and **SHA-256** links on the supplied landing page. Once published, these files will also appear under the GitHub prerelease assets.

Save both files to the same directory. In Terminal, run the following from that directory.

```sh
shasum -a 256 -c Shurongo-0.1.0-beta.1-macOS-universal.zip.sha256
```

A matching digest checks the downloaded bytes. It cannot establish the publisher’s identity by itself.

## Install

This local preview is ad hoc signed. It has **no Developer ID signature or Apple notarization**. macOS may block downloaded copies. Follow [Apple’s guidance on opening apps safely](https://support.apple.com/en-us/102445). You can also build from the reviewed source using the README.

The universal binary targets macOS 14 or later on Apple silicon and Intel. Quit any running development copy after completing transfers. Unzip the download and move Shurongo.app to Applications. Launch it and open **Help → Shurongo Guide**. The beta shares local preferences with earlier Shurongo builds.

## Limits to consider

- Use test accounts and backups. Live server, third-party storage, Keychain prompt and clean Mac compatibility checks remain outstanding.
- Parallel download controls apply to S3 downloads to this Mac. Other transfers finish the current file before stopping. An interrupted upload can leave partial data.
- Queues and open sessions are in memory. Keep the window open until transfers finish.
- S3 support covers common object and bucket browsing workflows. Version management, automatic role assumption and SSO are unavailable.
- Custom terminal starting folders require a compatible Unix shell. A connected tunnel does not verify the destination database.

See the [user guide](docs/Guide.md) and [privacy notes](SECURITY.md) for details.
