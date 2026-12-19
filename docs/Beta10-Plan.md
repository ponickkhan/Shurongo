# Shurongo Beta 10 | Reliable transfers and session recovery

**Release goal.** A user can leave Files, lose connectivity, quit and reopen Shurongo, review interrupted work and finish a folder transfer without duplicating completed files or silently overwriting changed data.

**Status.** Build 12 targets the public Beta 10 prerelease. The maintainer passed the desktop walkthrough and the focused SFTP login retest after the password fix, and reported the native S3 checks looked good. The [validation record](Beta10-Validation.md) separates fixture coverage, live results and open checks. Checkmarks in the delivery sections describe implementation only. Release gates require separate evidence.

| Priority | Deliverable | Release decision |
| --- | --- | --- |
| P0 | Recursive folders between Mac and SFTP or S3, both ways | Finish native and endpoint verification |
| P0 | Persistent queue and recovery after quit or interruption | Required |
| P0 | Verified partial resume, bounded retries and integrity checks | Required for supported paths. Document safe restart cases |
| P1 | One transfer dashboard across projects and windows | Target after P0 |
| P1 | Reconnect SSH in place, with optional trusted folder | Target after P0 |
| P2 | Bandwidth controls and native completion notifications | Stretch goals |

**Demo.** Transfer a folder containing several small files and a 20 GB object. Interrupt after 13 GB, relaunch offline, then reconnect explicitly. Verified completed files stay untouched. With a verified contiguous checkpoint at 13 GB, only 7 GB of file payload remains. If fewer bytes are verifiable, show the actual restart point and reason. Compare the final file with the source independently.

## P0 delivery plan

### 1. Review and transfer folders

- [x] Start from the existing Files panes, Finder drops or a Project folder. Support Mac ↔ SFTP and Mac ↔ S3 in both directions.
- [x] Scan asynchronously. Show the destination, number of files, known bytes, skipped items and conflicts. Let users cancel the scan without writing files.
- [x] Offer Keep both and Skip existing for whole trees. Keep Replace for eligible file-only downloads.
- [x] Show one queue row per batch with expandable details and an action to retry failed items.
- [x] Preserve relative paths. Handle empty folders and S3 prefix markers explicitly. Skip links by default and reject unsafe paths, case collisions and Unicode collisions before writing.

**Current behavior.** Select items in either Files pane, use the transfer button, or drag from Finder. Double-click still opens a folder. Review relative paths, totals and skipped items before confirming. When a top-level name is taken, Keep both renames the whole tree. Skip existing omits the tree. Folder batches never intentionally merge or replace a directory. The existing file-only review retains Replace for eligible downloads.

Hidden descendants are excluded by default. Explicitly selected files are included. A skipped folder counts once, without enumerating its contents. Links and special files are skipped. The scanner rejects conflicting case or Unicode spellings, unsafe components, trees deeper than 128 nested levels and batches larger than 100,000 items. Choose a folder inside a bucket. One side must be local. S3 creates a marker for each directory, including empty ones. Large trees can incur extra requests.

**Local evidence.** Run `bash test.sh`. The folder tests use disposable directories, the system OpenSSH SFTP server over pipes, and fixture responses to signed S3 requests. They cover nested data, empty directories, zero-byte files, hidden items, cancellation before writing, conflicts, link substitution, S3 pagination and quarantine. These checks do not establish live AWS permissions or native drag-and-drop behavior.

**Before release.** Test Finder drops, pane-to-pane drag, project file tabs, pause and stop, disconnects and permissions in a disposable account. Verify native keyboard and pointer behavior in both appearances. Review changed destinations before retrying a failed transfer. Interrupted work is journaled locally. An ambiguous folder creation or unconfirmed remote upload can still require manual review.

### 2. Restore the transfer queue

- [x] Persist job IDs, project and connection references, source versions, paths, progress and conflict decisions. Exclude passwords, keys, tokens and signed URLs.
- [x] Reopen interrupted batches as paused. Show which items completed and which need attention. Never start a login or overwrite on launch.
- [x] Revalidate the endpoint, source identity and destination. Ask before using a changed connection or replacing a changed file.
- [x] Distinguish Pause, Stop and Discard. Explain what happens to partial files and multipart uploads.

**Acceptance check.** Quit with a mixed batch in progress, relaunch offline and reconnect. Completed files stay intact. Changed files require review. Removed connections never fall back to another host.

### 3. Resume partial files safely

- [x] Use SFTP offsets only when source identity and partial contents can be verified. Stage uploads separately from their final paths.
- [x] Resume S3 downloads against a verified object version. Record multipart upload IDs and completed part checksums for uploads. Clean up discarded parts.
- [x] Stop for review when safe continuation cannot be established. Keep confirmed progress, file payload and verification traffic separate.
- [ ] Provide a guided restart for unresolved remote placement and cleanup cases. Today a new review may be needed.

**Acceptance check.** Interrupt a large transfer, change the source on one run and leave it intact on another. Verify final hashes and byte totals. Repeat with disk exhaustion, Wi-Fi loss, sleep and cancellation during retries.

### 4. Retry transient failures without surprising the user

- [x] Retry only recoverable interruptions during a user-started run. Start with three retries after approximately 1, 2 and 4 seconds, with jitter and a bounded delay. Honor service retry guidance. Use a fake clock in tests.
- [x] Show the reason, attempt and next retry. Pause, Stop and Discard must cancel scheduled work. Exhaustion leaves a manual Retry action. Retrying a failed subtree must preserve successful siblings.
- [x] Require review for changed hosts, credentials, conflicts, permission errors, insufficient space or integrity failures. Reconcile uncertain writes before retry. Never silently trust a new key or replace a destination.

### 5. Verify data before reporting success

- [x] Check expected lengths and use a trusted digest, verified part checksums or independent readback where supported. Never treat a multipart ETag as a whole-file hash. Label size-only checks separately.
- [x] Keep unverified partials separate from final files. On mismatch preserve the original, explain the failure and offer a safe restart. Make remote verification costs and unsupported paths clear.
- [x] Test a crash between final placement and checkpoint persistence. Reconcile the actual destination before writing again. Prove a changed or corrupt partial cannot be appended to blindly.

**Build 12 scope.** SFTP and S3 recovery applies between one Mac folder and one service. Reconnect explicitly to the same endpoint and folder. SFTP verification needs remote read permission. S3 downloads require an object tag. A multipart provider must support SHA-256 checksums, listing parts and conditional completion. Completed files stay in place. Interrupted relay copies require manual review. The 20 GB fixture passed in all four directions after the memory fix. At the first checkpoint above 13 GB, exactly 6,997,657,600 payload bytes remained. The revised universal QA package passed signature, archive and loopback Share checks. Independent SFTP and MinIO recovery passed at both sizes. Native SFTP passed the refreshed walkthrough. Native S3 remains open.

## P1 user experience

- [x] **Transfers dashboard.** Show project, direction, state, verified bytes, throughput, ETA when meaningful and job-specific actions. Filter by project and state. A job appears once across windows. Navigate back to its origin. Closing a view must never duplicate execution or discard a job.
- [x] **SSH reconnect.** Reuse the tab, split position and selected pane after explicit reconnect. Offer a verified previous folder only on the same trusted endpoint. Handle missing directories gracefully. Never replay commands, restore terminal input or start a login automatically.

## P2 stretch goals

Deferred until P0 and P1 pass live acceptance.

- [ ] **Bandwidth limits.** Default to unlimited. Apply one configurable aggregate cap across concurrent jobs and allow changes without restarting. Measure sustained throughput under a controlled workload.
- [ ] **macOS notifications.** Opt in, respect denied permission and send one summary per background batch on completion or failure. Omit hostnames, paths, filenames, credentials and transfer codes.

## Deferred beyond Beta 10

Keep these independent of recovery. Confirm existing forwarding capabilities before expanding SSH scope.


| Area | Proposed work | Success criterion |
| --- | --- | --- |
| Snippets | Preview variables such as `{{host}}` and `{{project_dir}}`. | Flag missing values, quote for the selected shell and insert without executing. |
| SSH | Add jump hosts and remote forwarding. | Verify each hop separately. Default listeners to loopback and explain any wider exposure. |
| AWS | Add IAM Identity Center and role assumption. | Handle MFA, expiry, refresh, cancellation and sign-out without requiring static keys. |

## Security and engineering

- [x] Replace the terminal launch loop over the file limit. A ten-launch test with a limit of 1,048,576 measured a mean of 140.43 ms before and 8.98 ms after on the development Mac. The child retained all three terminal streams and excluded a high descriptor. The PTY regression also lowers the soft limit after opening a descriptor.
- [x] Make the signer refuse preapproved applications or missing password confirmation. The compiled check accepted a password-only test policy and rejected a weaker test policy. See [publishing instructions](Releasing.md) for the metadata-only check. The publishing Mac passed both checks for the existing item.

- [x] Match the wrapped JavaScript and unmodified CSS against the Playwright 1.65.1 registry archive.
- [ ] Pin xterm.js, FitAddon and the bundler to known releases. Keep the lockfile, build instructions, licenses and packaged digest checks. Repeat search, paste, resize, scrollback and native keyboard tests.
- [x] Exercise the local backup rules in the Firestore emulator with disposable identities.
- [ ] Run Firestore rules tests in CI against an isolated demo project. Cover verified owners, cross-account access, anonymous and unverified clients, listing, malformed data and byte boundaries. Verify the deployed rules separately.
- [x] Verify the existing signing item requires a password and has no preapproved applications. The maintainer confirmed both conditions in a fresh process.
- [ ] Pilot Swift Package Manager and Swift Testing or XCTest on transfer planning. Keep the native UI, PTY and packaging tests.
- [ ] Surface failed saves and cleanup failures that affect user data. Redact sensitive details. Extract the terminal strip and project overview from the large views as those areas change.

## Starting point

Beta 9.1 is `v0.1.1-beta.9` at `7fac378`, build 10. The local release tag, all 141 release files, ZIP signature against the previous publisher key, and ZIP and DMG checksums matched during planning. The first folder preview used build 11. The current development build uses `v0.1.1-beta.10`, build 12.

Start with [transfer planning and queue behavior](../Sources/Transfers.swift), [file staging](../Sources/Storage.swift), [SFTP](../Sources/SFTP.swift) and [S3](../Sources/AWS.swift). Reuse the existing queue controls and conflict review. Preserve quarantine metadata, bounded downloads and credential binding.

## Development build 11

The local Apple silicon preview passed strict, deep ad hoc signature verification and the temporary ZIP audit. The source audit passed for 146 files. The complete test run reported 131 PASS lines across 13 Swift executables and the renderer fixtures. One queue test created a destination folder after review, verified that no children were written into it and retried only the failed subtree without changing the successful sibling.

The packaged headless renderer passed the search and viewport tests, including 20 detach and activation cycles. With eight sessions of 5,000 rows, p95 was 50.6 ms to the first match and 3.9 ms for live updates over 20 runs. At build 11, native interaction, live SSH and AWS, Intel packaging and the publishing Keychain still needed verification. See the build 12 validation record for later results.

## Release gates

- [x] Complete 20 GB fixture recovery in four directions. Verify payload offsets, final hashes, offline discovery and completed sibling identity. Document verification traffic separately.
- [x] Pipeline bounded SFTP requests and remove duplicate reads. Check out-of-order replies, short reads, rejected writes, staged corruption and same-timestamp source changes. Separate verification progress from payload speed.
- [ ] All P0 scenarios pass on disposable targets in both directions. Report separately what ran in fixtures, the native app, real SSH and real AWS. A missing environment remains unverified.
- [ ] No silent corruption, overwrite, wrong endpoint, duplicate execution, unexpected login or persisted credential. Document unsupported resume cases and remaining partial cleanup.
- [x] Run the desktop checks for the original build 12. Two visible launches, keyboard routing and reconnect, disposable Keychain operations and concurrent Share transfers passed.
- [x] Complete the refreshed desktop walkthrough for SFTP, pause and relaunch, idle recovery, file controls, menu bar tunnels, notifications and both appearances.
- [x] Native S3 checks reported successful by the maintainer.
- [x] Verify the revised S3 worker against disposable HTTPS MinIO. Both 128 MiB directions resumed at 80 MiB with completed siblings unchanged. The valid listing and deliberate signature rejection passed separately.
- [x] Verify first-use SFTP login on the revised native package. The maintainer reported that the password-before-username retest passed after the fix.
- [ ] Verify optional account sign-in with a disposable test account.
- [x] Verify Beta 9.1 model compatibility, release discovery and test-signed archive validation with isolated fixtures.
- [ ] Verify the installed upgrade separately. Review renderer provenance, Firestore rules and signing evidence before publication. Record residual risk and any blocked checks.
- [x] Compare the new full test run to the build 11 baseline. Record exact build, environment, test results, fixes, reruns and remaining risks. The maintainer requested publication after the desktop retest.

## Release checks

Use disposable data and isolated connections. Exercise both transfer directions, multiple windows, project switching, concurrent queues, empty files, large trees, unreadable paths and interrupted transfers. Check light and dark layouts and keyboard navigation in the native app. Verify upgrade discovery from Beta 9.1, signed packages, Homebrew and the staged site before publication.
