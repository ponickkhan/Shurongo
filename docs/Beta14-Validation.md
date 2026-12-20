# Shurongo Beta 14 release checks

Candidate `v0.1.1-beta.14`, build 16. These are local checks on an Apple silicon Mac. Publication and the public update feed are separate steps.

## Completed locally

- The offline suite reported 183 passes. The process sampler was also run in an unprivileged, read-only Linux container. Synthetic process tables cover overlapping and disjoint CPU and memory leaders, with a 12-row limit.
- Both architectures are present in the main executable, updater, sharing helper, project bridge and relay. The packaged bridge tests and the Go race tests passed. Two simultaneous transfers completed through a local relay.
- Both the archive and mounted disk image passed verification. The copied app matched the source bundle. The bundle uses an ad hoc signature and includes the expected public update key.
- The local Beta 13 to 14 updater rehearsal passed for direct and Homebrew-style installs. Disposable app bundles, a temporary signing key and a loopback feed exercised download, signature checking, replacement and relaunch. This does not verify a public update.
- The narrated films use a shared stereo mix, with selectable English captions for both themes.
- The light and dark captures use a fictional invoice project. No production screenshots or private chats belong in release assets.

## Before publishing

- Review the release copies of both tours with sound on and muted. Check the text walkthrough against the final timing and captions.
- Run the website checks again after the final edit. Verify Follow, Monitor, agent tabs, permissions and command preview at phone and desktop widths.
- Try the final app on clean supported Macs, including Intel. Check first launch, SSH trust, Keychain prompts, chat persistence and a transfer interruption using disposable accounts. Repeat the previous [project walkthrough](Beta12-Validation.md).
- Install the previous public build, check the upgrade with the exact signed assets and verify the version after relaunch. Confirm the public website, feed, checksums, direct downloads and Homebrew cask after publication.

## Before a stable release

Track failures and recovery across more than one Mac and server configuration. Recheck permission denial, revocation, stale results after switching hosts and command insertion after switching terminals. Decide how to distribute the app with Developer ID and Apple notarization. The current beta requires an explicit first-launch trust decision on some Macs.
