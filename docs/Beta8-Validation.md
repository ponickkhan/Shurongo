# Beta 8 search validation

**Local candidate, build 8 · 14 December 2026 · arm64 · MacBookPro18,3 · M1 Pro · 16 GB · macOS 26.6.2**

**Recommendation — keep the universal candidate in local testing pending the remaining checks.** The original candidate crashed, routed input to the wrong session and lost terminal history. All three regressions passed isolated native walkthroughs in the corrected builds below. The original build is retained for comparison.

## Universal package and directory retest · 14 December 2026

The universal executable has arm64 UUID `58A433FF-71FC-3DDD-9677-BE80F0A8A1AC` and Intel UUID `30AB43E6-EB37-3EAC-B3BD-FC2DFEC5DB0A`. This supersedes the 15:13 local candidate. The bundle is ad hoc signed. No installed app or public release was changed.

- The release build ran the full suite with 94 PASS lines. Both architectures were checked in the extracted app, updater and sharing helper. Strict signature verification, ZIP contents and checksum, DMG verification, and the source and staged-content audits passed. An isolated Homebrew 7.0.21 tap passed install dry-run, audit and style.
- Packaged renderer tests passed, including 20 detach and reactivate cycles. In 20 headless runs over eight 5,000-row buffers, p95 was 47.1 ms to the first result and 3.6 ms for live updates. These are renderer timings only.
- A separate signed UI fixture used a distinct bundle ID, isolated preferences, sample key metadata and a restricted SSH transport. Under Recently used, Charlie moved first on successful login, then Alpha displaced it on the next login. A drag between grid cards changed the sort to Manual. A list drag moved the first entry to the end. Both sessions remained connected until explicitly disconnected. Both endpoints logged child reaping and logout. The disposable keys and transport were removed.
- Tunnel and Keychain moves worked in list and grid. Order and view survived navigating away and back. A pinned tunnel with a long destination, keep-running and reconnect flags matched its neighbors’ height. The automated tunnel test confirmed that automatic recovery did not count as a second use.
- In Files, one selection survived switching the right pane to grid while the left stayed in list. Selecting another file, pressing ⌘A and returning to list preserved the two selected files and excluded the folder. Activity showed events in grid. The Share layout control switched with an empty queue.
- The staged Pages build passed WebKit checks for both themes at 320, 390, 760, 1100 and 1440 pixels, screenshot zoom, all seven gallery options, the Follow panel, tour links and the static install fallback. A deliberately invisible hero failed the pixel check. Both H.264 files were probed locally. No live deployment was attempted.
- The sandbox denied binding the disposable loopback relay. The publisher still requires that test before uploading. Verify a live Share grid, cross-pane file drags, stock network SSH, clean upgrade, accessibility and device performance before recommending wider distribution. The earlier full Studio and split SSH walkthroughs used separate signed fixtures. They were not rerun on the exact distribution ZIP.

The directory changes cover `Sources/Desktop.swift`, `Design.swift`, `HostDirectory.swift`, `Keychain.swift`, `Tunnels.swift`, `TunnelManager.swift`, `Session.swift`, `Browser.swift`, `Vault.swift`, `CommandPalette.swift`, `NewTab.swift`, `FileTable.swift`, `Files.swift`, `ShareView.swift` and `ActivityView.swift`. Regression coverage is in `Tests/Smoke.swift`, `Tests/TunnelSmoke.swift` and `Tests/SitePreview.swift`.

## Follow-up · 14 December 2026, 15:13 Dhaka

The 14:50:01 disconnect report matched the **original** UUID below and the same semaphore trap. The later local build is `build/beta8/current/Shurongo.app` (UUID `B8621693-4370-4E2A-B65B-B328EAB4217E`). It retains the reader fix. Quit any earlier copy before opening this one. Its strict signature and the source audit passed. The full suite now reports 92 PASS lines including connection ordering.

In the corresponding isolated SSH fixture build, Cancel stopped a pending handshake. Disconnect stopped continuous output, Reconnect opened a fresh session and a second Disconnect stopped that session. Both endpoints logged reaping and logout. The peer replied to the next ping. No new Shurongo crash report appeared. This used private pipes and the test-only SSH configuration described below.

Dragging saved connections by name worked in List and Cards with no permanent drag icon. A move from Name sorting switched to Manual. The order persisted after relaunch. Changes are in `Sources/Desktop.swift`, `Sources/HostDirectory.swift` and `Tests/Smoke.swift`.

## Blocker investigation · 14 December 2026

The original executable UUID was `6D9B04A2-A4B3-48A4-BD83-63DF00E730A1`, SHA-256 `96fbbea1d886ce40002a70982e5ba8275c5943bc1a5ad892300504cbfcbe1275`. The fixture SHA-256 was `fb4732d2eb99d6386012a4ae2cd062d81321e22af3a60b980c8c6059d37ec5e3`.

### Window teardown

The two reported crashes (122543 and 123521) and the additional 124240 report share `EXC_BREAKPOINT`, `_dispatch_semaphore_dispose` and `Shell.start` at offset 5679932. A reduced subprocess using the previous reader filled all eight slots, stopped the child, then released a slot as the reader waited. It reproduced the same trap. A successful wait could observe shutdown and skip delivery, losing its signal.

In `Sources/Shell.swift` each successful wait now owns one credit. Teardown, callback disposal and explicit acknowledgement all release it exactly once. Timeout acquires nothing. The serial reader still dispatches batches in order and checks for shutdown while blocked. `Tests/PTYLifecycle.swift` closes 12 AppKit windows while the readers are saturated. It exercises delayed, discarded and repeated acknowledgements, keeps an interactive peer responding and checks 5,000 ordered lines. It runs in a separate process with a timeout.

### Split input

The original end-to-end test recorded worker → API → API for three inputs intended for the worker. The previous controller also failed the two-pane AppKit recipient assertion. Delayed DOM focus notifications and first-pane activation during remount could replace the pane chosen by a jump. The field editor temporarily owns the window responder, so it cannot itself identify the previous terminal on dismissal.

`Sources/SessionSearch.swift` captures the responder and session UUID before editing, records a jump synchronously, and rejects stale or hidden focus requests. `Sources/SearchPanel.swift` waits for an attached field editor. `Sources/Session.swift` honors the selected pane on mount and renderer readiness, supersedes queued focus on a click and guards key delivery during transitions. `Tests/SearchWorkspaceSmoke.swift` routes key events through the actual AppKit first responder to test views in both orientations. It checks six worker keystrokes, a competing click and a removed destination.

### History loss

The supplied diagnostic reproduced loss on **3/3** runs with the original packaged xterm and Studio zsh. At 125×34 → 2×1 → 80×33 → 77×34 both worker lines disappeared. All normal-size and withheld-redraw controls retained both lines. The diagnostic forces this resize directly, so replaying it cannot test prevention.

The fit add-on clamps an unmeasured screen to 2×1. Fitting during reattachment could mutate xterm and then trigger a destructive prompt redraw on the PTY. `Terminal/session.js` now measures the attached, visible screen on an animation frame and validates the proposed grid before resizing either side. `Sources/Session.swift` signals attachment changes, rejects invalid grids and deduplicates PTY updates. `Tests/TerminalViewport.js` drives the production bridge with controlled layout events and real xterm. Twenty detach/activate cycles preserved the worker lines, accepted an 18×4 pane and honored a real clear. Search eviction and expiry are still enabled.

`test.sh` runs the new regressions. `scripts/release-files.txt` includes them in the audited source set.

## Three-terminal walkthrough

Use three fresh **Studio** tabs in the same window with the source directory as their working directory. Run one command per tab, in order. Repeat this test in the candidate app with three disposable SSH logins that each have a copy of the fixture. Use a fresh set of tabs for every run to avoid matching previous output.

```sh
sh Tests/FollowFixture.sh api-01
```

```sh
sh Tests/FollowFixture.sh worker-01
```

```sh
sh Tests/FollowFixture.sh worker-02 30
```

1. Return to the first tab. Select `job-8472` and press **⇧⌘L** before the delay ends. Expect four matches in two sessions and counts of 2, 2 and 0. The last argument changes the delay in seconds.
2. Choose the timeout. Check that the second pane selects the ID and shows the surrounding retry message. Wait there. Expect six matches in three sessions and counts of 2, 2 and 2. The view must stay on the timeout until you open the success result.
3. Repeat in fresh tabs. Pause before the retry. Expect four matches until Resume, then six exactly once. Close the panel and check all shells still accept input.
4. Repeat with the second terminal in a rotated split, another window printing the same ID and two tabs with identical titles. Use **⇧⌘F**, arrows and Return. Check the layout, selection and focus. Verify that no navigation keystrokes reach the shell. Check that **⌘F** still searches a single pane and the editor.

## Signed-app retest · 14 December 2026

The UI tests used SwiftUI windows, the bundled WKWebView renderer, PTYs and interactive zsh. The test copies used distinct bundle identifiers, an isolated home, no saved connections and no SSH agent. The source build and both UI copies passed deep, strict signature verification. Re-signing changes the executable hash.

| Build | Executable UUID | SHA-256 |
| --- | --- | --- |
| Isolated arm64 source build | `13D01B68-B863-4DB3-B0DB-003C24BEE52A` | `053df21dd33181ef6d2c1e1cc096d70ca78cca7eee2eb4751a69966649eaf479` |
| QA4, same code with isolated launch metadata | `13D01B68-B863-4DB3-B0DB-003C24BEE52A` | `e43afc94f0b1192c1b84d806cf09bf2415c8297ecb5d7d58b80ecad468e66ac0` |
| QA5, Quick SSH with test-only configuration | `9DEC8537-17F5-4A70-AF02-EFBADC524971` | `f0f6d69f0fb82dded4e13ae38380c7b565f2ef241c90baa2fc81a434471f6887` |

Loopback binding was denied. System OpenSSH used private pipes, disposable keys, a pinned host key and independent authenticated channels. Each test endpoint ran the fixture in its own Studio-profile zsh PTY. It logged sizes, accepted only a deliberate `p` for a role-specific reply, and flagged any other input byte. QA5 used the native Quick SSH field, login marker and session path. Its temporary source copy changed only `Host.arguments()` to restrict destinations to fixture aliases and force the test SSH config with strict checking. That change is absent from the source build. Earlier QA2 also ran OpenSSH directly inside Studio with an explicit test config.

| Walkthrough | Observed result |
| --- | --- |
| Live Follow, QA4 and QA5 | Per-pane Find selected `job-8472`. ⇧⌘L showed 2/2/0, then 2/2/2 with “2 new matches”. The selected timeout stayed on worker 1 until clicking “Invoice sent” opened worker 2. Studio showed the selected ID and adjacent retry text. |
| Pause, QA4 and QA5 | In fresh windows, four results remained after the 30-second delay. Studio started the delay at 14:21:35 and still showed four at 14:22:07. Quick SSH started at 14:26:52 and still showed four at 14:27:27 (Dhaka time). One Resume produced exactly six distinct rows in each case. Four Down presses and Return selected the timeout without losing lines. |
| Retention | Six tab selections per run, across four live and paused runs, kept six results. Closing and reopening search fetched all six from the terminals. No expiry warning. QA5 recorded 78 grids, with minima of 43 columns and 11 rows. No 2×1 resize occurred. |
| Focus | Studio printed both post-Escape markers in tab 2. Quick SSH recorded worker 1 after Return and again after Escape in both orientations. A click in the top pane followed by search and Escape reached the API. The same sequence in the lower pane reached worker 1. Rotation with search open and the panel close button also preserved worker 1. All 17 deliberate QA5 pings reached their expected endpoints. Zero unexpected bytes, including navigation keys. |
| Scope and Find | Three identically titled Studio tabs had separate labels. Another window with the same ID stayed independent. Uppercase matched six with case off and zero with it on. A missing query returned zero. Quick SSH worker-only, all, excluding worker 1, and all produced 2 → 6 → 4 → 6. ⌘F found API text and rejected worker-only text in the API pane. Editor ⌘F selected the ID once in a discarded scratch draft. |
| Teardown | Both final UI copies closed a rotated window with two continuously writing SSH sessions. The other workspace remained interactive. All three local shells printed unique markers and all three SSH roles replied. Closing the second Quick SSH walkthrough left the first worker responsive with all six results. No hang, new crash report during the UI runs or remaining QA instance. |

Across the app runs, endpoint logs matched 15 logins to 15 child reaps and 15 logouts (5 in QA2, 2 in QA4 and 8 in QA5), with no unexpected bytes. The count excludes command-line fixture setup. No open files remained under the disposable home in `lsof`. The sandbox denied a full `ps` listing. Generated keys, SSH configuration and the fixture executable were removed. An earlier direct launch from a sandboxed shell aborted at AppKit registration before any window opened (125501 report). The signed UI runs launched through macOS. The original candidate retained its initial SHA-256.

## Automated evidence

Run these commands from a separate source copy with Xcode Command Line Tools, Node.js and the app’s normal build dependencies available.

```sh
bash test.sh
bash build.sh
codesign --verify --deep --strict build/Shurongo.app
BENCHMARK=1 node Tests/SessionSearch.js build/Shurongo.app/Contents/Resources/Terminal
node Tests/TerminalViewport.js build/Shurongo.app/Contents/Resources/Terminal
python3 scripts/audit.py
```

The full test script exited successfully with 91 PASS lines. The arm64 build, strict signature checks, packaged renderer tests and 124-file source allowlist and pattern scan passed. The renderer benchmark ran twice, with p95 first/live results of 87.0/3.8 ms during the build checks and 55.9/3.7 ms on repeat. These timings exclude SwiftUI and WKWebView overhead.

| Check | Evidence from build 8 | Remaining verification |
| --- | --- | --- |
| B8-01 · Upgrade | Existing host, tunnel option and theme migration fixtures passed. Search starts empty in the controller test. No settings schema change. | Rehearse a Beta 7 upgrade on a disposable Mac profile with snippets and scrollback settings. |
| B8-02 · Scope | Window isolation, duplicate labels, host and session filters, case, no-match and local Find passed in the app. | Repeat with multiple connections to the same saved host. |
| B8-03 · SSH | Studio and native Quick SSH with the private transport passed as detailed above. | Verify the unchanged host configuration path, saved-host login and network reconnect with disposable credentials. |
| B8-04 · Jump | Mouse and keyboard jumps and both split orientations passed, with endpoint confirmation. | Exercise identical full lines from multiple hosts. |
| B8-05 · Rendering | Automated checks passed for a split write, wrapped ID, ANSI, Bangla, emoji, wide and combining characters, repeated IDs, progress replacement, alternate screen and clear. The offscreen harness rendered two blue underlined occurrences and one amber match. | Verify copy and paste in both terminal palettes on device. |
| B8-06 · Cancellation | Renderer and controller fixtures passed for edits during a 50,000-row scan, eviction, reset, closed source, replacement UUID, old generation and panel dismissal. | Verify real reconnect and renderer failure in app. |
| B8-07 · Privacy | The search controller has no storage or Activity sink. The test renderer accepts only selection and search messages. No user data was used. | Follow a synthetic marker, quit, relaunch and inspect app settings, Activity export, backups and diagnostics. Check login and command counts. |
| B8-08 · Load | Headless packaged scripts, 8 buffers × 5,000 rows, first matching line near the end, 20 runs. Nearest-rank p95 was 55.9 ms to the first result and 3.7 ms from the write callback to a live result. The 500-row cap and 240-unit excerpt checks passed. | Measure through WKWebView and SwiftUI on the candidate. Targets are 300 ms and 250 ms respectively. Exercise typing and 50,000-row scrollback separately. |
| B8-09 · Accessibility | Rendered the native panel offscreen at 1,180 × 670 in dark mode and 780 × 535 in light mode using sample sessions. Moved the new-match control into the footer to leave results unobstructed. | Complete keyboard-only and VoiceOver runs, including scope, progress, Escape and focus restoration. |
| B8-10 · Optional | Deferred regex, presets, host labels and multiline paste confirmation. | Require a bounded matcher and coverage for all paste routes before enabling these options. |
| B8-11 · Packaging | Universal package, ad hoc signature, source scan and source allowlist passed. Offline regression suites covered shell, transfers, SFTP, S3, tunnels, backups and updates. | Verify live file sharing, cross-pane file drags, packaged Quit and upgrade. |

Keep the [Beta 7 tunnel checks](Beta7-Validation.md) separate. Sleep and network recovery were previously confirmed by the maintainer. Stop during a physical outage, keyboard behavior, VoiceOver, packaged Quit and upgrade remain open.

For a later usability study, ask five developers to identify the timeout worker, retry worker and final outcome. Compare with per-tab Find. Target four unassisted correct answers in under a minute. This study has not run.
