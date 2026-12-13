# Publishing Shurongo

Use the same command for every beta from a clean macOS release checkout.

~~~sh
bash publish.sh
~~~

Use `bash publish.sh --check` for local source and site checks without network access or signing. For publication, install Apple Command Line Tools, Go, Python 3 and GitHub CLI. Authenticate Git and GitHub CLI for both the project and tap. The publisher reads the tag from build.sh. Bump the tag and build number there, refresh release notes, README, the in-app guide and site, then review and commit all intended changes.

The first signed publication creates an Ed25519 key in the publishing Mac’s login Keychain. Keep using that Mac. The key is device-only. Losing it requires a manual update to establish a new trust anchor for direct downloads. No private signing key goes into Git, artifacts or a shell argument. This signature is independent of Developer ID and notarization.

The publisher tests, builds both CPU architectures concurrently, checks the package and runs the sharing smoke test against a disposable loopback relay. It signs the final ZIP, creates a compressed DMG with an Applications link and verifies all five public assets before updating the cask and Pages. It never force-pushes. Repeating the command reuses a matching archive after validating the source fingerprint, signing key and package checksum. Keep the build cache and original release ZIP and DMG until publishing finishes. Never replace a public asset with a different build of the same version.

Production notarization remains optional. Set SHURONGO_SIGN_IDENTITY and SHURONGO_NOTARY_PROFILE only with a valid Developer ID certificate and configured notary profile. Update the signing disclosures in the release notes and website accordingly.

Before distribution, test SSH, SFTP, S3, live sharing, Keychain prompts, upgrade and relaunch on clean Macs with test data. Review the manifest, Git diff, archived contents and licenses. Pattern scans cannot prove an archive is free of secrets.
