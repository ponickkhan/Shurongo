# Publishing Shurongo

## Studio workspace checks for Beta 22

Build the app with Node.js and npm available. The [Studio setup guide](../Studio/README.md#build-and-test) lists the local images for runtime checks. Run the following from the repository root against the candidate.

```sh
STUDIO_DOCKER_CHECKS=1 bash scripts/check-studio.sh build/release/Shurongo.app
```

The default Mac checks cover the editor, tabs, file icons, import rules, graph, policy helper and static parsing. The command above also exercises the packaged runners, local Git operations, a weakened test and five concurrent tasks. Confirm the combined check catches the shipping and export conflict even when the individual tasks pass.

On a Mac without developer tools, open a temporary folder, create two files and save them. Confirm no repository appeared, then initialize Git, stage one file and commit. Verify that **Import Copy** leaves the original folder intact. The portable smoke test blocks host developer tools and network access for bundled helpers. Run it on both architectures alongside a first launch on a clean Mac.

In Studio, check that an HTML and CSS project without tests shows **Static checks only**. Run the Parcel sample and inspect the original checks. Change a file without saving and confirm that approval and copying the summary are unavailable. Save the file and repeat the checks. With a test account, resume a chat after relaunch, refuse a proposed tool action and verify that no change occurred. Confirm the original repository and its remotes are unchanged.

## Terminal checks carried forward from Beta 20

Run the normal suite and **bash scripts/test-native.sh** on a logged-in Mac with Metal. Confirm the Metal check passed. Test both input and marked text with an installed multilingual input method, then verify the committed text and selection in a real shell. Check wrapped text, wide glyphs, emoji sequences, repeated words and marked text cancellation. Check VoiceOver focus, line navigation and selected text in both panes. Confirm that Cancel sends no multiline paste and that a reviewed paste goes only to its original pane. Test restoring and ending a disposable persistent shell. Hold publication for unresolved input, selection, accessibility or paste issues.

Use **python3 -IB Tools/TerminalLab/studio.py** for shell timings. Keep first output, Metal draw submission and visible input latency separate. See [terminal tests](../Tools/TerminalLab/README.md).

Review the [Beta 14 checks](Beta14-Validation.md), [Beta 12 checklist](Beta12-Validation.md) and [Beta 10 release gates](Beta10-Validation.md#changes-and-outstanding-gates). Review the [Beta 9 project checks](Beta9-Projects.md#remaining-live-walkthrough) and repeat the [keyboard and search walkthrough](Beta8-Validation.md#three-terminal-walkthrough) before distribution.

For Beta 22 use the reviewed Apple client plist and set `SHURONGO_FIREBASE_USAGE=1` when publishing the pilot build. Leave `SHURONGO_USAGE_URL` unset. This enables the option to share, and each user must still opt in. See the [pilot guide](Pilot.md) before changing the reporting destination or rules.

Use the same command for every beta from a clean macOS release checkout.

~~~sh
bash publish.sh
~~~

Terminal shows six stages and an elapsed timer during long tasks. The log path at the top points to a private file in `build/` with the full compiler, test and deployment output. Review the log for local paths or account details before sharing it.

Use `bash publish.sh --check` after staging changes for local source and site checks without network access or signing. Open `build/site-preview/index.html` in the release checkout to inspect the exact page. The publisher checks both themes, the workflow links, the text alternative, and an embedded project overview before upload. It also checks that a missing light image leaves the overview visible. Keep the inline script and stylesheet in site/index.html in sync with site/install.js and site/style.css. It compares the published homepage and every public asset to the staged bytes after deployment.

The publisher updates GitHub About after pushing the site. It sets the description and website, adds the project topics and verifies all three against GitHub. For a local preview, run `bash scripts/github-about.sh`. To retry just the metadata update, run `bash scripts/github-about.sh --apply`.

For publication, install Apple Command Line Tools with Swift 6.2 or newer, Go, Node.js with npm, Python 3 and GitHub CLI. Authenticate Git and GitHub CLI for both the project and tap. The publisher reads the tag from build.sh. Bump the tag and build number there, refresh release notes, README, the in-app guide and site, then review and commit all intended changes.

The publisher compiles a dedicated signer and uses an ad hoc signature. Before reading the signing key it checks that access requires a password and no applications are preapproved. Run `bash scripts/check-signing-access.sh` to check permissions alone. This command neither creates nor reads the key material.

For an existing item, open **Keychain Access → local.shurongo.release-signing → Access Control** on the publishing Mac. Keep the original item and key. Choose **Confirm before allowing access** and **Ask for Keychain password**. Remove trusted applications, including `swift-frontend` and any old `ShurongoReleaseSigner`, from that item's list. Save and repeat the check. During publication, verify the requesting signer and approve only the current operation.

If the only remaining issue is **Ask for Keychain password**, run `bash scripts/check-signing-access.sh --require-password`. This explicitly enables the password prompt on the existing login keychain item and rechecks the saved settings in a fresh process. It requires a single match with no preapproved apps. Approve the change only in the macOS dialog. Running the script without the flag remains read-only.

The publisher packages the public Ed25519 key shipped in Beta 9 and 9.1. It never creates a replacement key. Only signing the finished ZIP requires reading the private key. When macOS asks for `ShurongoReleaseSigner`, choose **Allow** for this operation only. **Always Allow** can add the signer to the trusted list. The publisher checks permissions again after signing and stops before uploading if the list changed. Remove any trusted entries as described above and rerun `bash publish.sh`.

On a retry, the publisher verifies any existing ZIP signature against the tag, package and trusted public key. If verification fails, stop and check the source and signing records.

Keep using the publishing Mac and its original login Keychain. Losing the key requires a manual update to establish a new trust anchor for direct downloads. No private signing key goes into Git, artifacts or a shell argument. This signature is independent of Developer ID and notarization.

The publisher tests, builds one CPU architecture at a time to limit memory use, checks the package and runs the sharing smoke test against a disposable loopback relay. It signs the final ZIP, creates a compressed DMG with an Applications link and verifies all five public assets before publishing the website and update feed, followed by the Homebrew tap. It never force-pushes. Repeating the command reuses a matching archive after validating the source fingerprint, signing key and package checksum. Keep the build cache and original release ZIP and DMG until publishing finishes. Never replace a public asset with a different build of the same version.

Production notarization remains optional. Set SHURONGO_SIGN_IDENTITY and SHURONGO_NOTARY_PROFILE only with a valid Developer ID certificate and configured notary profile. Update the signing disclosures in the release notes and website accordingly.

Before distribution, test SSH, SFTP, S3, live sharing, Keychain prompts, upgrade and relaunch on clean Macs with test data. Review the manifest, Git diff, archived contents and licenses. Pattern scans cannot prove an archive is free of secrets.

## Independent app updates

The publisher generates `updates.json` at the root of the Pages site after verifying the public downloads. Schema 1 keeps the latest stable release and latest beta. Each entry includes `tag`, plain display input in `notes` and optional ZIP size in `bytes`. The publisher retains the other channel from the previous feed and rejects a version regression within a channel. Keep this file when editing Pages separately.

Run `bash publish.sh --check` to preview the current entry in `build/site-preview/updates.json`. Run `python3 -I Tests/UpdateIntegration.py` from a macOS desktop to test download, verification, replacement and relaunch for direct and Homebrew-style installs. The test uses a disposable signing key and disposable app bundles with a separate identifier. It tries to reopen the outgoing app during installation and keeps a second copy running to check that the new launch targets the updated app. Only the test copies of the Swift sources use loopback URLs. The macOS checks run this test natively on Apple silicon and Intel with Homebrew excluded from the updater’s search path. The test requires no GitHub API or release signing credentials.

A user coming from Beta 12 must first install a release containing the new updater. The previous app still uses its original discovery and install logic. Keep the release assets, signatures and cask available for this transition.

## Homebrew 7 release checklist

Edit the [cask template](../scripts/homebrew/Casks/shurongo.rb) and [tap README](../scripts/homebrew/README.md) together. The publisher fills in the release version, universal ZIP SHA-256 and release notes link after verifying the assets. A DMG has a different checksum.

- Keep `auto_updates true`. The cask version pairs `CFBundleShortVersionString` with `CFBundleVersion` from the verified ZIP. Increase the numeric build for every release, including betas with the same short version. For example, Beta 14 has version `0.1.1,16` and the ZIP URL still uses `v0.1.1-beta.14`.
- On a Mac with an older build, preview the explicit upgrade with `brew upgrade --dry-run --cask ponickkhan/tap/shurongo`. After updating in the app, verify that the same preview offers no upgrade. On Homebrew 7 a regular upgrade check can then refresh the matching receipt. Confirm with `brew list --versions --cask shurongo`. The app and its helper must never depend on that check.
- Use `depends_on macos: :sonoma` for macOS 14 or later. Homebrew 7 deprecates string comparisons such as `">= :sonoma"` and the `verified:` URL parameter.
- Remove Ruby `preflight`, `postflight`, `uninstall_preflight` and `uninstall_postflight` blocks. Shurongo needs only the `app` artifact. For other requirements, review the [declarative steps in the Cask Cookbook](https://docs.brew.sh/Cask-Cookbook).
- Preserve Gatekeeper checks. Explain the macOS Open Anyway flow for verified copies and the ZIP signature check.
- Beta 9.1 uses `v0.1.1-beta.9` so older updaters can parse it. Beta 12 uses `v0.1.1-beta.12` and build 14.
- Keep the release version and SHA-256 pinned. Review every `zap` path before release. Leave SSH keys and Keychain items alone.

Run these checks against the tap containing the candidate cask. Confirm that the reported version and checksum match the intended ZIP.

```sh
brew info --cask --json=v2 ponickkhan/tap/shurongo
brew style ponickkhan/tap/shurongo
brew audit --cask ponickkhan/tap/shurongo
brew install --dry-run --cask ponickkhan/tap/shurongo
```
