# Agents in the Shurongo workspace

Open a saved project and choose **Agents** from the sidebar, Overview or Command-K. The Beta 11 preview uses a separate app identifier. It opens **North · disposable lab** on first launch and leaves the installed app alone. Runs use your signed-in Claude Code or Codex CLI and may incur usage.

## Try two operations

1. Select **Claude Code** or **Codex**. New projects default to **Ask** for each source and agent. Changes save immediately on this Mac. Filtered results may go to the agent’s provider.
2. Set **Worker health** to **Allow**, **Sync error log** to **Ask** and **Job history** to **Block**.
3. Run **Check worker health**. It reads app and worker status without a prompt. This operation cannot read logs or job history even when the project allows them.
4. For **Investigate nightly sync**, choose **Run allowed only** to use only health. Choose **Ask for 1 more…** to include the log. **Allow once** applies only to this new run. **Deny** cancels the request before any read. Neither decision changes the rules. Blocked sources stay out of the available tools.
5. Use **Revoke access** from any tab to stop further access. Change rules between runs, or select **Reset to Ask** for the current project and agent.
6. Open **Run history** for a summary of recent operations. Expand a new run to see its audit trail. Older summaries remain available without fabricated audit details.

## Activity log and audit

**Agents → Audit trail** opens Activity log for the project. **View run in Activity log** narrows it to one run. Remove a filter to broaden the timeline or select **Agents** inside Activity log for all projects. Search by agent, operation, action, source, project ID or run ID. Expand an event for details. Export saves the visible selection as JSON, so check filters before sharing. Unfiltered general activity can contain server and bucket names.

A permission change records the previous and new rules. Operation events include a run ID, project UUID, local macOS UID, selected agent, rules and verified process ID when available. Events distinguish policy exclusions, requests for approval, decisions, local reads, Olonghon authorization and closure. A local read followed by revocation can produce zero authorized bytes. Authorization cannot prove the provider received the response. Previously delivered data cannot be recalled. Only a session with a recorded end has confirmed closure. An interrupted app may leave the last run incomplete.

Agent events exclude raw rows, model answers, credentials, paths and project names. The latest answer is transient. Run history keeps up to 100 summaries in local preferences. The separate local agent journal under ~/Library/Application Support/ShurongoWorkspace/AgentAudit/ has no automatic expiry. Unlike general activity in the preview, it persists across restarts. Pausing or clearing general activity does not affect the journal. The test build uses a separate temporary output directory.

Records are linked by SHA-256 digests with a separate local checkpoint. The preview checks the journal at startup and pauses runs on an integrity or storage error. Preserve the files and investigate the discrepancy before restoring a known-good copy. Anyone who controls the Mac account can replace both the journal and its checkpoint. This is local evidence, without independent remote attestation. The UID identifies a local account and the signed CLI identifies a process. Neither establishes the person behind a cloud account.

## Limits

Each operation is read only. The budget is one read and 1 KiB of filtered rows per included source, with a five-minute ceiling. Only one operation can run across windows. Switching projects, closing a project, locking or sleeping the Mac ends access. Access can expand only through a new run. The agent cannot change the rules through its tools. Both operations stay on the same disposable local SSH fixture, including when opened from another project. No saved connections, production resources, writes or mobile approvals are enabled.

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

The test build ran 14 cases across Claude Code and Codex on disposable SSH infrastructure. Each agent exercised a health-only operation even when all sources were allowed, a silent restricted investigation, an approved expansion, a denied expansion, a fully blocked request, live revocation and a complete three-source investigation. A second process reopened the same journal and checked per-run reads, authorization counts, bytes, prompts, search and JSON export. An isolated journal test detected an edited event and a truncated tail. The test also checks all 27 rule combinations, project and client isolation, invalid settings and SSH restrictions.
