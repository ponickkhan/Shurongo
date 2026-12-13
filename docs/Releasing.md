# Preparing a release

Run from a clean checkout on macOS with Apple Command Line Tools and Python 3. Review any new release inputs before adding them to `scripts/release-files.txt`. Keep real data, user screenshots, signing keys, access tokens, exports and internal notes outside Git.

1. Verify that the proposed Git index matches the allowlist with `python3 scripts/audit.py --staged .`. Inspect the diff as well. Pattern checks cannot prove the absence of all secrets.
2. Run `bash scripts/release.sh`. This runs smoke tests and produces a universal ZIP and SHA-256 digest in `dist/`. By default the build uses a local ad hoc signature. An ad hoc preview is for review only.
3. For public distribution, use an installed Developer ID Application certificate and a Keychain notary profile. Set `SHURONGO_SIGN_IDENTITY` to the certificate name and `SHURONGO_NOTARY_PROFILE` to the profile name in your local environment. The script will send the package to Apple, staple the ticket and assess the signed build. Never put the signing material or account credentials in the repository. Update the signing disclosures in the release notes, README and site after successful validation.
4. On clean Apple silicon and Intel Macs, verify first launch, SSH sign-in and exit, SFTP sign-in and disconnect, Keychain prompts, test-bucket transfers, error recovery, tunnel stop, file permissions, appearance switching and quitting during active work. Confirm the product name, asset rights and project license before public release.
5. Create a GitHub **prerelease** for tag `v0.1.0-beta.3` using the reviewed commit and `BETA.md`. Attach only the verified ZIP and its matching checksum. Avoid the rolling latest-release link for betas.
6. Run `bash scripts/site.sh` to assemble a portable site in `dist/pages/`. The download and checksum use local relative links. The directory can be used as a GitHub Pages deployment artifact. Review the page and test both downloads before announcing it.

For the next version update the bundle version and the exact ShurongoReleaseTag in build.sh (vMAJOR.MINOR.PATCH or vMAJOR.MINOR.PATCH-beta.N), scripts, in-app guide, release notes and landing page together.
