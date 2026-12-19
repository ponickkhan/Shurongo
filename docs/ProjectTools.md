# Use project tools from chat

Open a saved project and select **Agents**. Select **Use Claude Code** or **Use Codex**. You only need the one you use. Install and sign in to that command-line app on your Mac. Shurongo checks the installation and signature, and the client handles account access. You can keep using your regular chat or send a request from Agents.

## Set up a project

1. Open **MCP settings** and choose **Connect…**. Select a trusted local MCP server executable that speaks stdio without startup arguments. Confirm the exact program. Discovery starts it with your macOS permissions. Only connect software you trust.
2. Shurongo lists the server's tools. Hover over a tool to inspect its original name and description. The read-only hint comes from the server.
3. Choose **Allow** for routine calls where every valid input is acceptable. Keep sensitive operations on **Ask** to check the tool and inputs each time. **Block** hides the tool. Settings are separate for each project and client on this Mac.
4. To keep using your usual chat, follow the steps below. To start a session inside Shurongo, describe the outcome you need in the request field and press ⌘Return. You can work in another tab during a run. Use **Revoke access** to stop additional calls. Check **Activity log** for the tools, decisions and result sizes. An uncertain outcome needs checking in the connected service before another attempt.

The local preview includes a disposable project service in North. Choose **Try a request** to fill the composer. Allow **Queue Depth** and **Failed Builds** for the selected client, then send. The example reads two metrics. Leave **Replica Lag Seconds** on Ask and request the standby lag to see a one-time approval. **Worker lab** contains the earlier isolated SSH examples.

## Manage agents

Each project shows the agents you’ve added. To use a second one, choose **MCP settings → Add agent…**. When you have two, switch between their tabs in Agents. The access switch pauses an agent and keeps it visible. To remove it, unlink its folder first if necessary, then use **… → Remove from project…** beside the switch. Saved rules and activity stay on your Mac. Removing the last agent brings back setup.

Projects from earlier previews keep clients with a saved rule, explicit access setting or linked folder. Installing a client alone never selects it.

## Use in existing chats

1. Put Shurongo where you plan to keep it. Open **Agents → MCP settings → Use in existing chats**. Choose **Link folder…** for your agent and select the exact folder you start that client in. Confirm **Link chats**. Repeat for the other client if you use both.
2. Reconnect MCP in your client or restart it once from the linked folder and resume your conversation. The link applies to every local chat started there by that client. A subfolder, a separate worktree or a replacement directory gets no access through this link.
3. Quit the Shurongo workspace. With the North sample and the rules above, ask “Use Shurongo to check the mail queue depth.” Expect 7. Ask “How many seconds behind is the standby replica?” and inspect the one-time approval on your Mac.

The link adds one local MCP entry to the chosen client's default user settings, named `shurongo` (`shurongo_preview` for the preview). The client starts a helper from the app on demand. No daemon or separate Olonghon installation is required. Each project can link one folder per client. Unlink before moving the app. Shurongo refuses to replace an unrelated registration with the same name.

**Allow** runs without a Shurongo prompt. **Ask** opens a native dialog on the Mac. **Block** hides the tool. The client can still ask for its own approval. The location comes from the local client's working directory at connection time. The signed client and folder identify the project, not an individual person or conversation.

To stop linked calls, turn off the client in **MCP settings** or choose **Unlink**. Unlinking the last folder removes the app's registration for that client. Changes to project access, rules or provider invalidate a connected session. Reconnect MCP to pick up the new selection. Locking or sleeping the Mac ends active sessions. Use **Activity log → Agents** to inspect chat decisions and dispatches. The run indicator and **Revoke access** in Agents control requests launched inside Shurongo.

## What changes automatically

Shurongo discovers tools when you open Agents or connect a server. Use the refresh arrow after service changes. A new definition starts on Ask. A blocked name stays blocked. Changing the executable requires trusting it again. Shurongo checks the current catalog at session start and again before a call. A changed definition stops that call. Tool names and descriptions can reach your AI provider, along with the request and authorized results. Avoid secrets. Arguments, raw results and prompts are excluded from the activity journal.

## Limits

- The rules apply to tools routed through Shurongo in Agents or linked local Claude Code and Codex CLI sessions. Direct API access, terminals and separately configured tools have independent access. Web, mobile and desktop chat apps are unverified. Give the server only the credentials and privileges it needs.
- One trusted local executable per project. No shell commands, startup arguments, inherited credentials, remote URLs or automatic execution of files in a repository. The server runs outside the agent and may have its own access. Its behavior is not isolated by the permission UI.
- Up to 64 discovered tools. In-app requests have a 24-call, five-minute limit. A linked chat can remain connected until disconnect or revocation. Shurongo checks access before dispatch and before releasing a result. Arguments must match a supported object schema and fit in 2 KiB. Approval previews over 512 bytes are refused. Results are limited to 16 KiB of text or JSON per call. Direct tool results are not automatically redacted.
- A tool may make changes. Revocation cannot undo a dispatched operation. Shurongo never automatically retries an uncertain call. Generic tools have no automatic outcome verification or deduplication guarantee.

## Maintainers

The standard build compiles the bridge in ThirdParty/Olonghon and the private relay, signs both and embeds them inside the app. The preview builds the sample service and legacy SSH examples from the separate Olonghon checkout. Use `OLONGHON_SOURCE` at revision `22187b9` or a compatible revision for those tests.

Run `scripts/workspace-test.sh "$(scripts/workspace-build.sh test)" tools` for signed Claude Code and Codex sessions with synthetic inputs. Run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)"` from the repository root to exercise both clients outside the workspace. Registration uses temporary profiles and the signed-in clients receive the same command for those runs only. Pass `--resume-only` after the test app path to save and resume two new synthetic conversations in client history. This variant verifies that a chat started before linking can retain its context and use a newly connected tool. These checks use synthetic data and may incur provider usage. Run the suites separately. Only the isolated test build automatically exercises approval controls.
