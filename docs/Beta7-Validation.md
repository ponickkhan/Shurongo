# Beta 7 tunnel validation

**Build 7 · v0.1.0-beta.7 · 14 December 2026 · Apple silicon development build**

The isolated manager integration passed with a disposable SSH server and MySQL 8.0.46. The native window and menu harness passed. These isolated tests used no production services or credentials.

The maintainer confirmed that recovery worked after Mac sleep and network loss. No physical recovery times were reported. Stop during an outage, keyboard and VoiceOver review, and the packaged upgrade still need hands-on verification.

## Local evidence

Run `bash test.sh` on macOS. The suite reported 83 passes, including ten from `Tests/TunnelSmoke.swift`. The app built with `bash build.sh` and passed `codesign --verify --deep --strict build/Shurongo.app`. This is an ad hoc development build.

The process fixtures run short-lived shell children through the app’s PTY and SSH login signal. OpenSSH configuration was checked with `ssh -G` without a server connection. The packet tests use Unix socket pairs. The native UI rehearsal compiled the current SwiftUI and AppKit sources in test mode, with a local PTY process standing in for the SSH transport and isolated preferences. It exercised two NSWindows, a menu built by the app, actual Quit dialogs and termination, then launched a new harness process. The separate SSH integration below used a real server.

## Upgrade rehearsal

The tagged Beta 6 code wrote linked and standalone tunnel preferences with synthetic values. The rehearsal verified the Beta 6 archive signature against the update key embedded in that bundle. It swapped temporary Beta 6 and development Beta 7 app bundles with the updater’s filesystem operation and reversed the swap. Both bundles passed strict code signature verification before and after. Beta 7 loaded the disposable preferences, kept the original routes and ports, and preserved an unrelated preference through an edit. The new options were off. The updater correctly rejected the development build without a publisher key. Download, installation and relaunch of the final publisher-signed package still need a clean test installation.

## Live manager integration

The corrected Terminal run began at 02:11:20 on 14 December 2026 in Bangladesh. The first driver had omitted its second local port. The rebuilt driver checks the mode, argument count and all four port values. Its short invocation now returns a usage error.

The live run used the app’s manager and a private SSH endpoint restricted to one disposable database. The client read returned 42 through one listener on port 57680. Closing the simulated owner retained only the opted-in tunnel. The greeting check took 1 ms. Stopping MySQL left SSH connected and produced “No reply from the destination”. After the database restarted, the next greeting took 2 ms. No extra checks occurred during a four-second idle interval.

Interrupting the SSH server and restoring it produced a successful new SQL read on the same port in 2.01 seconds. Five failed retries took 70.65 seconds. Manual Retry restored access. Quitting the manager freed both ports, and the runner removed the container and its disposable storage. These timings describe one run.

The packet fixture suite separately verified that incomplete, nonprintable and unterminated plugin names are rejected. This conservative check may reject unusual third-party greetings.

| Case | Observed locally | Remaining check |
| --- | --- | --- |
| B7-01 | Beta 6 JSON with linked and inline hosts preserved IDs, routes and ports. New options defaulted off. | Repeat with the final update package on a disposable installation. |
| B7-02 | Create, edit, duplicate and remove preserved unrelated entries. Active edits, missing hosts and invalid ports were rejected. | Native Save, edit and Save copy passed with a distinct port. Repeat against a live listener. |
| B7-03 | Repeated starts produced one real SSH listener. A fresh SQL read succeeded through it. | Two windows and a menu shared one PTY process. Palette search and Return started a fixture. Test ⌘K end to end. |
| B7-04 | The default listener closed and a new read succeeded on the opted-in listener after the manager received the owner-close event. | Native close and reopen passed with fixtures. Repeat with a terminal-attached forward. |
| B7-05 | The original port recovered in 2.01 s after SSH interruption. Disabling retries prevented recovery. Healthy injected wakes left the child alone. The maintainer confirmed recovery after sleep and network loss on a physical Mac. | Passed. |
| B7-06 | Stop during backoff survived two injected wakes. An occupied port and changed identity required attention. Five attempts exhausted in 70.65 s and manual Retry restored SQL reads. | Menu Stop during simulated loss survived two wakes. Repeat during a physical interruption. |
| B7-07 | Passed key login, unknown and changed host checks, password and MFA rejection. Each deliberate foreground challenge was submitted once. | Native password and MFA fields accepted Return after explicit focus. Cancel dismissed a trust prompt. Verify keyboard focus without assistance. |
| B7-08 | Valid greetings, independent database shutdown and restart, idle behavior and SSH continuity passed. Packet fixtures covered partial, malformed, silent and closed responses. | The native Check button displayed a fixture result and timestamp. Verify both with VoiceOver. |
| B7-09 | Manager quit freed both real ports. The AppKit harness blocked an update and retained SSH on Quit cancellation after unmounting the last workspace. | The native harness also passed Quit cancellation, confirmed Quit during pending recovery and a fresh process with no automatic starts. Repeat with the packaged app. |
| B7-10 | Existing SFTP, terminal, transfer, Activity, backup, updater and appearance tests passed. Light, dark and compact previews were inspected. | Complete keyboard-only and VoiceOver walkthroughs and a clean-Mac update. |

## Release rehearsal procedure

Use a disposable remote SSH host reached over Wi-Fi, with a test MySQL database. Localhost alone cannot exercise a Wi-Fi outage. Avoid interrupting real transfers, remote work or other users.

1. Choose **Manual destination check → MySQL**, **Keep running after window closes**, **Reconnect after network loss** and **Pin to menu bar**. Start with ⌘K. Record the Mac port. Run a fresh `SELECT 42` in your database client through the local address. Repeat with the workspace closed.
2. Disconnect Wi-Fi until the tunnel enters recovery, then reconnect. Open a new database client connection on the same port and repeat the query. Record the recovery time. Repeat after putting the Mac to sleep and waking it. Existing database sessions may need to reconnect.
3. Disconnect again. During recovery choose **Stop** in the menu bar. Restore Wi-Fi and sleep and wake twice. The tunnel must stay stopped and the port must stay free.
4. In a disposable account use Tab and Return to navigate prompts. With VoiceOver on, confirm that the SSH state, MySQL result, time and Stop control are individually understandable. Test Quit, relaunch and the final update from Beta 6 with disposable saved settings.

Block release for duplicate listeners, restarts after Stop, automatic port changes or false database success. Record the live observations separately. The sample MySQL response in the product tour is illustrative.

For usability review, invite five regular database tunnel users to try this flow. Record how many keep a tunnel running, distinguish SSH loss from a database timeout and stop from the menu without coaching. The proposed target is four of five on each task. No user study has been conducted.
