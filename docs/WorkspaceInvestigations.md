# Investigations in Project Overview

This Beta 11 preview runs Shurongo’s usual windows, sidebar and Project Overview under a separate app identifier. It opens **North · disposable lab** on first launch. Nothing is installed over the normal app. The signed-in Claude Code or Codex CLI uses your account and may incur usage. The preview does not publish releases, run automatic updates or include the Share helper.

## Try it

1. Open the preview. In Overview, choose **Claude Code** or **Codex** under **AI investigation**, then click **Investigate**. The preview remembers your agent selection. Changing it alone starts nothing.
2. Review the verified local client, the three permitted reads and the limits. Choose **Deny** or **Allow once**. No saved SSH host or saved project contents go to the model. Even when started from a different project, the investigation uses only the disposable North service. The project UUID scopes the grant and history locally.
3. During an investigation, the status shows the client, read-only access, reads used and time remaining. Choose **Revoke access** to close the grant. The bar stays at the top of the window while you scroll or switch tabs. Before approval, **Cancel** stops client verification. Switching projects, closing the project or quitting ends access. Lock and sleep notifications also trigger cancellation.
4. Open **History** and expand a session to review its sources. An SSH read counts work at the service. Authorized results count what Olonghon released. They can differ when access ends during a read. Previously delivered data cannot be recalled.

The client can make three reads with a combined 3 KiB filtered row budget within five minutes. The prompt is fixed to the nightly sync incident. No tool accepts commands, paths, arbitrary SQL or target selection. The app allows one investigation at a time across windows. The latest answer is transient. The last 100 outcomes across projects are kept in the preview's local preferences with timestamps, project IDs, client names, fixed operation names, counts, bytes and audit closure status. Reopening history never restores a grant. **Run again** requests fresh approval.

## Build and verify

Set `OLONGHON_SOURCE` to an Olonghon checkout at `ee6b6f2` or a compatible revision. Use macOS 14 or later, Apple command line tools, Go 1.27.5 and the signed native clients. The preview looks in the user-local bin directory and normal Homebrew locations.

```sh
open "$(./scripts/workspace-build.sh)"
# Separate test bundle. Exercises both real clients and automatically presses native controls.
./scripts/workspace-test.sh
```

The UI test checks completion, live revocation during the first read, denial and persisted history. It also runs the independent SSH controls. Inspect the printed test folder for screenshots and session records. The human build contains no automatic approval timer.

## Boundary

The workspace verifies the selected CLI before launch and checks the running code identity, process and user. A one-use Unix socket in a new private directory accepts the bundled relay under that CLI. The relay copies only MCP messages. The workspace owns the separate privileged helper channel, opens its own temporary SSH service and checks the client around each read. Revocation closes that private channel and blocks later replies. The operator decision and control channel are outside the agent tool surface.

The host verifies a local executable and user account. Cloud account ownership remains unverified. The local history can be edited by the macOS user. Abrupt termination can interrupt cleanup. Access to real connections, distribution signing, physical Intel testing and live lock/sleep verification remain outside this preview.

## Local verification

The six workspace cases passed on Apple silicon with signed Claude Code and Codex CLI processes. Each approved investigation produced three matching SSH reads and 201 authorized bytes. For each live revocation, the native button fired after one SSH read and before delivery. The helper authorized zero bytes and the service performed no further reads. Neither denial issued a grant. The history sheet opened and all six session records were read back from preferences. Separate SSH restrictions and cleanup checks passed, as did 53 existing project and recovery checks.
