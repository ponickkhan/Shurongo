# Beta 10 validation

**Beta 10 prerelease · Build 12 · 19 December 2026**

The maintainer passed the refreshed desktop walkthrough and reported that the native S3 checks looked good. The earlier S3 delete returned a service access denial. The native AWS walkthrough did not establish a successful delete or provide timing or hash measurements. The refreshed 128 MiB recovery test passed against local MinIO over HTTPS. The independent 20 GB MinIO and SFTP runs predate the latest S3 changes. Additional desktop scenarios, service failure cases and release checks remain open.

The target tag is `v0.1.1-beta.10`. Tests ran on an Apple silicon Mac with macOS 26.6.2 (25G83). These checks used ad hoc signed test builds. No installed application was replaced. The release publisher checks the final signed download separately.

## SFTP first login · 19 December

The maintainer reported that the desktop walkthrough worked except for a second password prompt after accepting the test host fingerprint. Entering the password before filling a blank username triggered unconditional password clearing in the form. The trust step and password challenge are separate. The disposable server generates a fresh host key and uses an ephemeral port each time it starts.

The form now tracks which destination fields were already filled when the password was entered. It retains the password while the user finishes previously blank fields. Changing an established field clears the password with a visible explanation. Submitting the form binds all fields, including the default port. The identity prompt explains what happens after trust. One-time reconnects still require a new password. Saved connections continue to require explicit Keychain opt-in.

The updated universal preview executable had SHA-256 `5e833b32e36a126b70c1ac8ccac1925f5612f94ee557fa9e8f1cac0a08d50e81`. The 13 Swift suites and renderer checks produced 176 PASS lines. Regression coverage includes character-by-character username entry after a password, endpoint changes, cancellation before password access, exactly one fill after trust and no replay on one-time reconnect. Both architectures, bundle signatures, archive audit, kit extraction and isolated Beta 9.1 test-key upgrade and rollback passed.

The maintainer reported that the focused native retest passed on the updated candidate. The shared login kit matched the verified local ZIP. Entering the password before the username and accepting the verified host fingerprint no longer caused an extra password prompt. This closes the first-login issue. Cancellation and one-time reconnect behavior were also covered by the automated tests.

## Release rehearsal · 19 December

- The diagnostics preview identified itself as Beta 10 build 12. The executable SHA-256 was `6f7dae153c277c2ba47f13c083dffcd6815b61c4f67d1e5011375b3dc4b30103`. Strict signature, both architectures, ZIP contents, 163 source files and the isolated Git index passed. All 13 compiled suites and renderer tests passed again with 174 PASS lines and no skips.
- Fresh 128 MiB SFTP transfers over disposable SSH pipes and offline S3 fixtures resumed both ways after interruption. File hashes, completed siblings and quarantine checks passed. This initial offline run did not contact AWS or MinIO. The independent MinIO rerun is recorded below.
- The archived Beta 9.1 verifier rejected the QA package as a production update and accepted the disposable test-key package. Tamper rejection, extraction, atomic swap and rollback passed in a temporary directory. No installed upgrade or production signing took place.
- The Homebrew dry run and full audit passed against a temporary cask for the QA ZIP with the isolated test tap trusted. The clean test profile initially refused the untrusted tap. The normal installation guide covers that prompt.
- The publisher's local check passed in an isolated checkout with a fresh Swift module cache. The light and dark site rendered at five widths. The hero, fallback image, gallery, zoom, tour link and static install link passed. A shared cache initially produced a duplicate Swift module error.
- The maintainer ran the [signing access check](Releasing.md) on the publishing Mac. The read-only check passed first. Running with `--require-password` then confirmed the same result in a fresh process. The existing key requires password confirmation and has no preapproved applications. No repair was needed on this run. This verifies the access policy only. The release ZIP still needs signing and verification.

## Final local rehearsal · 19 December

- The cached `playwright-core` 1.65.1 trace viewer module had SHA-256 `d9711a3d5b304fccf3252a2e6b7d471b5a9903ab61ae265a7afec9166e17991c`. Applying only the two wrapper edits in [NOTICE](../NOTICE.md) reproduced the packaged JavaScript byte for byte. CSS matched directly. The maintainer repeated this comparison against the registry archive and passed. The exact xterm.js and FitAddon versions remain unconfirmed.
- The packaged renderer passed Find, Follow, selection, paste and 20 detach/activate cycles. Headless p95 across 20 runs with eight 5,000-row sessions was 55.4 ms for first results and 3.6 ms for live updates. This does not verify native focus.
- Both 128 MiB recovery runs passed again using isolated SSH pipes for SFTP and offline fixtures for S3. The Beta 9.1 verifier built from the archived commit accepted the archived release, rejected the unsigned-for-production candidate, then verified a disposable test signature, tamper rejection, swap and rollback.
- A refreshed desktop kit passed archive checks, deep signatures and both CPU slice checks for Beta 9.1 and Beta 10. Its manual replacement test runs in a disposable account at a temporary path. The desktop interaction and installed production update have not been verified by this preflight.
- The maintainer passed the local Firestore emulator test for owner access, cross-account requests, unverified and unauthenticated requests, listing, schema and byte limits. Expected denials were asserted. Deployed rules and CI remain separate checks.
- The local HTTPS MinIO test reached readiness and stopped during setup with a ListObjectsV2 signature mismatch. The harness had a stale catch for a generic denial when deliberately sending an invalid secret. The original log did not identify which listing failed. The revised test reports the valid listing separately and accepts only the expected HTTP 403 SignatureDoesNotMatch for the deliberate failure. The offline regression accepted this exact rejection and failed closed on AccessDenied, HTTP 400 and a successful response. Both offline recovery directions and all four hashes and quarantine checks passed.
- The maintainer reran the corrected harness against disposable MinIO over HTTPS. Bucket creation and signed ListObjectsV2 passed. MinIO rejected the deliberately incorrect secret. Upload and download of a 128 MiB payload each stopped at 80 MiB. Offline discovery found the checkpoint and a fresh process transferred the remaining 48 MiB in each direction. All three completed siblings were unchanged. All four SHA-256 and quarantine checks passed, and the server was removed. This test used no AWS account.

## S3 error reporting · 19 December

The previous preview returned the same message for simulated HTTP 403 responses containing AccessDenied, InvalidAccessKeyId and SignatureDoesNotMatch. A successful 204 was accepted. The original live rejection cannot be classified from the old message. No user credentials, live service requests or changes to access policies were used to investigate it.

The file action sheet now distinguishes the failing operation and offers **Copy details**. Diagnostic text includes the operation, HTTP status, a recognized error code and a validated short request ID when available. It omits object keys, server messages, extended IDs and credentials. A partial batch keeps its completed count on screen. A rename error after copying preserves the warning that the original may still exist. Conditional deletes still use the reviewed ETag.

An isolated URLSession fixture checked a rejected delete, a staged download and a ranged download. Additional fixtures checked invalid keys, signatures, temporary credentials, clock skew, changed objects, unknown or malformed responses, and a denial after one successful deletion. No private payload appeared in copied diagnostics. The maintainer subsequently reported DeleteObject, HTTP 403 and AccessDenied from the updated panel. The service rejected this attempt. The policy responsible is unknown. This verifies the error path only.

## Amazon S3 folder deletion · 19 December

The context menu, pane footer and keyboard handler previously hid or blocked Delete whenever a folder was selected. They now use the same eligibility check for file, folder and mixed selections inside Amazon S3 buckets. Bucket deletion, folder rename and destructive actions on custom endpoints remain unavailable.

The review reads every page under the exact slash-terminated prefix, including hidden objects and folder markers. It checks the set again before deletion, then sends a conditional request per reviewed key. Stop ends the sequence after the current request. A new key created after the last review is outside the approved list and can leave a folder visible. An interruption can leave an incomplete deletion.

The signed-request fixture covered nested and hidden keys, literal plus signs, Bengali names, folder markers, mixed selection, multiple pages, a missing page token, duplicate and out-of-scope keys, a changed listing, an ETag conflict and Stop. A separate AppKit test exercised 24 menu configurations across list and grid views with mock actions. No live S3 data was changed. A visible window walkthrough and tests against a disposable AWS bucket remain open.

## Removing unfinished downloads offline · 19 December

The maintainer confirmed unlocking the SFTP upload worked. Two separate discarded downloads still protected their local destinations. Cleanup previously tried to resolve the original service even though only local staging files needed removal. Read-only checks matched the original directory, parent and stage identities for an empty S3 partial and a 200 MiB SFTP partial. Neither job was changed.

Files now offers **Remove download** before a separate Trash review for an exact, single-job selection. The same operation is available in Transfers and the recent download bar. It checks the job lease, directories and private staging files and leaves completed items untouched. A discarded SFTP upload can be removed from the list while offline. That archives its local record and leaves remote files alone.

All 13 compiled suites and renderer tests passed with 171 PASS lines. The new regression covers an exact folder selection, refusal of symlinks and replacement files, a fresh Trash review and upload archival. A separate test exercised asynchronous removal with disposable S3 and SFTP records. Both rejected a competing lease, removed only the verified partial without a connection, retained the completed file and stayed removed on rediscovery. The automated test simulated Trash.

The maintainer reported that the updated desktop workflow worked. A read-only follow-up found the test destination folder and its pending download record gone. This resolves the reported folder lock. The follow-up did not inspect Finder’s Trash or verify live S3 throughput.

## Local source locked by discarded SFTP upload · 19 December

The reported local folder was still protected by a discarded SFTP upload from 15 December. The S3 download had a different destination. Retrying remote cleanup requires the original file to verify the remote partial. The original UI gave no way to release the local folder when the SFTP service became unavailable.

**Unlock source** now asks for confirmation on idle SFTP uploads awaiting cleanup. It stores consent in the job’s cleanup record and keeps the server-side destination protected. The lock applies again during cleanup retries. Moving or changing an original can prevent later remote verification. No user files or saved jobs were modified during verification.

All 13 compiled suites and renderer checks passed (170 PASS lines). Regression coverage includes overlapping transfers, restart, retry, destination protection and a simulated Trash operation. A separate disposable test drove the asynchronous unlock, refused a competing journal lease and rediscovered the unlocked job with its partial progress and original bytes intact. The first fixture used a synthetic file entry and correctly triggered stale-selection protection. The run using a fresh directory listing passed. Native confirmation and actual Finder Trash remain unverified.

## Automatic S3 downloads · 19 December

The maintainer's next native download used the fixed 12-request preview. The 536,870,931-byte file finished about 859 seconds after the folder was created, averaging roughly 625 KB/s. Its SHA-256 matched the source, as did the empty and 128-byte files. All three had quarantine attributes. Saved bytes advanced unevenly. The timestamps include waiting for earlier ranges and cannot isolate the network bottleneck.

The folder did **not** complete. The manifest recorded a plus instead of the space in a 27-byte Bengali filename, leaving an empty partial. The new listing decoder handles both space encodings before percent decoding and preserves literal plus signs, unencoded keys and opaque continuation tokens. Previously saved jobs retain their original names. Discard the unfinished partial and refresh the listing before copying the missing file.

The new preview removes the worker selector. Each large S3 download starts with up to four requests, compares throughput while varying concurrency, backs off after a retry and respects a maximum of 12 or a lower saved limit. Speed and ETA use roughly six seconds of useful progress. A delayed first range and a timeout on the eighth produced 66 requests for 65 ranges in a simulated 512 MiB + 19 byte URLSession download. Every byte matched. An isolated folder scan and download preserved distinct 27-byte files with a space and a literal plus in their Bengali names. Offline 128 MiB recovery passed in both directions, including hashes and quarantine.

The package scanner previously joined a NUL-terminated SFTP scheme to unrelated binary bytes. The corrected rule stops at NUL. Synthetic credential URLs still triggered detection for all six schemes.

The automatic preview passed all 13 compiled suites and renderer checks (169 PASS lines), strict signature checks, both architectures and the ZIP audit. Executable SHA-256 is `73fbe37b91e3aaf3c2966649cd97b6cafe31560705afc2eef6c124af30e32026`. Repeat the native folder test from a fresh listing and compare throughput on the same network before claiming a speed gain.

## S3 folder download follow-up · 19 December

The maintainer reported a successful native S3 folder upload including pause and resume. During the return download, the journal showed eight parallel requests. It advanced to 64 MiB saved, then 120 MiB received with only 64 MiB saved. At 192 MiB saved the local partial matched the corresponding source prefix. The manifest described six entries totaling 536,871,086 bytes. The underlying network conditions and exact reason for the interrupted batch are unknown.

The previous worker waited for a whole group of ranges. A single failed range discarded successful neighbours. In-memory GETs also bypassed the transport's session pool. The revised worker uses the pool, saves contiguous 8 MiB blocks in order, retries individual ranges within the item retry limit and shows incoming bytes separately from durable progress.

An isolated URLSession test simulated a 536,870,931-byte object with eight lanes, a slow first block and one timeout on block eight. Both versions verified the returned bytes. The previous worker made 73 GETs and received 595,591,187 bytes. The revised worker made 66 GETs and received 536,870,931 bytes, avoiding seven repeated ranges (56 MiB). This measures retry traffic under a controlled failure. It does not establish a live AWS throughput improvement.

The new local universal preview passed strict signature checks, architecture checks, ZIP audit and packaged renderer tests. The executable SHA-256 is `d3f7f882e08ee048bc54a2f83ccdf47cb76cc50ed3f8c9c1f4bdca3a15db7a43`. All 13 compiled suites and renderer checks passed with 166 PASS lines and no skips. The offline 128 MiB S3 interruption test passed both directions with hash and quarantine checks. Repeat the native download and service checks on the new preview before release.

## Native desktop walkthrough · 19 December

The maintainer reported that all steps in the refreshed build 12 walkthrough passed, with no UI issues. This is a manual report. The local `Shurongo-QA-Refresh` kit also passed `Start.command --verify` for the app and server signatures and the expected executable hash.

- Files passed the 512 MiB SFTP round trip, pause, relaunch, explicit resume and download verification.
- The idle disconnect test passed in list and grid views, including viewing the cached listing and reconnecting on demand.
- Folder creation, rename, Properties, multi-selection removal and discarding a separate stopped transfer passed.
- The local port forward, menu bar controls, web shortcut, notifications and both appearances passed.

The walkthrough used a disposable local server. The separate S3 desktop flow and the third-party server’s idle policy were outside this report.

## Independent SFTP recovery · 16 December

The local `Check-SFTP.command` harness compiled the current transfer worker and routed its test-only SFTP connection through the macOS OpenSSH client. A separate Go service used `golang.org/x/crypto/ssh` and `github.com/pkg/sftp` v1.13.6. It accepted a single disposable account with a fresh client key, presented a pinned host key and restricted file access to the temporary server directory. OpenSSH used private pipes because the runner denied local socket binding. This covered SSH authentication and SFTP operations. Network interruptions, third-party idle policies and the packaged Files interface require separate checks.

The server recorded successful read and write offsets independently of the worker. The harness compared them with the expected ranges, including verification reads, checked process exit after each phase and compared the three completed siblings by content, inode, size, modification time and change time.

The 128 MiB trial passed in both directions. Each worker stopped at 80 MiB. Discovery ran without credentials or a login. Resume transferred 48 MiB of new payload and finished the original partial file. The remote and downloaded hashes matched the source. All four downloaded files carried quarantine attributes.

### 20 GB SFTP follow-up

The local `Check-SFTP.command --large` run exited successfully. Each direction used the same 20,000,000,000-byte payload and three completed siblings. The test killed only the worker at byte 13,002,342,400. Discovery opened zero SSH sessions and issued zero server reads or writes. Each explicit resume authenticated once, checked the saved prefix and transferred the remaining 6,997,657,600 payload bytes in 835 blocks.

| Direction | Server records before interruption | Server records after resume |
| --- | --- | --- |
| Upload | 1,550 writes | 1,550 prefix reads, 835 writes and 2,385 full verification reads |
| Download | 2,385 source verification reads and 1,550 payload reads | 1,550 prefix reads and 835 payload reads |

Independent SHA-256 checks on both the server and Mac matched `1dcb0d69c3216d9c55446a7254b15ae3253dd1131ba726895783e3a628d97207`. Each placement retained the staged inode. The three siblings remained unchanged. All four downloads carried quarantine attributes. Both journals retired, all six authenticated sessions and their process groups exited, and the harness removed the disposable keys and files.

**Performance observation.** Each direction used 33,002,342,400 bytes of verification reads in addition to the 20 GB payload. The download spent about 107 seconds reading the remote source before saving the first block. These measurements reflect local SSH pipes and exclude protocol overhead. They do not predict performance over a remote network.

## Independent S3 recovery · 16 December

The maintainer ran the local QA script `Check-S3.command` on the Mac. The test used Shurongo’s transfer worker, a temporary certificate pinned in the test process and a disposable MinIO container on loopback. The image was `ghcr.io/coollabsio/minio@sha256:69b55a1c1c5dc285ce04db96689f5b2102317fc77a50680a1874ca6efd1c87f9`.

- HTTPS readiness, signed bucket creation and listing passed. The server rejected an invalid signature.
- Upload and download each stopped at 83,886,080 bytes of a 134,217,728-byte payload. Each journal reopened offline. A fresh process transferred the remaining 50,331,648 bytes in each direction. All three completed siblings stayed unchanged.
- All four downloaded files matched their SHA-256 references and retained macOS quarantine attributes. The payload digest was `b72035dd06c0a4b752353cac19c512201bcd9660e7d785cf7e5addfbcd62e85e`. The script reported server cleanup.

### 20 GB MinIO follow-up

The maintainer ran `Check-S3.command --large` with a new disposable server. The same HTTPS and signed request checks passed. The source SHA-256 matched the 20 GB fixture reference below.

The upload stopped at 13,002,342,400 bytes. Offline discovery succeeded. The resumed worker finished with 2,385 part receipts and 20,000,000,000 payload bytes. The harness advanced to download after checking the remaining 6,997,657,600 bytes, source digest and unchanged sibling metadata.

Read-only inspection of the download journal showed 13,002,342,400 confirmed bytes at 01:38:26 local time. The resumed count advanced to 13,086,228,480 at 01:38:38 and reached 20,000,000,000 at 01:39:53. The final payload counter equalled the file size. An independent read of the saved file matched the source SHA-256, `1dcb0d69c3216d9c55446a7254b15ae3253dd1131ba726895783e3a628d97207`. The three smaller files matched byte for byte. All four files carried quarantine attributes. The temporary directory disappeared at 01:40:29. The restricted runner could not confirm Docker container removal or read the final Terminal exit status.

These tests exercise worker recovery against an independent S3-compatible service. They do not exercise AWS, the packaged Files interface, rename or deletion.

## SFTP listing and reconnect follow-up · 16 December

The maintainer still saw disconnect code 11 with the keepalive build. The third-party policy is unknown. A successful listing now stays in memory when the login ends. The pane displays its timestamp. Reading the existing rows does not start a new login. Refresh or navigation initiates a single login with the original host and authentication method. Opening a cached child first checks its name and directory type in the refreshed parent. Edits, removal and transfers require a fresh listing. Explicit disconnect clears the pane.

- `Browser.swift` retains the current listing, restores folder history and handles user-initiated reconnection. `Files.swift`, `FileTable.swift`, `DraftEditor.swift` and `Transfers.swift` handle the read-only state and actions. `SFTP.swift` tracks idle-check replies in memory. `Tests/ShellSmoke.swift` covers a lost session, single reconnect, empty directories, folder replacement, history, filter retention, one-time password challenges and explicit disconnect.
- An offscreen AppKit harness used a disposable local OpenSSH SFTP child and simulated SSH login process emitting the reported code 11. A native table retained both rows at widths 335 and 425. Table and grid activation opened the requested child after a new listing. The grid menu kept modification actions unavailable. The one-time login prompted again on refresh and loaded both entries after a test reply. This exercised the pane and controller actions offscreen. Physical input, the third-party host and the packaged desktop app were not exercised.
- All 13 compiled suites and the renderer checks completed with 164 PASS lines and no skips. The universal build reused the pinned Share helper. Deep signature, architecture and ZIP checks, test cask dry run and full audit, disposable upgrade rehearsal, and packaged renderer checks passed. Executable SHA-256 was `1aa04aed1c5d0aa261aa202d73b7b587f3e16795934f1951362363cd03e904ac`. Desktop and independent service gates remain open.

## Idle SFTP follow-up

The earlier Files pane kept SSH connected but closed the SFTP subsystem after each listing. SSH keepalives alone may leave a server’s SFTP idle timer untouched. The pane now retains one idle SFTP channel, checks the current directory with a read-only REALPATH request after 30 seconds idle, and releases it on disconnect. Requests never start a login. The server can still end a session. An empty SSH disconnect reason with code 11 now offers a plain-language explanation. A specific remote reason remains visible.

- Two authenticated disposable OpenSSH clients used private pipes and an instrumented Go SFTP endpoint with a 40-second application timeout. With SSH keepalives alone the server timed out at 40 seconds. With the SFTP check it observed REALPATH at 32 and 65 seconds. A second listing after 68 seconds reused the same child and single login. This experiment used the Swift transport with a test process configuration, outside the desktop app. The provider’s own policy remains unknown.
- The local OpenSSH regression checks in `Tests/ShellSmoke.swift` cover channel reuse, idle requests, stale cancellation, active cancellation, failure without reconnection, and pane disconnect with a retained login. `Sources/SFTP.swift`, `SSHRun.swift`, `Browser.swift`, `Storage.swift` and `AWS.swift` implement the lifecycle and cancellation changes.
- `bash test.sh` produced 162 passes with no skips. The universal QA preview reused the pinned Share helper. Deep signature, both architectures, ZIP audit, both renderer fixtures, test cask dry run and full audit, and disposable updater rehearsal passed. Packaged search p95 was 49.1 ms for initial results and 3.5 ms for live updates. Main executable SHA-256 was `e9fabf8f451ff5f83c5404e7d675a146bd08a3fad54e3bbf4048f68a0ed5eaff`. Earlier desktop and large-transfer evidence predates this change. The native walkthrough and independent service checks remain open.

## Release readiness recheck

- The current menu bar candidate passed 160 checks, strict deep signature verification, universal architecture checks for the app and both helpers, resource comparison and a temporary ZIP audit. Packaged renderer p95 was 45.9 ms for eight terminals with 5,000 rows each and 3.6 ms for live search.
- An independent process was interrupted at 80 MiB of 128 MiB in each transfer direction. Relaunch discovered the journal offline. Resume sent the remaining 48 MiB in six blocks and preserved three completed siblings. Hashes and Mac quarantine checks passed. The SFTP exercise used disposable OpenSSH sessions over pipes and needed 208 MiB of verification reads per direction. S3 used a file-backed test transport.
- The archived Beta 9.1 updater verified its release proof and rejected the QA app as a production update. With a disposable test key, it accepted a test proof and cask, rejected tampering, extracted the app and completed a temporary swap and rollback. This does not verify a production upgrade.
- The maintainer ran `Check-Blockers.command` on the Mac. The app matched the local archive and test cask, the isolated Homebrew dry run passed, and the full cask audit passed after the Ruby dependencies downloaded. This covers the local candidate. The final published archive and tap still need verification.
- The current signed app aborted during AppKit registration in the restricted runner. The earlier desktop checks predate the latest changes. Interactive file actions, tunnel controls, alert delivery, sign-in and the independent service checks below remain open. No installed app, live release or production credentials were used.

## GitHub and website preflight

The local publisher check passed against a throwaway Git index with 163 reviewed files. It verified the Beta 10 asset URLs and staged blobs. The WebKit preview tested dark and light layouts at 320, 390, 760, 1100 and 1440 pixels, including the overview, Follow, the menu bar panel, the story and privacy sections, gallery, zoom and tour links. Missing light artwork retained the main screenshot. The installation link and embedded overview still worked with scripts removed. Both 50-second MP4s decoded fully at 1600 × 1120, 1,200 frames each.

The issue forms and configuration parsed locally. The About metadata script was previewed only. GitHub rendering, live release downloads, public Pages assets and the tap still require post-publication checks. The release checkout was left untouched.

## Menu bar tunnels and notifications

The menu bar preview passed 160 checks across the test run, including 13 Swift suites with no skips. The 155-file source audit, temporary archive audit, strict deep signature check, Intel and Apple silicon checks, and packaged renderer fixtures passed. The ad hoc build reused the verified Share helper. Main executable SHA-256 was `4771332f5d806455c971582f0ab14a9c8a6fa7cfc63aeadc3106ef5aead97eca`.

Disposable PTY tests covered direct start and stop, stale actions after replacement, retry, host review, local web URLs and alert filtering. Repeated wake callbacks produced one interruption and one recovery. Five failed retries produced one interruption and one final attention event. Quitting did not emit a stop notification.

Native offscreen renders showed three rows in a 366 × 253 panel and one expanded row in a 366 × 379 panel. The offscreen window had no WindowServer number and did not accept simulated clicks. On a desktop, verify menu bar opening and closing, scrolling, details expansion, one-click control, copy, the web shortcut with a disposable local web service and manual MySQL checks. Verify the bell's opt-in and denied states, actual banner delivery and routing back to the correct tunnel when a notification is clicked. No notification permission was requested during automated testing.

## File actions and Properties

The first multi-folder dialog rejected an entire selection when one source or destination overlapped a saved transfer. In the disposable walkthrough a renamed SFTP folder also contained an upload partial whose identifier matched the original destination record. The revised preview marks protected roots and freezes the remaining selection before confirmation. A private OpenSSH test deleted two eligible folders while keeping the paused source, the renamed partial and its sibling. The test also checked a different connection, a local copy with a different target name, an entirely locked selection and a transfer completing between review and confirmation.

The revised universal preview passed strict deep signature verification, the archive audit and the packaged renderer checks. Main executable SHA-256 was `4a482a8b12e65a49ac7e203040dbad7404d6692068a4aaef103dc7a6f8de5e16`. The full rerun reported 156 passes, 13 Swift suites completed and no skips. The 153-file source audit passed. A separate SFTP recovery regression verified that cleanup stopped when the upload directory was missing. After restoring its name, Discard removed only the verified partial and left the adjacent file intact.

Static Clean and Midnight previews showed the selected count separately from the number of nested items. These used stand-ins for native scrolling and button styling. In the native app, confirm that only unlocked names contribute to the button count, **View Transfers** opens the dashboard without deleting anything, and protected items remain selected after removing other folders.

The file-management preview passed 154 checks across the test run including 13 Swift suites, with no skips. The 153-file source audit, archive audit and strict deep signature verification passed. The ad hoc preview contains Intel and Apple silicon code and reuses the previously tested, byte-identical Share helper. Main executable SHA-256 was `1c5a398b7d3ef8a65b2d82d888a0d43be533e8ed1ea316d47b60693d44312cb2`. The packaged headless renderer passed 20 detach and activate cycles. Across 20 benchmark runs with eight sessions of 5,000 rows, p95 was 52.6 ms to first results and 4.1 ms for live updates.

In list and grid view, test right-click, F2, ⌘⌫ and the pane footer using disposable items. The confirmation must match the exact selection, folder and service. Test cancellation before confirming. For local removal, check Finder’s Trash and restore an item. On SFTP, review the full file count before deleting a test tree. Include a hidden file, then verify that a link or transfer partial blocks a separate deletion. Test a changed destination and confirm that the original remains intact.

Automated tests in `Tests/ProjectSmoke.swift` exercised exclusive local file and folder renames, stale selections, simulated multi-item Trash, OpenSSH SFTP rename and recursive deletion, and refusals for collisions, links, changed trees and private staging files. Signed S3 fixture requests covered the conditional copy, destination check and conditional delete. Destination conflict, an error embedded in a successful HTTP response and a short copy all prevented source deletion. A changed source caused a conditional deletion failure. Real Finder Trash, live S3 and native menu interaction still need verification.

The Properties sheet was rendered offscreen in Clean and Midnight. A two-line SFTP path and an S3 key containing a 790-character unbroken segment stayed inside their dedicated path area. The metadata divider was separate. Test the full-path tooltip and Copy path on the desktop.

## Transfer sheets and disposable SFTP

The file and folder sheets share a route summary, destination picker and compact preview. The dashboard prioritizes running jobs, groups controls and clears only completed entries in the current filter. The suite reported 151 PASS lines and no skips across the 13 Swift suites and renderer fixtures. A new regression checks speed and remaining time during payload transfer, verification and pause.

The revised ad hoc universal preview passed the strict deep signature check, both architecture checks for all three executables, Firebase configuration, temporary archive audit and packaged renderer tests. Its Share helper matched the previously tested binary byte for byte. Main executable SHA-256 was `e1bb140b24d7a37950999bab7cdc6c70e9fa9d700067c87d4544d81d1935833e`. Clean and Midnight layout checks used an offscreen renderer and a private static-row preview because native controls and scroll views were unavailable there. Verify live scrolling, focus, controls and confirmation dialogs on the desktop.

A local QA helper serves only SFTP under a private temporary directory. It generates a host key and password per launch. On the desktop it binds to an ephemeral IPv4 loopback port, checks its own login and file operations, and limits uploads to 16 MiB/s so the operator can pause. The helper and test inputs are outside the release manifest.

The restricted runner could not bind TCP. Over private pipes the macOS OpenSSH client passed password login, upload, rename, listing and byte comparison. The Go fixture passed offset reads and writes, Unicode names, shell and link rejection and filesystem isolation. A separate run used the instrumented transfer worker with a test-only public key and the same server file handlers. A copy of the four-file sample included a 512 MiB payload with a 19-byte tail, an empty file and a nested Unicode filename. Upload and download each stopped at a 128 MiB checkpoint and resumed to 536,871,086 file bytes. Independent SHA-256 comparisons against the original manifest passed on both sides. All four downloaded files retained quarantine. The test removed its own temporary directories and left the operator’s sample intact.

**Desktop SFTP follow-up.** The maintainer reported that the manual test looked good. Inspection of the disposable server found three complete uploads, including two renamed copies. Each had four files totaling 536,871,086 bytes. All 12 file sizes and SHA-256 hashes matched the source manifest. Two other folders were unfinished. One held a 306,184,192-byte private staging file and the other contained only directories. Check the corresponding transfer states before judging cleanup. Paused and stopped jobs can retain partials.

After the maintainer downloaded the original folder, the Files checker verified all four relative paths, sizes, SHA-256 hashes and quarantine attributes. Two unfinished jobs retained partial files, one on the server and one on the Mac. Both had journal records and neither had a pending cleanup marker. This evidence does not establish whether Discard was confirmed on either job. Verify Discard on the exact named job. It may leave created directories in place. The subsequent independent S3 recovery run is recorded above.

## Revised universal QA package before the transfer sheet changes

The maintainer ran `Check-Beta10-Full.command` on 15 December. The isolated build passed the 152-file audit, the pinned croc 11.5.4 and Go 1.27.5 checks, Firebase client configuration, temporary ZIP audit and two simultaneous loopback Share transfers. This was an ad hoc QA build without the production update key. No installed upgrade or Google sign-in was exercised by the script.

Independent inspection confirmed tag `v0.1.1-beta.10`, build 12 and a valid strict deep signature. The main binary, updater and Share helper each contain arm64 and x86_64. The main executable SHA-256 was `03a3ceb6d9817ccd32d3794907c743a6b876a51b61460b835fc44320be6ea5b5`. All seven terminal resources matched the checkout. The packaged headless search and viewport tests passed, including 20 reattachments. Over 20 runs of eight sessions with 5,000 rows each, p95 was 46.9 ms to the first result and 3.6 ms for live updates.

The four generated source files for the native Files exercise matched their saved SHA-256 hashes. The local checker accepts an optional final argument of `SFTP` or `S3` to validate one service at a time.

## SFTP throughput and integrity

**20 GB rerun.** Using the baseline method below, all four workers were killed after 13,002,342,400 payload bytes. Discovery made no network requests. Each explicit resume transferred 6,997,657,600 new payload bytes in 835 ranges or parts with no gaps or duplicates. Independent hashes matched the reference, all three completed siblings retained their identities and timestamps, and both downloads retained quarantine. Journals retired, disposable SSH processes exited and the generated files and keys were removed.

| Direction | Baseline file traffic | Revised file traffic | Revised verification reads | Peak worker footprint |
| --- | ---: | ---: | ---: | ---: |
| Mac → SFTP | 73,002,342,400 B | 53,002,342,400 B | 33,002,342,400 B | 26.6 MiB |
| SFTP → Mac | 60,000,000,000 B | 53,002,342,400 B | 33,002,342,400 B | 29.7 MiB |
| Mac → S3 simulation | 20,000,000,000 B | 20,000,000,000 B | 0 B | 29.2 MiB |
| S3 simulation → Mac | 20,000,000,000 B | 20,000,000,000 B | 0 B | 47.1 MiB |

File traffic covers the large file in both attempts, including verification and excluding protocol overhead. The SFTP upload saved 27.4% and download saved 11.7%. Summed start and resume worker time fell from 907.73 to 608.08 seconds for upload and from 800.20 to 626.77 seconds for download. These runs overlapped other work, so timings include variable machine load. Peak footprint is sampled per worker.

The queue now sends up to 32 requests of 32 KiB per window on one SFTP session. A writer feeds the pipe while the reader drains replies. Request IDs determine placement, and a short read schedules just the missing range. A failed window invalidates the stream. The journal still advances in 8 MiB blocks.

For uploads, all writes and close must succeed before the block is acknowledged. The worker checks the remote prefix before appending and verifies the whole staged file against the local SHA-256 before rename. Downloads pin the source digest before the first write, compare the saved local and remote prefixes on resume, then use the remaining payload to finish the digest. The final local file is hashed again. The dashboard shows verification progress separately and hides the transfer speed and ETA while checking.

**Controlled delay.** Two builds used the same disposable SSH endpoint over pipes. A relay delayed server-to-client chunks by 15 ms, allowing subsequent chunks to queue in flight. Each trial wrote and read 4,194,317 bytes over an established session and compared every byte. Three trials per build gave these medians for block calls, including open and close.

| Operation | Serial | Pipelined |
| --- | ---: | ---: |
| Write | 2.864 s | 0.165 s |
| Read | 2.750 s | 0.231 s |

This measures latency sensitivity. It excludes authentication, whole-file checks and journal overhead. In a separate 8 MiB test, cancelling on the first response returned control from the read in 4.8 ms and from the write in 0.4 ms. Neither issued a second window. These local results do not predict internet throughput or native UI latency.

**Regression coverage.** `Tests/RecoverySmoke.swift` checks reordered and duplicate replies, short reads, invalid lengths, denied writes, cancellation between windows and damaged staging data. Same-size changes to either side of the download checkpoint with the original timestamp retained prevented publication. The 128 MiB fixture resumed at 80 MiB and transferred 48 MiB of new payload. Each SFTP direction used 218,103,808 verification bytes over both attempts. The tests also checked that verifying a prefix or staged upload left payload progress unchanged.

**Development build.** `bash test.sh` reported 150 PASS lines across 13 Swift suites and the renderer fixtures, with no skips or failures. The source audit passed for 152 files. The Apple silicon preview built with `bash build.sh --without-share` and no Firebase configuration. Strict deep signature verification passed. The packaged headless renderer passed search and 20 viewport cycles. With eight sessions of 5,000 rows over 20 runs, p95 was 46.5 ms to the first result and 4.0 ms for live updates. The universal build results above supersede this preview. Repeat native desktop checks on that build.

## Baseline after the memory fix, before SFTP pipelining

This follow-up used the transfer worker compiled from the development sources after the initial build 12 desktop checks. It exercised separate processes, a local authenticated OpenSSH SFTP subsystem over pipes, and a disk-backed simulation of signed S3 requests. The SSH fixture changed only the test configuration and logged successful block offsets. The S3 fixture used the test transport hook. The tests ran without production hosts, AWS credentials or a cloud bucket.

**Failure and fix.** With the original code the first SFTP upload process reached a physical footprint above 22 GiB while the file was still being staged. The test was stopped by making its disposable paths unavailable. A smaller 300,000,003-byte reproduction crossed the test supervisor’s 1.5 GiB limit during resume. Foundation buffers accumulated across repeated reads and writes within the same background task. The worker now drains an autorelease pool after each digest block, upload block and download window, including multipart reconciliation reads. The same small upload completed with a sampled resume peak of 553.1 MiB. The regression in `RecoverySmoke.swift` uses a weak reference to check that temporary objects drain between blocks and on cancellation.

**Method.** Generate a 20,000,000,000-byte payload and independently calculate SHA-256 while writing it. Each MiB repeats the digest of the UTF-8 text `Shurongo-large-v1` followed in the digest input by the block’s starting byte offset as an unsigned 64-bit big-endian integer. Truncate the last block to length. The reference SHA-256 was `1dcb0d69c3216d9c55446a7254b15ae3253dd1131ba726895783e3a628d97207`. Include two 12-byte files and an empty file in the same folder. Finish the three siblings first, then send SIGKILL to the disposable worker immediately after block 1,550. This is the first 8 MiB checkpoint at or beyond 13 decimal GB.

All four discovery processes reopened the journal at byte 13,002,342,400 with four finished entries including the folder. No SFTP subsystem started or S3 request ran during discovery. A separate explicit resume process then revalidated each transfer. The S3 upload listed the existing parts in pages of 1,000 and 550, then issued one completion for 2,385 parts. The download used five concurrent range lanes.

| Direction | Resumed payload | Verification reads across both runs | Peak sampled worker footprint |
| --- | ---: | ---: | ---: |
| Mac → SFTP | 6,997,657,600 B | 53,002,342,400 B | 558.7 MiB |
| SFTP → Mac | 6,997,657,600 B | 40,000,000,000 B | 556.1 MiB |
| Mac → S3 simulation | 6,997,657,600 B | 0 B | 29.3 MiB |
| S3 simulation → Mac | 6,997,657,600 B | 0 B | 47.7 MiB |

Each direction passed. The block logs covered exactly 835 remaining ranges or parts without gaps or duplicates. Independent Python hashes of the four outputs and the original matched. The three previously completed files retained their hashes, inodes, sizes and timestamps. Both downloads retained quarantine. The test checked the journal was empty and the SSH fixture processes exited. The temporary data and disposable keys were removed.

The traffic counts exclude metadata and transport overhead. In this baseline SFTP downloads read the full source once per attempt. SFTP uploads read back the transmitted blocks, the staged prefix on resume and the whole staged file before placement. This meant about 60 GB total file traffic for a download and 73 GB for an upload. S3 used part checksums and conditional ranges. No live AWS claim follows from this simulation. Footprint samples were taken at roughly 150 ms intervals per worker and can miss brief peaks.

After the fix, `bash test.sh` produced 147 PASS lines across the 13 Swift suites and renderer tests, with no failures or skips. The 152-file source audit passed. The normal build could not fetch the cleared croc archive because the runner could not resolve GitHub. The local Apple silicon preview built with `bash build.sh --without-share` without Firebase configuration. The strict deep signature check and packaged renderer fixtures passed. The universal rebuild was completed separately as recorded above. The earlier desktop and archive results below apply to the original candidate.

## Original build 12 results

| Check | Evidence |
| --- | --- |
| Fresh build 11 baseline | 131 PASS lines, 0 failures, 0 skips |
| Build 12 full suite | 146 PASS lines across 13 Swift executables and the renderer fixtures, 0 failures, 0 skips |
| Native development build | Apple silicon build and strict deep signature check passed |
| Isolated optimized build | Apple silicon and Intel slices checked in Shurongo, the updater and croc. Intel execution remains unverified |
| Source and archive audit | The 152-file allowlist and temporary universal ZIP passed the pattern checks. The ZIP had SHA-256 `fd3bdf9d345dd8d9147f540b92e5936ed335c50980a5d24c86b6993aca23332c` and was deleted after validation. These checks do not certify absence of secrets |
| Packaged renderer | Both Node fixtures passed with the app’s resources. Search preserved 4 → 6, pause, resume and selection. The viewport test passed 20 detach and activate cycles. Across 20 headless runs with eight sessions of 5,000 lines each, p95 was 47.9 ms to first match and 4.0 ms for live updates |
| Packaged app on the Mac | 2 of 2 visible launches passed. The unreadable batch was preserved |
| Native keyboard and reconnect | All 18 markers arrived once at the intended SSH endpoint in the native test window |
| Temporary Keychain and bundled relay | Three service records passed with cleanup status 0. Two simultaneous Share transfers passed |
| Beta 9.1 compatibility | Archived model round trip and isolated archive verification passed. Installed upgrade remains open |
| Follow-up authenticated SFTP | Nine public-key authenticated subsystem sessions over private pipes. Both directions and the mixed batch passed |

The suite counts refer to printed PASS lines. The four desktop checks and follow-up fixtures are separate from the 146 suite passes. Use the [guide](Guide.md#resume-a-transfer) for the recovery flow.

## Reproduction

Use a disposable home with isolated preferences and Application Support. Remove AWS environment settings, point both AWS profile paths at empty fixtures, unset the SSH agent and production signing configuration and do not run against saved accounts. The test code substitutes a local OpenSSH subsystem and an in-process S3 transport. Run the following from the development root.

~~~sh
bash test.sh
bash build.sh
codesign --verify --deep --strict build/Shurongo.app
python3 -B scripts/audit.py
BENCHMARK=1 node Tests/SessionSearch.js build/Shurongo.app/Contents/Resources/Terminal
node Tests/TerminalViewport.js build/Shurongo.app/Contents/Resources/Terminal
~~~

For the universal check, a private copy of the allowlisted sources was built with `bash build.sh --release`. After the moved-folder fix, the final universal rebuild reused the pinned croc binary from that build to conserve disk space. The private build script checked both Go slices and all 48 dependency pins again, then recompiled the app and updater for both architectures. Check each executable with `lipo <executable> -verify_arch arm64 x86_64` and check the entire bundle with `codesign --verify --deep --strict`. Audit a temporary archive using `python3 -B scripts/audit.py --zip <archive>`. These local bundles do not establish release signing, notarization, Homebrew installation or update installation.

## Original build 12 four-direction evidence

The recovery fixture generated 16 blocks of 8 MiB each. Block one contains byte 1 and block sixteen contains byte 16. The separately generated reference SHA-256 was `e91c8888d8843954fff1b6544cc48aceac006e08417f3377bd6463d65d7a4503`. Each file was 134,217,728 bytes. The worker stopped after checkpoint 83,886,080, released the journal and was recreated. No service request was made by journal discovery. Resume used a single range lane for deterministic boundaries.

| Direction | New payload after resume | Verification traffic over both runs | Evidence |
| --- | ---: | ---: | --- |
| Mac → SFTP | 50,331,648 B | 352,321,536 B | Local OpenSSH v3 over pipes. Staged upload, verified remote prefix, exclusive rename, independent final hash |
| SFTP → Mac | 50,331,648 B | 268,435,456 B | Same fixture. Remote source digest on both attempts, positioned reads, local SHA-256 and quarantine |
| Mac → S3 | 50,331,648 B | 0 extra file bytes | In-process fixture. Verified each uploaded block and checksum, listed saved parts, issued one completion |
| S3 → Mac | 50,331,648 B | 0 extra file bytes | Signed fixture requests. Six conditional ranges beginning at 80, 88, 96, 104, 112 and 120 MiB. Local output matched the reference |

These are file-body counts, excluding protocol overhead, request headers and metadata. A hard kill can lose accounting since the last durable receipt. An interrupted SFTP request may have reached the server without returning its acknowledgement. The SFTP data costs above are significant. Test real latency and bandwidth before claiming faster recovery. A local checksum of downloaded S3 bytes is not a trusted source digest. Multipart ETags are never interpreted as whole-object hashes.

## Follow-up process interruption tests

Twelve disposable child processes were terminated with SIGKILL. Each batch had a completed empty file and a 16,777,219-byte payload with a three-byte final block. The reference SHA-256 was `3bb2fa9c3621d8f3b024d2e70e614e01a87e1ac7b3f07a2f4093f1ac4f7d8453`. The test compared output bytes directly. Each trial ran in its own temporary directory with a fresh batch ID. SFTP used 12 authenticated subsystem starts over private pipes. S3 used a file-backed test transport with synthetic responses, separate from the 128 MiB fixture. Neither S3 test used AWS or an independent service.

| Direction | After 8 MiB | Immediately before placement | Immediately after placement |
| --- | --- | --- | --- |
| Mac → SFTP | Finished | Finished | Existing file verified |
| SFTP → Mac | Finished | Finished | Existing file verified |
| Mac → S3 | Finished | Review and explicit cleanup | Existing object verified |
| S3 → Mac | Finished | Finished | Existing file verified |

All 12 cases preserved the completed sibling’s identity and timestamps. Discovery made no new SSH logins or S3 calls. All 11 completed payloads matched the input and the six downloads retained quarantine. In the remaining case, termination occurred after recording the intent to complete a multipart upload but before sending the completion. The missing object prompted review after a single HEAD. The test then requested cleanup and verified that the staged parts were removed without publishing. No active journals or unexpected destination files remained. These private tests were separate from the main suite.

## Failure cases and fixes

- **Directory conflict after review.** A second writer created the destination folder before the queue ran. A failed create left the placement marker set. Retry initially failed to recover the missing child after the conflict was removed. The worker now lists the destination again and creates only an absent directory. The regression verified that an existing directory received no children, an unrelated file finished, and retry preserved that sibling.
- **Cleanup journal.** A top-level Boolean failed property-list encoding and prevented a pending cleanup from being recorded. A standalone encoder reproduced the failure. A keyed record now survives rediscovery. The test rejected ordinary resume during cleanup, removed the owned partial and preserved the source.
- **Moved parent during pause.** Review found a potential crash. When a nested destination was missing on resume, retry handling could dereference an unresolved folder. Both locations now start from the reviewed roots and the error path uses the fixed provider from the plan. A test moved the parent after 8 MiB, observed one failed item, no new requests and an intact checkpoint, then restored the parent and removed only the owned partial.
- **Final placement.** Two separate disposable child processes were killed by SIGKILL immediately before and after local rename during S3 fixture downloads. Reopening the journal neither repeated the GET nor replaced the already published file. Before placement, a conditional HEAD rechecked the object. The original 128 MiB mixed SFTP test used worker interruption. The smaller follow-up matrix above used process termination. Its completed zero-byte sibling retained its device, inode, size and change timestamp.
- **Uncertain remote completion.** With a lost multipart completion acknowledgement, conditional readback verified the object without a second completion. An incorrect part checksum prevented completion. The batch retained its upload ID for explicit abort.
- **Retries.** A fake wait function observed exactly 1, 2 and 4 seconds with jitter fixed at 1. Service delay guidance, the maximum wait, cancellation during backoff and immediate denial on HTTP 403 passed. A bounded ENOSPC fault at a checkpoint blocked publication. No real volume was filled.
- **Changed inputs.** Same-size local source changes, changed login identity, a changed custom endpoint, removed or changed SSH hosts, a changed destination, a damaged local prefix and a substituted parent link were rejected in fixtures. Changed SSH host keys, offline credential refresh and simultaneous writers on real storage remain live checks.
- **Queue privacy and ownership.** A second owner and a second journal lease were rejected. The manifest omitted synthetic access, secret, token, endpoint and authorization markers. The private job directory was checked for mode 0700. A corrupted manifest was moved aside and counted. The Activity and encrypted backup suites passed their separate redaction tests. No transfer notifications were added.
- **Folder review.** Model tests covered visible selection, Finder URL batches, hidden descendants, nested folders, empty folders, zero-byte files, links, Unicode and case collisions, cancellation before writing, Keep both, Skip existing, S3 pagination and directory markers. These tests do not exercise real Finder gestures.
- **Update verification.** The archived Beta 9.1 updater recognized Beta 10 in synthetic release and cask responses. A temporary copy of the universal app carried an ephemeral test public key and a fresh ad hoc signature. The older verifier accepted its signed ZIP and matching simulated cask, extracted the verified bytes, checked the bundle and both architectures, then rejected a one-byte alteration. No production signing key, real Homebrew operation or installation was involved.
- **Saved data.** The archived build 10 models encoded synthetic SSH, password-based SFTP and S3 connection records, a tunnel, a snippet and a pinned project. Build 12 decoded them and re-encoded byte-identical sorted JSON. Project references, identity ID, production environment and stacked split focus resolved correctly. The new queue opened empty. A full in-place upgrade with real application preferences and Keychain migration remains unverified.

## Native and service boundaries

The follow-up recovery run replaced the direct SFTP test transport in a private build with the system SSH client, a dedicated SSH endpoint over pipes and the system OpenSSH SFTP server. Both host and client keys were temporary. Strict host checking was enabled and the SSH agent was disabled. Nine authenticated subsystem starts were recorded. Both SFTP directions repeated the checkpoint, payload, verification byte totals and final digest above. The completed sibling retained its identity and timestamps. The fixture removed its temporary directory and keys. This exercises authentication and the transfer worker locally. It does not cover a deployed server, a physical network interruption or native Files interaction. The S3 leg still used the in-process fixture.

### Desktop rerun on the maintainer’s Mac

The maintainer supplied the output of `Check-Beta10.command` for build 12. Preflight verified the bundle signature, both architectures and the terminal resources used by the keyboard fixture. All four checks passed.

1. The packaged universal app opened a visible workspace on two consecutive launches in an isolated home. The damaged journal remained preserved in isolation.
2. The native keyboard harness recorded three markers on alpha and fifteen on beta. Each arrived once. Both split orientations, search jump, navigation, Escape, Find, expand and restore, project switching and cancelled pastes passed. Reconnect retained the split slot and sent no replay before the next marker. The keyboard harness used a test-specific SSH configuration. It did not exercise all Files interactions in the packaged app.
3. The disposable Keychain passed old and new query, update, lock, unlock and delete checks for S3, SFTP and Firebase. Temporary Keychain deletion returned 0.
4. Two concurrent transfers passed using the packaged Share helper and a loopback relay.

Earlier restricted runs aborted during macOS application registration, including the minimal SwiftUI control. WebKit could not start the keyboard check, temporary Keychain creation returned −50 and loopback binding returned EPERM. The desktop rerun resolves these four blockers for this build. The dashboard was also inspected offscreen in Clean and Midnight. Private logs, screenshots and harnesses stay outside the release manifest.

## Changes and outstanding gates

- `TransferJournal.swift`, `TransferWorker.swift`, `TransferS3.swift` and `TransferBoard.swift` implement the local queue, receipts, transport recovery and dashboard. `Transfers.swift`, `FolderTransfer.swift`, `Storage.swift`, `SFTP.swift` and `AWS.swift` connect the existing review and providers.
- `Session.swift`, `Project.swift`, `ProjectViews.swift`, `ProjectSwitcher.swift`, `HostEditor.swift`, `Controls.swift`, `Desktop.swift` and `WorkspaceCommands.swift` handle reconnect, state restoration, lifecycle and user guidance.
- `RecoverySmoke.swift`, `ProjectSmoke.swift`, `UpdateSmoke.swift`, `test.sh`, `build.sh`, the release manifest, security policy, guide and Beta 10 plan include the new coverage and limits.

The maintainer requested a public beta after the focused SFTP retest. The following scenarios remain unverified and are priorities for beta testing with disposable data.

1. Confirm a stopped or paused transfer cannot be claimed twice and a view change does not cause network activity. Check optional account sign-in with a disposable test account.
2. For both SFTP and S3, cover version changes, expired credentials, interrupted sleep or connectivity, remote cleanup, lost final acknowledgements and termination on both sides of every placement against independent services.
3. Check actual SSH working-directory restoration with fresh endpoints, including missing directories and changed trust. Confirm upstream renderer versions and compare deployed Firestore rules with the reviewed file. Perform the actual Beta 9.1 upgrade only with separately approved artifacts.

Uncertain folder creation, missing upload IDs, unsupported checksums and unverified staging ownership may require manual inspection. A guided restart for ambiguous remote state remains open. The queue does not migrate terminal input or share sessions. Bandwidth limiting and transfer notifications are deferred until the required recovery and native checks pass.
