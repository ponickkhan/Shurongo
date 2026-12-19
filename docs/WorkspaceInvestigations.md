# Project investigations

The Beta 11 preview has an **Investigations** page in each saved project. Overview shows a shortcut and the last outcome. You can also open **AI investigations** from Command-K. The preview uses its own app identifier and opens **North · disposable lab** on first launch. It leaves the installed app alone. The signed-in Claude Code or Codex CLI uses your account and may incur usage.

## Try a quiet investigation

1. Open **Investigations** and choose **Claude Code** or **Codex**. New projects start with every source set to **Ask** for each agent.
2. Set **Worker health** to **Allow**, **Sync error log** to **Ask** and **Job history** to **Block**. Changes save immediately on this Mac for this project and agent. Filtered results may go to the agent's AI provider.
3. Choose **Run allowed only**. The agent can read worker health once without a prompt. The other two tools are unavailable in this run.
4. Choose **Ask for 1 more…**. The request names the sync error log and shows that worker health already has permission. **Allow once** includes those two sources for a new investigation. **Deny** cancels that run before any read. Neither choice changes the saved rules.
5. Switch agents to set independent rules. **Reset to Ask** affects the selected agent in this project. If every source is blocked, the investigation cannot start. When all available sources are allowed, **Investigate** runs without a dialog.
6. Use **Revoke access** in the window's live status bar to stop further access. The bar stays visible while scrolling or switching tabs. Stop the current run before changing its rules.
7. Open **History** and expand a session. A local read counts work done by the SSH service. An authorized result counts what Olonghon allowed through. Revocation between those steps can leave one read and zero authorized results. Data already delivered cannot be recalled.

## Limits

Access is read only, with one read per included source, 1 KiB of filtered rows per source and a five-minute ceiling. This is a fixed nightly sync investigation on disposable local SSH infrastructure. The project UUID scopes preferences, history and grants. Even from another project the preview never uses its saved connections. No tool accepts commands, paths, arbitrary SQL or target selection. Requests for extra sources are grouped at launch. An agent cannot widen its own session.

Only one investigation can run across windows. Switching projects, closing the project or quitting ends access. Lock and sleep notifications also trigger cancellation. Each run verifies the native CLI and starts a fresh helper. The latest answer is transient. Local preferences hold the last 100 outcomes across projects, including timestamps, project IDs, client names, requested and prompted sources, reads, authorized counts, bytes and audit closure. History cannot restore access.

The local Mac user can edit preferences. These are personal lab settings, unsuitable as centrally enforced production policy. The preview verifies a local executable and user, without verifying cloud account ownership. Abrupt termination can interrupt cleanup. Real connections, mobile approvals, distribution signing, Intel hardware and live lock/sleep verification remain outside this preview.

## Build and verify

Set `OLONGHON_SOURCE` to an Olonghon checkout at `b963a9d` or a compatible revision with the `shurongo-scoped` helper. Use macOS 14 or later, Apple command line tools, Go 1.27.5 and signed native clients. The preview looks in the user-local bin directory and normal Homebrew locations.

```sh
open "$(./scripts/workspace-build.sh)"
# A separate test bundle runs both real clients and presses native controls.
./scripts/workspace-test.sh
```

For a check without model calls, build with `./scripts/workspace-build.sh test` and run the resulting bundle's `Contents/MacOS/Shurongo --workspace-ui OUTPUT_DIRECTORY` with an existing private output directory. Only the separate test bundle includes automated approval.

The host verifies the CLI signature, process, relay and local user before granting access. A one-use Unix socket accepts the bundled relay under that CLI. The agent sees only MCP. A separate private channel passes the selected capabilities, project and disposable connection fingerprint to the helper. The helper registers only approved sources and scales the budget accordingly. The host independently checks the binding and refuses unapproved or repeated reads.

## Local verification

The test matrix exercised six paths each for Claude Code and Codex. A silent health check authorized one result (54 bytes). Accepting one additional source authorized health and the log (139 bytes). A fully allowed run authorized three results (201 bytes) without prompts. Denied and all-blocked requests made no reads. Live revocation after the first local read authorized zero bytes. All 12 outcomes were recovered from history. The test also checked all 27 rule combinations with and without Ask, project and client isolation, invalid settings and disposable SSH restrictions.
