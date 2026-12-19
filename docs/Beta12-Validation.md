# Beta 12 release checklist

Target `v0.1.1-beta.12`, build 14. The preceding public build is Beta 10, build 12. Beta 11 was a development preview.

## Local rehearsal

The Beta 12 candidate passed 13 compiled test suites and the terminal renderer checks. The updater from the Beta 10 tag selected Beta 12 directly and validated the extracted app identity and retained public key. A disposable signature passed with the test key and failed with the real public key. This does not establish publisher identity.

Both CPU architectures were present in the app and all four helpers. The packaged MCP bridge, concurrent loopback transfers, source and ZIP audits, and the website in both themes passed. The initial disk image added Finder metadata and failed strict validation. The corrected image passed strict checks on both the mounted app and a temporary installed copy. The installed files matched the ZIP.

The preceding preview checks used signed-in Claude Code and Codex sessions against disposable targets. Those live tests used the separate test bundle with automated approvals. The regular app still needs a clean-Mac walkthrough and a real signed upgrade before broad distribution.

## Before signing

- Run `bash publish.sh --check` on the reviewed checkout. Confirm the release notes, installation links, project permissions guide and privacy disclosures.
- Run `bash test.sh`. Check the direct Beta 10 to Beta 12 update and Homebrew fixtures. In both Go modules run the race tests and vet checks. Include the `shurongo_test` build tag for the disposable lab.
- Run the [project tools checks](ProjectTools.md#maintainers) using test profiles. Cover both signed-in clients, approval refusal, policy blocks, audit privacy, identity drift and unverified results. Test only with synthetic data and disposable targets. The preview uses its own app ID and contains lab tools omitted from the release.
- Verify the universal app and extracted ZIP. Inspect both architectures of the app, updater, Share helper, MCP bridge and relay. Check the bundle ID, tag, build, account configuration and update public key against the previous release. Run the packaged bridge and loopback Share tests. Check the archive allowlist, hashes and disk image.
- Repeat the [existing release walkthroughs](Releasing.md) on clean Macs. Include a real upgrade from Beta 10, a new project with no agent access, linking a test folder, declining a request, enabling a read, unlinking the folder and relaunching. Confirm unrelated projects keep their original permissions. Verify each architecture on hardware where available.

## Publishing

Keep local rehearsal packages private. They have no publisher update signature. Use the normal publisher for the final ZIP signature, matching DMG, tag, GitHub prerelease, tap and website. Check the final downloads against the locally signed assets. Do not reuse a preview app or change the previous update public key.
