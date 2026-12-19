# Use project tools from chat

Open a saved project and select **Agents**. Shurongo includes the permission engine. Sign in with Claude Code or Codex on your Mac once. Shurongo runs the client you select.

1. Open **MCP settings** and choose **Connect…**. Select a trusted local MCP server executable that speaks stdio without startup arguments. Confirm the exact program. Discovery starts it with your macOS permissions. Only connect software you trust.
2. Choose Claude Code or Codex. Shurongo lists the server's tools. Hover over a tool to inspect its original name and description. The read-only hint comes from the server.
3. Choose **Allow** for routine calls where every valid input is acceptable. Keep sensitive operations on **Ask** to check the tool and inputs each time. **Block** hides the tool. Settings are separate for each project and client on this Mac.
4. Describe the outcome you need in the request field and press ⌘Return. You can work in another tab during a run. Use **Revoke access** to stop additional calls. Check **Activity log** for the tools, decisions and result sizes. An uncertain outcome needs checking in the connected service before another attempt.

The local preview includes a disposable project service in North. Choose **Try a request** to fill the composer. Allow **Queue Depth** and **Failed Builds** for the selected client, then send. The example reads two metrics. Leave **Replica Lag Seconds** on Ask and request the standby lag to see a one-time approval. **Worker lab** contains the earlier isolated SSH examples.

## What changes automatically

Shurongo discovers tools when you open Agents or connect a server. Use the refresh arrow after service changes. A new definition starts on Ask. A blocked name stays blocked. Changing the executable requires trusting it again. Shurongo checks the current catalog at session start and again before a call. A changed definition stops that call. Tool names and descriptions can reach your AI provider, along with the request and authorized results. Avoid secrets. Arguments, raw results and prompts are excluded from the activity journal.

## Limits

- These rules cover sessions launched from this project's Agents page. Other chats, direct API access, terminals and separately configured servers have independent access. Give the server only the credentials and privileges it needs.
- One trusted local executable per project. No shell commands, startup arguments, inherited credentials, remote URLs or automatic execution of files in a repository. The server runs outside the agent and may have its own access. Its behavior is not isolated by the permission UI.
- Up to 64 discovered tools, 24 calls and five minutes per request. Arguments must match a supported object schema and fit in 2 KiB. Approval previews over 512 bytes are refused. Results are limited to 16 KiB of text or JSON per call. Direct tool results are not automatically redacted.
- A tool may make changes. Revocation cannot undo a dispatched operation. Shurongo never automatically retries an uncertain call. Generic tools have no automatic outcome verification or deduplication guarantee.

## Maintainers

The standard build compiles the bridge in ThirdParty/Olonghon and the private relay, signs both and embeds them inside the app. The preview builds the sample service and legacy SSH examples from the separate Olonghon checkout. Use `OLONGHON_SOURCE` at revision `c9efc03` or a compatible revision for those tests.

Run `scripts/workspace-test.sh "$(scripts/workspace-build.sh test)" tools` for signed Claude Code and Codex sessions with synthetic inputs. Only this isolated test build automatically exercises approval controls.
