# Agents in the Shurongo workspace

Open a saved project and choose **Agents** from the sidebar, Overview or Command-K. The Beta 11 preview uses a separate app identifier. It opens **North · disposable lab** on first launch and leaves the installed app alone. Choose **Use Claude Code** or **Use Codex** the first time you open Agents. One signed-in client is enough. Runs may incur usage.

For automatic MCP discovery and linking a folder to your usual Claude Code or Codex CLI chat, see [Project tools](ProjectTools.md). Select **Worker lab** in the North preview for the earlier SSH examples below.

## MCP settings

Open **Agents** and click the **MCP** indicator at the top right. You can also use **Shurongo → Project MCP Settings…** or search for **MCP settings** with ⌘K in a saved project.

- Each switch applies to one client in this project on this Mac. New projects start with no agents selected. To configure a second client, choose **Add agent…**. Turning a switch on never starts the client or changes the project’s Allow, Ask and Block rules.
- **Check installation** checks for the local executable and verifies its signature without launching it. It cannot check the provider login. Sign in separately through the client.
- **Idle** means there is no active in-app run. Use the client switch to disable linked chats. **Connecting** covers startup and verification. **Awaiting approval** means access is still pending. **Active** means Olonghon has opened access for this run. The access strip stays visible when you change tabs.
- **Revoke access** stops the current run. Turning the client **Off** also prevents future launches. A restart already dispatched cannot be recalled. Turning a client back on requires a new run. Activity log records changes and interrupted runs.

## Ask a question in Worker lab

Open **Agents → Worker lab** and type a question. Click the arrow or press ⌘Return. Each send starts a fresh read-only session in the local lab. The agent chooses which available tools to call and in what order.

- Set **Worker health** to **Allow** and leave the other tools on **Ask**. Try “Is the worker online? Check health only.” A health read runs silently.
- Set **Job history** to **Allow**. Ask “What error is in the sync log and what happened to that job?” Only the log needs your approval. Declining stops further reads. The audit still shows any earlier reads.
- Set the log to **Block** to remove that tool from the session. Blocking all three reads prevents launch. Restart access never appears in a question, even when allowed in the project. Use the dedicated shortcut to change worker state.

Each tool can be used once, up to 1 KiB per read, within five minutes. Olonghon opens and revokes a separate grant for each read. The app checks the lab records, grant receipts and evidence identifiers before displaying a completed answer. The agent's interpretation can still be wrong. The last question and response are shown in memory. Shurongo keeps them out of run history and Activity log. The selected provider receives your question and filtered results. Omit secrets.

The lab supports app and worker health, the latest sync error and failed job history. New questions about those sources need no new workflow. Additional resources need registered tools with their own permissions and data limits. These rules cover the Shurongo session only.

## Try the shortcuts

1. If you added two agents, select the tab for the agent you want to use. The permissions on the right and the three most recent runs on the left follow that selection. New projects default to **Ask** for each source and agent. Changes save immediately on this Mac. Filtered results may go to the agent’s provider.
2. Set **Worker health** to **Allow**, **Sync error log** to **Ask** and **Job history** to **Block**.
3. Run **Check worker health**. It reads app and worker status without a prompt. This operation cannot read logs or job history even when the project allows them.
4. For **Investigate nightly sync**, choose **Run allowed only** to use only health. Choose **Ask for 1 more…** to include the log. **Allow once** applies only to this new run. **Deny** cancels the request before any read. Neither decision changes the rules. Blocked sources stay out of the available tools.
5. Leave **Restart worker** on **Ask** and choose **Review…** next to **Restart failed worker**. Approve **Restart once** or deny. **Worker health** and **Restart worker** must both be available. Blocking either disables recovery. If both are set to **Allow**, choose **Restart once** to run without another prompt. Existing diagnostic preferences never enable silent restarts.
6. Use **Revoke access** from any tab to stop further access. Change rules between runs, or select **Reset to Ask** to restore Ask for the current project and agent.
7. Click a recent run to see its events in Activity log. Open **Run history** for the project’s operations across both clients. Expand a new run to see its audit trail. Older summaries remain available without fabricated audit details.

## How Worker lab connects

Each run starts the selected signed-in local CLI with a temporary MCP configuration. The host verifies the CLI signature, process, relay and local user. A one-use Unix socket accepts the bundled relay under that CLI. A private channel passes the selected capabilities, project and disposable connection fingerprint to Olonghon. The host independently checks the binding on every request. There is no public MCP URL or phone approval. Worker lab uses temporary settings. Only the optional **Link folder…** action for project tools registers a connection in the client’s user settings.

For recovery, Codex receives a [per-tool approval setting](https://developers.openai.com/codex/mcp/) restricted to the temporary Olonghon server and its single tool. The native decision still happens before the server is available. Claude Code receives only the temporary Olonghon configuration. Neither client receives SSH credentials, a free-form shell, or tools to change permissions.

## How recovery is verified

The disposable lab starts a worker that fails. Only recovery sessions expose the argument-free `worker.restart` tool. Olonghon records a claim for this run, checks that the worker is offline and permits a single replacement process. A separate SSH request checks that the same operation started one worker and that the new process handled two synthetic work requests. The app compares the Olonghon receipt with the appliance's own start and command records before reporting success. It removes the lab and does not replay the failed job. A subsequent health check uses a fresh failed fixture.

A missing restart reply triggers verification only while access is live. Revocation prevents further requests and cannot undo a restart already sent. If verification is interrupted after dispatch, expect **Needs review**. Check **View run in Activity log** for the start count and last completed step. Each lab has its own temporary action journal. The preview does not promise deduplication across fresh labs or recovery after a Mac crash.

## Activity log and audit

**Agents → Audit trail** opens Activity log for the project. **View run in Activity log** narrows it to one run. Remove a filter to broaden the timeline or select **Agents** inside Activity log for all projects. Search by agent, operation, action, source, project ID or run ID. Expand an event for details. Export saves the visible selection as JSON, so check filters before sharing. Unfiltered general activity can contain server and bucket names.

A permission change records the previous and new rules. Operation events include a run ID, project UUID, local macOS UID, selected agent, rules and verified process ID when available. Events distinguish policy exclusions, requests for approval, decisions, local reads, restart requests, missing replies, verification, worker start counts, Olonghon authorization and closure. A local read followed by revocation can produce zero authorized bytes. Authorization cannot prove the provider received the response. Previously delivered data cannot be recalled. Only a session with a recorded end has confirmed closure. An interrupted app may leave the last run incomplete.

Agent events exclude raw rows, model answers, credentials, paths and project names. The latest answer is transient. Run history keeps up to 100 summaries in local preferences. The separate local agent journal under ~/Library/Application Support/ShurongoWorkspace/AgentAudit/ has no automatic expiry. Unlike general activity in the preview, it persists across restarts. Pausing or clearing general activity does not affect the journal. The test build uses a separate temporary output directory.

Records are linked by SHA-256 digests with a separate local checkpoint. The preview checks the journal at startup and pauses runs on an integrity or storage error. Preserve the files and investigate the discrepancy before restoring a known-good copy. Anyone who controls the Mac account can replace both the journal and its checkpoint. This is local evidence, without independent remote attestation. The UID identifies a local account and the signed CLI identifies a process. Neither establishes the person behind a cloud account.

## Limits

Health and investigation remain read-only, with one read and 1 KiB of filtered rows per included source. Recovery allows one restart between two health checks. Each grant lasts up to five minutes. Only one operation can run across windows. Switching projects, closing a project, locking or sleeping the Mac ends access. Access can expand only through a new run. The agent cannot change the rules through its tools. Every operation runs in its own disposable local SSH fixture, including when opened from another project. No saved connections, production resources or mobile approvals are enabled.

## Build and verify

Set `OLONGHON_SOURCE` to an Olonghon checkout at `22187b9` or a compatible revision supporting `shurongo-dynamic`, `shurongo-scoped` and `shurongo-recovery`. Use macOS 14 or later, Apple command line tools, Go 1.27.5 and signed native clients. The preview looks in the user-local bin directory and normal Homebrew locations.

```sh
open "$(./scripts/workspace-build.sh)"
# A separate test bundle runs both real clients and presses native controls.
./scripts/workspace-test.sh
```

For a check without model calls, build with `./scripts/workspace-build.sh test` and run the resulting bundle's `Contents/MacOS/Shurongo --workspace-ui OUTPUT_DIRECTORY` with an existing private output directory. Only the separate test bundle includes automated approval.

## Local verification

The test bundle exercises 40 cases across Claude Code and Codex. Questions cover one silent tool, two tools with one prompt, denial, live revocation and full blocking. Each client runs health, partial and complete investigations, approval, denial, blocking and revocation. Recovery adds approval, denial, blocking, revocation before and after dispatch, and a silent start with a deliberately dropped dispatch reply. Each client also loses access during a read when its MCP switch turns off, then attempts a new run while disabled. The second process reopens the same audit journal and checks per-run reads, dispatches, verification, authorization counts, bytes, prompts, search and JSON export. A separate journal test detects edits and truncation. The tests also check 27 diagnostic and nine recovery rule combinations, project and client isolation, invalid settings and SSH restrictions.

For the worker tests alone, run `(cd Tools/InvestigationLab && go test -race ./...)`. These tests race eight restart requests and kill the replacement before verification. Run `python3 -I Tests/InvestigationSSH.py /path/to/ShurongoWorkspace.app` to test the signed appliance over loopback SSH without a model call.

For the 18 focused question and connection checks with signed clients, run `./scripts/workspace-test.sh "$(./scripts/workspace-build.sh test)" mcp`. The tests use disposable reads, verify revocation before delivery, block a second launch, re-enable the client, check approval and health runs and reopen the audit. The UI-only check also opens the settings sheet and captures installation and disabled states.
