# Use project tools from chat

**Agent permissions powered by [Olonghon](https://github.com/ponickkhan/olonghon).** The [bundled MCP bridge](../ThirdParty/Olonghon) checks which tools a client can call. Shurongo’s [native policy code](../Sources/OlonghonPolicy.swift) checks supported actions against the saved environment and limits. Shurongo handles approval prompts, executes authorized host actions and records decisions in Activity log. These checks cover requests routed through Shurongo.

Open a saved project and select **Agents**. Select **Use Claude Code** or **Use Codex**. You only need the one you use. Install and sign in to that command-line app on your Mac. Shurongo checks the installation and signature, and the client handles account access. You can keep using your regular chat or send a request from Agents.

### Install or check an agent

Use **Setup help** beside your chosen agent in Agents or MCP settings. Follow the official [Claude Code quickstart](https://code.claude.com/docs/en/quickstart) or [Codex CLI guide](https://developers.openai.com/codex/cli/). Start `claude` or `codex` in Terminal and complete sign-in. Shurongo checks for the signed executable in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`, in that order. A web sign-in by itself is insufficient.

**Check installation** verifies the program signature. **Check sign-in** asks that program for its login status and discards its output. Successful login alone cannot guarantee remaining quota or network access. Shurongo starts a separate client process for each in-app request and supplies the bundled MCP connection for that request. Linking a chat folder is optional.

## Monitor a Linux server

Add a saved SSH terminal to a project as described below. Open **Monitor** or search for it with **⌘K**. Pick a server and choose **Start live** or the refresh icon for one reading. No AI client is required. Monitoring uses a noninteractive SSH key and a previously trusted host key. It expects a Linux shell with procfs, awk, getconf, df and sleep. No remote agent, database or sudo is required.

- **Live** shows the latest 60 readings. Pause keeps them visible. Switching servers or leaving Monitor clears this live buffer and stops foreground sampling. Three failed reads stop it too. A separately started background watch continues.
- **History** shows CPU, RAM, root disk and combined network traffic over 1 hour, 24 hours, 7 days or 30 days. Hover to see the average and peak in a time interval. Blank areas have no readings. A manual reading contributes to history. The local database keeps minute summaries for 30 days and excludes process names and IDs.
- For background sampling choose **Record in background** and confirm, or turn on **Record metrics** before starting a watch in Security. Each interval adds a second read-only SSH session. The background watch handles usage alerts while both views are active.
- In **Alert rules** turn on individual metrics, set limits and choose a duration from 1 to 60 minutes. Network limits use incoming plus outgoing MiB/s. Shurongo checks the sampled values, so short spikes between readings may go unseen. A gap breaks the pending timer. The first reading spanning the chosen duration triggers one alert. A reading below the limit triggers one recovery. Choose a polling interval shorter than the duration for finer timing. Starting a new watch or changing the rules restarts evaluation. A one-time read saves data without sending alerts.
- Each sample measures roughly one second of activity. CPU excludes idle and I/O wait. RAM is total minus available memory. Disk figures cover the root filesystem. Network rates sum non-loopback interfaces and may count traffic more than once on hosts with virtual interfaces. A container can expose host counters.
- The table includes the six largest resident memory users and up to six other processes with the highest CPU usage. This keeps both top six lists visible within a single 12-row snapshot. Processes must be visible across both samples. Select CPU or Memory to sort the rows. A process using two cores can reach 200%. Shared memory can appear in more than one process. Process names are shortened and sanitized. Command lines and environment variables are excluded.

For an agent check, enable the host under **Agents → Access**. The **Server metrics** rule defaults to **Ask** and respects a stricter root disk rule. From Monitor, **Ask about this server** prepares an editable question for the selected provider. Or ask directly in Agents, “Check CPU, RAM, root disk, network and the busiest processes on staging. Make no changes.”

The agent requests a fresh reading through `server_metrics`. The provider receives the authorized snapshot, including process names and IDs. The local graphs and past readings stay on your Mac. Changing servers or stopping the manual monitor does not revoke an agent request. Use **Revoke access** in Agents to stop an active request.

## Watch server security

Open **Security** in a saved project or press **⌘K** and search for Security. Choose a Linux server and verify its address and environment. **Check now** runs once. **Watch on Mac** checks immediately and repeats every 1, 5 or 10 minutes. Choose another server to watch more than one. The menu marks active watches. **Stop watching** stops the selected server. Mac checks use SSH and require no remote installation, AI client or sudo. For checks while this Mac is offline, see **Always On** below.

The check uses the same trusted, noninteractive SSH connection as Monitor. Each poll opens an SSH session, which the server may log. The fixed checks use the current SSH user’s access and record no remote configuration changes.

| Check | When to review |
| --- | --- |
| Failed SSH sign-ins | Five matching OpenSSH failures in ten minutes by default. Set the count from 1 to 500 in **Alert rules**. Check for unexpected activity or a misconfigured client. |
| Root SSH sign-ins | Any matching successful root login in that window. Use a non-root connection to avoid counting the watcher itself. |
| Local privileges | Any local account besides root with UID 0. Confirm whether that access is intended. |
| Password file | Group write or public access on /etc/shadow. Only the mode is inspected. |
| Accounts and SSH keys | A changed /etc/passwd or a change to the signed-in account’s ~/.ssh/authorized_keys, including creation or removal. Check the change independently before accepting a new reference. |

The first readable fingerprint becomes the comparison point. Verify that initial state independently. Shurongo saves fingerprints, rules and history on this Mac for each project, server and saved connection. The comparison survives a restart. Changing the connection can start a separate history. An unreadable file leaves its previous reference intact. After checking a change independently, choose **Review reference changes** to accept the latest readings. **Change history** lists up to 100 recent events from the past 30 days, including first readings and accepted changes. Saved references and rules remain until the project is deleted. Checks cover the standard local paths only. Fingerprints use sha256sum on regular files up to 1 MiB. SSH checks sample up to 501 recent sshd, sshd-session and sshd-auth messages from the systemd journal. A limited sample can miss events. An empty journal selection counts as unavailable. **Unavailable** means Shurongo can’t give a complete result. A failed connection leaves any earlier reading marked out of date.

Turn on **Notify on this Mac** to receive a generic macOS notification when a watched server has a new finding or loses coverage. This setting applies to all watches in the project, including while its window is closed. Alerts omit addresses, usernames and key data. During a running session, a repeated finding triggers once until it clears or you accept a reference change. On relaunch, a new check can report an unresolved finding again. When Activity logging is enabled, look under **SSH** for starts, stops, findings and reference changes. Raw logs, account lists and key contents stay on the server.

**Closing the window keeps active watches running.** Use the shield in the Mac menu bar to reopen the selected server in Security or stop it directly. Opening the same project in another window shares the current watch and its reference readings. One-time checks end when their last window closes. Other workspace resources follow their own close settings.

**Close project** in the last window for that project to stop its Mac watches, or quit Shurongo to stop Mac monitoring. Mac watches do not automatically restart at login or on relaunch. Sleep, network interruptions and time between checks can leave gaps. Failed reads retry with increasing delays up to ten minutes. A changed connection stops its watch. Start a new watch after relaunch to continue checking.

### Keep checking when the Mac is offline

**Always On** runs the checks and sends alerts from the selected Linux server. The Mac can sleep, disconnect or quit. No AI client, inbound listener or separate monitoring account is needed.

1. In **Security**, confirm the server name, address and environment. Choose **Check now**. Verify the account and SSH key references independently. Review any changes before continuing.
2. In **Channels**, enable a destination and choose its alert filters. Use dedicated, limited credentials suitable for this server. Set **Alert rules** for SSH failures and any CPU, RAM, disk or network thresholds.
3. In **Always On → Set up**, choose a 1, 5 or 10 minute interval and select which enabled destinations to copy. Review the confirmation and choose **Install on server**. A server watch replaces any Mac watch for this connection.
4. Wait for **Running on server**. Scheduling alone does not confirm a successful run. The first scheduled reading usually appears within two minutes. **Send test from server** checks the server’s own network path and credentials. Check your receiver for the test.
5. Reopen **Manage** to refresh status, see recent events, inspect missing checks and resolve uncertain deliveries. Review the receiver before retrying a message. **Change setup** copies the current local rules, filters, accepted references and selected destinations again. Resolve pending deliveries before changing setup.

**Requirements.** Use a trusted, non-root Linux SSH account with a home directory it owns that other accounts cannot write to. The server needs Python 3.8 or later, a running cron service, permission to use crontab, and the Linux tools described above. Shurongo installs no system packages. The helper runs using this account’s existing access. Restricted journal access or an empty ten-minute journal sample can make login checks unavailable. Check those warnings before relying on alert coverage.

**What changes on the server.** After confirmation, Shurongo copies the bundled helper and state to a private folder named `~/.shurongo-watch-<watch ID>` and adds a marked job to the account’s crontab. Each minute it checks whether another sample or delivery is due. The folder has mode 0700 and the files have mode 0600. The credentials are readable by the account and server administrators. They travel over SSH input. The Mac’s SSH private key stays on the Mac. Installation rejects a mismatch with either saved file reference.

**Independent settings.** Changing or pausing a Mac channel does not update a server copy. Use **Change setup** or **Remove from server** for each server. Changing setup restarts the threshold timers and can report unresolved findings again. Revoke the dedicated token at the provider if you lose access to a server. Monitor charts still show readings collected by this Mac. The server retains evaluation state, up to 50 recent event descriptions and a separate queue of up to 256 alerts. Manage shows the latest 10 events and first 12 pending messages.

**Delivery limits.** The server retries transient connection failures and HTTP 429 or 503 responses with backoff, preserving webhook delivery IDs. It holds interrupted or uncertain sends for review. A provider can process a request and still report an error. Deduplicate by ID at the webhook receiver. A stopped or compromised server cannot reliably report its own failure. Use **External availability** for independent outage detection.

**Removal.** Use **Remove from server** before changing the SSH connection or deleting the project. This removes the marked job, helper, credentials and local server state. Unrelated jobs remain. If the connection changed, restore it first. An administrator can also remove the matching job and folder using the watch ID. **Forget link** only clears the Mac’s reminder. It leaves the server job and credentials in place.

### Get an alert if a website, API or SSH service goes down

**External availability** runs on a second Linux server while your Mac is asleep or offline. You can check several URLs and SSH independently, with or without Always On. No installation is needed on the monitored server.

1. Save both SSH connections in this project. Choose an observer on a different network or provider, with a non-root account, Python 3.8 or newer and cron. It needs access to your notification providers and the service you want to check. Avoid relying on a VPN running only on the Mac.
2. Open **Security**, select the server to monitor and choose **External availability → Add check**. Choose **Website or API** for a URL or **SSH availability** for the saved SSH address and port. Select the observer if you have several. Check both names, addresses and environments.
3. For a web check, enter the full HTTP or HTTPS URL of a read-only endpoint, such as **https://api.example.com/health**. Choose **Any 2xx** or **Exact status** with a code from 200 to 299. Use a separate check and a distinct label for each service.
4. Choose how often to check and how many consecutive failures should trigger an alert. The default is two misses one minute apart. A success or long gap breaks a pending streak. Enter a short label safe to include in messages. Select destinations enabled in **Channels**. These choices enable outage and recovery notices independently of the security filters.
5. Confirm **Install on server**. The observer must get a successful response during setup. Shurongo copies the URL or SSH address and port, label, rules and selected notification credentials to the observer over SSH. Each check uses a separate scheduled job and the same private file permissions as Always On. The observer account and its administrators can read these settings. Shurongo never copies the target SSH key or signs in to the target for these checks.
6. Wait for the first scheduled reading and use **Send test from server** to verify delivery. **Manage** shows the latest result, last success, missed checks, active incident, recent events and delivery queue. Resolve pending deliveries before changing the setup. Remove checks before retiring either connection.

**What gets checked**

- Web checks use an unauthenticated GET with a ten-second overall deadline. Use the final URL because redirects count as failures. HTTPS verifies the hostname and certificate chain against the observer’s trust store. Logins, query strings and fragments are unsupported. Keep secrets out of paths and labels. The observer checks the status code only. It does not store the response body or include the URL in notifications. If your site displays an error page with status 200, choose a health endpoint that reports failures with an appropriate status.
- SSH checks wait for a greeting. A greeting cannot confirm server identity or application health. An alert means the observer could not reach the service successfully. A firewall, DNS failure or stopped service can also cause this. If both servers fail together, the observer cannot send alerts.

One alert opens an incident. Additional failures keep it open without repeated alerts. If a delivery needs review, later availability alerts on that channel wait in order. Other channels continue. Check the receiver first. If the original arrived, choose **Discard** to clear its pending copy. Use **Retry** only when a duplicate is acceptable. The next successful check sends a recovery with the observed duration. The webhook types are **availability.alert** and **availability.test**. Incident identifiers are **unreachable** and **available**. The webhook delivery ID remains stable across retries. If the observer loses internet access, delivery can be delayed.

### Receive Security Watch alerts on your phone

Choose **Shurongo → Notification Settings**, search for **Notification Settings** with **⌘K**, or click **Channels** in Security. Check the project name at the top. Each project can have one Telegram chat, one ntfy topic and one webhook. All start off.

1. Pick a destination below. Choose which findings it should receive. **Lost coverage or failed checks** includes inaccessible checks, failed SSH or metric readings and a changed connection that stops the watch. Choose the CPU, RAM, root disk or network filters to receive their sustained alerts and recoveries.
2. Add a short optional label your team can recognize. Anyone who receives a message can see the label and selected alert types. Keep private addresses and client names out of the label.
3. Click **Send test** to send a sample using the current fields. Check your phone or receiver. A successful response confirms server acceptance only. Click **Save & enable** to start routing new findings. Save before switching projects or channels.
4. Choose a server in **Security** and click **Watch on Mac**. A one-time check never sends a phone alert. The **Notify on this Mac** switch controls local notifications independently.

| Destination | Setup |
| --- | --- |
| Telegram | Create a bot with [BotFather](https://t.me/BotFather). Start a chat with it, or add it to your group. Enter the bot token and numeric chat ID. For a channel, grant posting rights and enter its @username. |
| ntfy | Subscribe in the phone app using the same HTTPS server and topic. Use an access-controlled topic and a publishing token on a private server. Anyone who knows an unprotected topic may be able to read messages. See [ntfy publishing](https://docs.ntfy.sh/publish/). |
| Webhook | Enter the HTTPS receiver URL and an optional bearer token. Shurongo sends JSON with a type of `security.test` or `security.alert`, a title, message, array of alert identifiers and UTC event time. For alerts, use the stable `Idempotency-Key` request header to deduplicate retries. A 2xx response acknowledges receipt. Redirects are refused. |

The webhook alert identifiers are `failedSSH`, `rootSSH`, `privilegedAccount`, `passwordFile`, `accounts`, `keys`, `coverage`, `cpu`, `memory`, `disk` and `network`. The message distinguishes a threshold crossing from a recovery. A test has an empty alert array. Each destination gets at most one grouped message per reading. Shurongo omits server names, project names, usernames, raw logs and key material. A destination’s URL, recipient, token, label and filters are saved together in this Mac’s Keychain. Changing the receiver address clears its bearer token. Only enter the token again after checking the new address.

### Review pending deliveries

Shurongo saves each remote alert locally before sending it. Open **Notification Settings** and select the project, destination and **Delivery queue**. Each destination has a separate queue for up to 256 messages. A full or unavailable queue reports a failure. Check the SSH activity log for delivery outcomes. Test messages and local macOS banners use a separate path.

- Offline connections, unavailable Keychain items and HTTP 429 or 503 responses get up to six retries. Delays start at 15 seconds and increase to three hours. A longer delay requested by the receiver can postpone an attempt. Pending deliveries resume on app launch even if a watch is stopped.
- If delivery was interrupted, the reply was lost, retries ran out or the alert is over a day old on relaunch, check the receiver first. Choose **Discard** for a message already received or **Retry** to send it again. A receiver can process a request without confirming it. A repeated send can produce a duplicate.
- **Pause alerts** keeps the destination in Keychain. Pausing, changing or removing a destination cancels its pending messages. Already dispatched requests may still arrive. Deleting a project removes its notification settings and local watch data.

For Mac watches, keep Shurongo running on an awake Mac for new checks and delivery. Sleep, a lost network connection or quitting can leave gaps in monitoring. The queue cannot recover events that were never observed.

## Work on multiple issues in Agents

Use **+** for a new conversation. Give each tab a name from its **…** menu. For example, keep “Invoice queue” open while you ask about a deployment in “API builds”. The clock opens searchable history for the current project and client. Choose **Saved** to show only encrypted chats. Open a search result to jump to the latest matching exchange. A new tab also offers recent chats. Closing a tab keeps its draft and conversation available until you quit. Use **Delete chat** to remove it.

- **Access** shows SSH setup, tools, permissions and run history. In a narrow window, Access opens separately. Agents can launch up to four requests together in one workspace. Each tab runs one request at a time. Use the matching name and six-character code to identify the approval or stop the right run. Switching projects, disabling the client or locking the Mac stops further access for affected runs. Changes already dispatched may finish.
- **Follow up** in the same tab. “What did we find earlier?” can use earlier messages. “How many workers are running now?” needs a new read. A reply marked **From chat · No live check** used no project tools. Select the source above an answer to see request details, or use **Activity** to inspect the audit trail. **Use as draft** copies a question into an empty composer for editing.
- **5 min tool access** sets how long the agent can use project tools for one message. Choose 1, 5, 10 or 15 minutes. Shurongo remembers this choice for future in-app requests with that agent in this project. The clock starts after the client is verified. Active requests keep their original limit. When time runs out, tool access stops and the chat stays open. A change already sent to a server can still finish. Check Activity and verify its outcome before retrying.
- **Include history** sends up to eight previous successful exchanges from this chat, limited to 12,000 bytes total and the first 1,600 characters of each answer. Select the info icon to preview the included excerpts. Older exchanges stay visible. Turn this off to send just your new request and its authorized tool results. Starting a separate chat keeps the contexts apart. Linked external chats have their own history.
- **Save chat** encrypts and keeps this chat across launches. Find it again via the clock after restarting. Temporary chats and drafts disappear on quit. Saved history may contain sensitive information, including tool results repeated by a model. Delete any saved chats before removing the client or project. Deleting a chat leaves the separate audit trail and provider records intact.

## Use your saved SSH connections

1. In Connections, save the SSH host with its actual address, login, key and environment. Add that saved connection as an SSH terminal in the project. The SSH account must already have the permissions needed for the selected actions. Use a dedicated, limited account.
2. Open **Agents → Access → Action permissions**. Select an environment, review its hosts and defaults, and choose **Enable access…**. This enables the displayed routes for your chosen agent. Other agents, projects and environments remain separate. No external tool server is required.
3. Ask “Check uptime and disk usage on the production hosts.” In a linked chat, reconnect MCP after changing access. When there are several hosts, use the alias shown under the host’s name to select a specific one. The agent sees aliases and allowed actions, never a connection address or key from this adapter.
4. To pause an environment, select **Turn off**. To change a rule, open **Individual rules** and choose **Allow**, **Ask** or **Block** on its row. **Restore defaults** resets the selected environment's rules. Check **Activity log → Agents** for decisions and dispatches.

| Action | Local or development | Staging | Production |
| --- | --- | --- | --- |
| Uptime, root disk usage, service status | Allow | Allow | Allow |
| Server metrics | Ask | Ask | Ask |
| Service error count over 15 minutes | Allow | Allow | Ask |
| Active PostgreSQL sessions | Allow | Ask | Ask |
| SQL reads and terminal diagnostics | Ask | Ask | Block |
| Recover a failed service | Ask | Ask | Block |

These are defaults before selecting an automatic profile. With the change policy off, **Allow** for failed-service recovery applies to all eligible services on the reviewed hosts. A restart checks that the unit failed, requests a start and verifies that it is active. A failed or interrupted call may have reached the host. Check the service before another attempt. There is no rollback, durable deduplication or guarantee that the application is healthy.

### Fix an unavailable SSH connection

You can leave your question in **Agents**. You don’t need to start a terminal, tunnel or separate MCP server. Shurongo checks the saved settings locally. This check does not log in or test whether the host is reachable.

1. Look for the host name and reason in **Access** under **SSH connections** or **Connected tools**. Choose **Fix connection…**. Check the real hostname, login, port and environment. Select an SSH key that works without a prompt. Use **+** to add one. Agent sessions ignore SSH configuration aliases and the SSH agent. They require a trusted host key.
2. Choose **Save & Update Project**. This updates the shared saved host and its links in this project. Other projects may need their links reviewed. If you need port forwarding for interactive work, keep that connection and use a separate saved host without forwarding for Agents.
3. For a deleted host, choose **Edit project… → Terminals → Replace** and select a saved host. Check both environment labels if two connections point at the same server.
4. Review **Action permissions** for the correct environment. Choose **Enable access…** or **Include new hosts…** if needed. Saving an edit does not grant access to a changed route. Send your question when ready.

### Check Laravel Horizon under Supervisor

Ask “Is Laravel Horizon running under Supervisor on production?” Include the host alias when you have several servers. **Individual rules → Service status** controls this read, including Ask and Block. You can leave Terminal and service changes blocked.

The `horizon_status` action reads [Supervisor status](https://supervisord.org/running.html#running-supervisorctl) via `/usr/bin/supervisorctl` or `/usr/local/bin/supervisorctl` using the SSH account. It uses the default Supervisor configuration without sudo. If Supervisor denies access, the same action automatically checks the processes visible to that SSH account. It reports how many live Horizon masters have a direct supervisord parent and counts attached pools and workers. The process list stays on the host. Only the source, counts and a short explanation go to the agent. No visible master means the status is unknown. The fallback never requests elevated privileges or a separate Terminal permission.

Shurongo recognizes [Laravel’s example program name](https://laravel.com/docs/12.x/horizon#installing-supervisor) `horizon`, `laravel-horizon` and numbered or grouped forms such as `horizon:horizon_00`. A missing client, an unreachable Supervisor or no matching program gives an unknown status. For a custom program name, confirm the name with the server owner. A running process alone cannot confirm whether queues are paused or jobs are succeeding. This action never starts, stops or restarts a process.

### Ask a question without adding another tool

Choose **Agents → Action permissions**, select the environment and review the hosts. **SQL** and **Terminal** each have one rule for that environment, project and agent. Enable access and reconnect your linked chat. Try “Use Shurongo to count jobs by state on staging” or “Show the five busiest processes on development by CPU.” The agent can compose a fresh request each time.

```sql
SELECT state, count(*) AS total FROM jobs GROUP BY state ORDER BY state
```

```sh
ps -eo pid,comm,pcpu --sort=-pcpu | head -n 6
```

**Ask** previews the destination and the compiled request. **Allow** skips that dialog for supported reads. A stricter disk, uptime or service status rule also applies to the corresponding terminal command, even inside a pipeline. For example, blocking disk usage stops `df -h / | head -n 1` even when terminal diagnostics are allowed. Unsupported input is refused before approval. The agent cannot supply an environment, database connection, or credentials.

**PostgreSQL setup.** In **SQL scope…**, select an existing database and schema. The defaults are `postgres` and `agent_read`. Every enabled host in the selected environment uses these names. Changing the scope turns off changes and resets SQL Allow to Ask. Use a dedicated SSH login with a matching, restricted PostgreSQL role. The host needs `/usr/bin/psql` and passwordless local access through `/var/run/postgresql`. Shurongo does not provision roles, schemas or tables. Expose only reviewed views or tables and columns that this agent may share. Avoid untrusted functions, data types or views with side effects.

- SQL accepts one SELECT of up to 480 ASCII bytes. Use lowercase identifiers, optional AS aliases, comparisons, AND/OR, IS NULL, up to three equality joins (inner or left), count, sum, min, max, avg, GROUP BY, ORDER BY and LIMIT 1–25. Table names are bound to the selected schema. Shurongo rebuilds the query and sends it through standard input in a read-only transaction with a 2.5 second statement timeout. This read path rejects extra statements, arbitrary function calls and psql commands.
- Terminal accepts up to 384 ASCII bytes. Start with `uname`, `arch`, `nproc`, `free`, `date`, `uptime`, `df`, `ps -eo` with selected columns, or `systemctl is-active NAME.service`. Combine with up to four filters using pipes. Supported filters include `head -n N`, `tail -n N`, `sort`, `uniq`, `wc -l`, `grep -F WORD` and `cut -c RANGE`. Only selected options are accepted. The host needs the corresponding programs under `/usr/bin` and Bash for pipelines. No script execution, redirects, substitutions, file inputs or process argument listings.
- Results go to the selected AI provider. Data is not automatically masked. The limits of 25 SQL rows and 4 KiB of output per call do not limit the cumulative amount shared over multiple calls. Oversized output is withheld. Activity records decisions and dispatches without recording the SQL scope, command, query or result text. The chat provider may retain the conversation.

### Choose one environment policy

1. Open **Agents → Access → Action permissions**. Choose an environment, review the saved hosts, and enable access for the chosen agent.
2. Open **Environment policy**, select **Balanced** or another profile, keep **Discover automatically** selected, and save. Confirm the database and schema under **SQL scope…** before using PostgreSQL. Shurongo defaults to `postgres` and `agent_read`. Existing manual policies keep their saved lists.
3. Reconnect the linked client after changing permissions. Ask “Use Shurongo to discover the jobs columns, find failed Linux services and list running containers on development.” Resource changes alone do not require a reconnect. Check **Activity log → Agents** for decisions, dispatches and result sizes.

The client can request current metadata through the same `project_action` tool it uses for actions. Discovery runs over the selected SSH connection on demand. Opening a project never scans your network. There is no persistent resource cache. Names and status go to the selected AI provider. Treat them as untrusted data.

| Chat action | What the adapter returns | Boundary |
| --- | --- | --- |
| `postgres_catalog` | Readable columns, types, primary key flags and eligible column grants | The chosen database and schema only. Follows the SQL rule. |
| `linux_services` | Names and states of loaded systemd services, including inactive units | Follows Service status. No descriptions, logs or environment variables. |
| `docker_containers` | Container names, image references, state, health and attached network names | Read-only list. No inspection of credentials, environment, labels or mounts. Has its own Docker containers rule. |

Only use a restricted account with an approved schema. Discovery omits common sensitive column names as a precaution. This filter cannot identify all sensitive data or restrict a separate SQL read. Database grants determine what the SSH login can read. A narrow database account matters even in development. Docker listing expects `/usr/bin/docker` and access to the local Unix socket. Do not grant general Docker or root access just to enable discovery. Missing clients, inaccessible sockets and failed metadata checks do not grant permissions.

Discovery responses contain up to 24 entries and 4 KiB per page. To continue, pass the returned `nextOffset` as `offset` on the same action. Each page is a new live snapshot. Inventories over 2,048 source rows or 512 KiB are withheld. Narrow the scope if needed.

### Read logs and diagnose a container

In **Agents → Action permissions**, choose the linked client and the environment. Open **Environment policy** and choose **Discover automatically**. Enable **Read container logs**, **Run diagnostic commands**, or both, then save and reconnect the chat. Each permission starts off, including for users with existing Docker access. Leave **Allow container changes** off if you only need diagnostics.

Ask “Use Shurongo to show recent worker logs on development” or “Check disk usage inside the running api container with df -h /”. The agent calls `docker_containers` first for each request and copies the exact name and one-use reference from that host. As with lifecycle controls, each reference expires after two minutes.

| Request | Balanced or Autonomous in development and local | Staging and production |
| --- | --- | --- |
| Recent logs, up to 20 lines | Allow | Ask |
| 21–50 lines, process list, disk, hostname or working directory | Ask | Ask |
| Other supported diagnostic commands | Allow | Ask |
| Unsupported commands or flags, shells, pipes, file changes, environment dumps | Block | Block |

Protected always asks for supported requests. Custom starts at Ask and can allow routine diagnostics in local or development. Individual rules can tighten permissions. Blocking Docker listing blocks both actions. Commands also respect Terminal, Disk and Host uptime rules where applicable. These settings apply to all enabled hosts in the environment for that agent.

- **Logs** (`docker_logs`) include stdout and stderr from the last 15 minutes for running or exited containers. The optional `tail` is a string from `"1"` to `"50"` and defaults to `"20"`. There is no live follow mode.
- **Commands** (`docker_exec`) require a running container. Supply one `command` such as `id -u`, `uname -s`, `df -h /` or `ps -eo pid,comm`. Other supported programs include `whoami`, `pwd`, `hostname`, `arch`, `nproc`, `uptime`, `date` and `free`. Shurongo validates arguments, uses a fixed executable path and requests UID and GID 65534 with working directory `/`. No shell, stdin, interactive session, user override or fallback to root. An image missing the requested utility may fail the diagnostic.
- **Boundaries** include rejecting exec on privileged containers, containers with added capabilities or host PID, IPC or network modes. Only enable commands on trusted images. Programs and their environment come from the container. Non-root execution does not make an untrusted image safe or isolate its network and mounts.
- **Results** require successful completion and matching container identity, state and process timestamps before and after. Requests time out, raw reads above 32 KiB are withheld and returned output is capped at 4 KiB. Filtering removes lines with common secret patterns and withholds invalid text. It cannot guarantee removal of private data. Returned text goes to the chosen provider. Activity records the decision, dispatch and outcome without the log contents, full command, name or ID.

### Control discovered Docker containers

Docker changes start disabled, including on existing projects. Open **Agents → Action permissions → Environment policy** for the linked agent and environment. Choose **Discover automatically**, enable **Allow container changes**, check the three decisions, save and reconnect the chat. Repeat for another agent only if you want to use it. Keep this off on hosts where starting any existing container could run an untrusted workload with privileges or access to sensitive data.

Try asking “Use Shurongo to restart the running api container on development and verify the result.” The agent lists containers on that host, then calls one of `docker_start`, `docker_stop` or `docker_restart` with the exact container name and single-use `ref` returned by `docker_containers`. A reference expires after two minutes in the same connection. The full ID stays in Shurongo. Separate requests require fresh discovery.

| Environment policy | Start | Stop | Restart |
| --- | --- | --- | --- |
| Balanced in local or development | Allow | Ask | Ask |
| Autonomous in local or development | Allow | Allow | Allow |
| Custom in local or development | Ask unless explicitly allowed | Ask unless explicitly allowed | Ask unless explicitly allowed |
| Protected, staging or production | Ask | Ask | Ask |
| Off, manual scope or container changes disabled | Block | Block | Block |

**Individual rules** can require approval or block each action. Blocking the Docker listing blocks all three. Setting the listing to Ask also requires approval for changes. These permissions cover every eligible container visible to the selected SSH account on the enabled hosts. Lifecycle permissions do not include creating, deleting or changing configuration. Commands require their own permission.

Shurongo checks the saved route, full ID, exact name and expected state again after approval. Start requires a created or exited container. Stop and restart require a running container. Containers configured to remove themselves on exit are excluded. A stop can interrupt work and Docker can forcibly terminate processes after the configured grace period.

After one command, Shurongo inspects the same ID again. Start and restart require a running state and a changed start timestamp. If Docker reports a health check it must become healthy within the brief observation window. Stop requires an exited state, the original start timestamp and a changed finish timestamp. Without a health check this confirms process state only. Inspection and execution are separate operations. Other operators can change the workload concurrently.

Look in **Activity log → Agents** for the decision, dispatch and verification. An unverified outcome may mean the change already happened. Check the live workload before deciding what to do next. The adapter never retries the change automatically and withholds further references to that ID in the same session. It cannot undo dispatched work or prevent access through independent shells or tools.

### Let Olonghon decide when to ask

Automatic discovery starts off. Saving an automatic profile enables routine reads in local, development and staging. Production defaults to Ask for SQL and Terminal and allows service and Docker listings. Previously saved individual rules take priority. Expand **Individual rules** to tighten access. **Ask** requires a dialog. **Block** prevents the corresponding action. Service changes also respect **Restart failed service** and **Service status**.

Before a SQL or service change the host checks the live catalog again, even if the agent never requested a listing. The database role must have column-specific write privileges. Table-wide grants do not qualify. The adapter also checks the table and role restrictions below. It refuses an absent column, missing grant or unloaded unit. A service listing is evidence that the unit is loaded. Only the operating system can authorize the actual operation.

For a fixed scope, switch to **Selected columns and services** and enter pairs such as `jobs.state, jobs.queue` and units such as `sync, scheduler`. Empty lists grant no changes of that kind. Selected scope uses the saved lists and the existing per-action permissions. When the policy is Off, the separate failed-service action retains its own rule.

| Profile with automatic discovery | Local and development | Staging | Production |
| --- | --- | --- | --- |
| Protected | Ask for every change | Ask | Ask for one update or service change |
| Balanced | Automatic guarded update of one ID. Ask for service starts. | Ask | Same production limits |
| Autonomous | Automatic guarded updates of up to ten IDs or service starts | Unavailable | Unavailable |
| Custom | Choose 0–10 automatic IDs. Ask for service starts. | Same controls | Same production limits |


These are maximum permissions. Other supported changes require approval. Production blocks inserts and multi-ID updates. Thresholds apply to each statement independently. They do not impose a cumulative limit across calls, chats or clients. Use Protected where repeated small updates would be unsafe. Restoring defaults turns changes off. Changing the database or schema clears the change policy and resets SQL Allow to Ask.

#### What can change

```sql
UPDATE jobs SET state = 'ready' WHERE id = 42 AND state = 'held'
UPDATE jobs SET queue = 'fast' WHERE id IN (42, 43) AND queue = 'normal'
INSERT INTO jobs (id, state) VALUES (44, 'held')
```

Send one statement per call. Use up to six approved fields, literal values, and an explicit positive integer ID or list of up to ten distinct IDs. Each changed field needs an expected old value for silent execution. Updates without an expected value and single-row inserts require review. No DELETE, DDL, arbitrary expressions or unbounded updates.

Use a dedicated, non-owner PostgreSQL login without superuser or row-security bypass privileges. Grant only required reads and column-specific writes. Use reviewed ordinary tables with a single integer primary key named `id`, no rules or triggers, and trusted types, policies, constraints and defaults. Some foreign keys install triggers that make a table ineligible. The application checks the table, exact affected count and resulting field values inside the same transaction. A mismatch aborts the statement and transaction. Success requires a receipt after commit. If the connection drops, inspect the database before another attempt. There is no automatic retry or guarantee of exactly-once delivery.

On Linux, `systemctl start sync.service`, `systemctl restart sync.service` and `systemctl reload sync.service` use the discovered or manually selected units only. Only starts may run automatically. The SSH account must already have the appropriate noninteractive access. A successful command requires a subsequent active-state check. This cannot establish application health. Shell scripts, redirects and unrecognized commands remain unavailable even after approval.

Only requests routed through Shurongo are covered. The signed client supplies the request, and the saved connection determines its environment. The native Olonghon policy evaluates the compiled action before dispatch. Approval is tied to that request, destination and active policy. Results can reach your AI provider. Audit entries omit raw queries, command arguments, writable field names, service lists and row values.

### What discovery covers

- Shurongo reads saved project references locally. It does not connect to discover hosts. Added or changed SSH routes need review. Missing or conflicting environment labels, missing keys, forwarding profiles and stale project links prevent automatic access. Up to 64 SSH hosts per project are supported. File connections and tunnels are counted only. They do not authorize access to files or databases.
- This adapter expects Linux, OpenSSH public-key access without an interactive prompt, an explicit saved key and an already trusted host key. SSH configuration aliases, jump hosts, forwarded credentials, password prompts and privilege escalation are unsupported. The adapter does not install software or test host capabilities during discovery. Missing commands or permissions can cause a call to fail.
- Service actions use systemd and a bare service name such as `sync`. Error counts use journalctl. PostgreSQL activity uses the remote host’s psql client, local PostgreSQL socket and a fixed read-only count. SQL reads and terminal diagnostics have separate permissions and limits described above.
- The environment is the saved label. Classify each host correctly and avoid giving the same resource conflicting identities. Shurongo controls this connection only. External tools, shells and APIs use their own access. External MCP tools keep their separate permissions and cannot inherit these defaults from a tool name or a read-only hint.

## Optional external tool server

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
3. With a disposable host enabled, close the project window and ask “Use Shurongo to check uptime on development.” Set Host uptime to Ask, reconnect MCP and repeat to see the approval on your Mac.

### Use a PhpStorm terminal

In PhpStorm, open the **Terminal** tab in the same folder you linked in Shurongo. Check the directory with `pwd`. Start `codex` or `claude` there and enter `/mcp`. Look for `shurongo`. You can also choose **Open Terminal** next to the linked folder in Shurongo. It opens a Terminal window there and leaves the command to you.

Ask “Which Shurongo tools can you see? Do not run any actions.” For a first read, ask “Use only Shurongo to check uptime on development. If unavailable, stop.” Check **Activity log → Agents** for the request. If you see no tools, check the folder, agent switch and Access settings, then restart that client from the linked folder. If you moved the app, unlink it and link again from Applications.

The built-in PhpStorm AI Assistant chat and its generic MCP connection are separate. Shurongo checks the direct parent process for a signed local Codex or Claude Code client. An IDE session works only if the signed client starts Shurongo directly with the linked directory and the same registration. Use the terminal steps above when the IDE uses its own agent or profile.

Saved port forwards are manual. Choose **Open Port forwarding** in Agents or **Port forwarding** in the sidebar and start the saved tunnel. MCP offers policy-controlled SSH actions and supported PostgreSQL operations. It provides neither an unrestricted SSH shell nor a database connection to the IDE. A direct database client connecting through a tunnel has its own permissions.


The link adds one local MCP entry to the chosen client's default user settings, named `shurongo` (`shurongo_preview` for the preview). The client starts a helper from the app on demand. No daemon or separate Olonghon installation is required. Each project can link one folder per client. Unlink before moving the app. Shurongo refuses to replace an unrelated registration with the same name.

**Allow** bypasses the routine prompt. The change policy or a stricter inherited rule can still require review. **Ask** opens a native dialog on the Mac. **Block** hides the tool. The client can still ask for its own approval. In the Shurongo composer, Codex hands off approval of the reserved project_action tool to Shurongo for that run. An independently launched noninteractive Codex client may refuse the action if it cannot show its own prompt. The location comes from the local client's working directory at connection time. The signed client and folder identify the project, not an individual person or conversation.

To stop linked calls, turn off the client in **MCP settings** or choose **Unlink**. Unlinking the last folder removes the app's registration for that client. Changes to project access, rules or provider invalidate a connected session. Reconnect MCP to pick up the new selection. Locking or sleeping the Mac ends active sessions. Use **Activity log → Agents** to inspect chat decisions and dispatches. The run indicator and **Revoke access** in Agents control requests launched inside Shurongo.

## What changes automatically

Shurongo discovers tools when you open Agents or connect a server. Use the refresh arrow after service changes. A new definition starts on Ask. A blocked name stays blocked. Changing the executable requires trusting it again. Shurongo checks the current catalog at session start and again before a call. A changed definition stops that call. Tool names and descriptions can reach your AI provider, along with the request and authorized results. Avoid secrets. Arguments, raw results and prompts are excluded from the activity journal.

## Limits

- The rules apply to tools routed through Shurongo in Agents or linked local Claude Code and Codex CLI sessions. Direct API access, terminals and separately configured tools have independent access. Web, mobile and desktop chat apps are unverified. Give the server only the credentials and privileges it needs.
- One optional external tool server per project. No shell commands, startup arguments, inherited credentials, remote URLs or automatic execution of files in a repository. The server runs outside the agent and may have its own access. Its behavior is not isolated by the permission UI.
- Up to 64 external tools. In-app requests allow up to 24 calls within the selected tool access limit (five minutes by default). A linked chat can remain connected until disconnect or revocation. Shurongo checks access before dispatch and before releasing a result. Arguments must match a supported object schema and fit in 2 KiB. For external tools, approval arguments over 512 bytes are refused and results are limited to 16 KiB of text or JSON per call. Direct tool results are not automatically redacted.
- A tool may make changes. Revocation cannot undo a dispatched operation. Shurongo never automatically retries an uncertain call. Generic tools have no automatic outcome verification or deduplication guarantee.

## Maintainers

The standard build compiles the bridge in ThirdParty/Olonghon and the private relay, signs both and embeds them inside the app. The preview builds the sample service and legacy SSH examples from the separate Olonghon checkout. Use `OLONGHON_SOURCE` at revision `22187b9` or a compatible revision for those tests.

Use `scripts/workspace-test.sh "$(scripts/workspace-build.sh test)" chats` to check concurrent tabs, a history-only exchange, targeted revocation and fresh approvals on the disposable service. Run `scripts/workspace-test.sh "$(scripts/workspace-build.sh test)" tools` for signed Claude Code and Codex sessions with synthetic inputs. Run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)"` from the repository root to exercise both clients outside the workspace. Registration uses temporary profiles and the signed-in clients receive the same command for those runs only. Pass `--resources` to run signed clients against three disposable loopback SSH appliances per client, using synthetic metric replies and a real replacement test worker. This mode requires no live SSH server or production credentials. Pass `--workspace-resources` to test the same environment policy through the in-app composer with two signed-in clients. Both resource suites are restricted to disposable loopback targets in the test app. Pass `--resume-only` after the test app path to save and resume two new synthetic conversations in client history. This variant verifies that a chat started before linking can retain its context and use a newly connected tool. These checks use synthetic data and may incur provider usage. Run the suites separately. Only the isolated test build automatically exercises approval controls.

For SQL and terminal reads, run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)" --dynamic`. This requires both signed-in clients, Docker Desktop and a cached `public.ecr.aws/docker/library/postgres:17-alpine` image. The temporary SSH endpoints accept exact compiled fixture requests and run equivalent Linux commands and SQL against synthetic data in a container with no network. The test checks development Allow, staging approval and refusal, production Block, a blocked disk pipeline, SSH receipts, journal privacy and cleanup. The fixture does not test the authentication configuration or installed programs of a real saved host.

For changes, use the same command with `--risk` in place of `--dynamic`. Both clients use separate synthetic job IDs. A limited editor updates real records in an offline database. The test-only SSH server matches the exact compiled SQL, then runs it as the editor. It maps the approved systemctl command to a temporary worker process with two liveness probes. It does not run real systemd. The test compares the journal, independent SSH receipts and query results. It checks automatic development changes, staging approvals, refused restarts and rejected production batches. Approval button clicks are automated only in this isolated test build.

Run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)" --discovery` for automatic scope. This uses only the test bundle, three disposable loopback SSH endpoints and an isolated PostgreSQL 17 container. The fixture restricts Docker listing to that container. Its systemd listing is synthetic and its worker is a temporary process. Both signed-in clients must identify live inventory, complete approved actions and lose write access after the database grant is revoked. The test compares SSH receipts with independent database reads and checks that names stay out of the journal.

Run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)" --docker` to test lifecycle changes. This uses the same signed clients, cached image and local Docker Desktop context as the discovery test. The loopback SSH fixtures accept fixed commands for their own offline containers. Tests compare SSH receipts and Activity with direct Docker inspections, including a refused start, an unhealthy workload and a replacement during approval. The test build automates the native dialog. The regular app requires a person to approve Ask requests.

Run `python3 -I Tests/LinkedChats.py "$(scripts/workspace-build.sh test)" --diagnostics` to exercise Docker diagnostics with signed Claude Code and Codex sessions. This uses three disposable containers without networking, with read-only root filesystems and dropped capabilities. The test uses synthetic log markers on both streams and a fake token. It checks the effective user, environment decisions, independent SSH receipts, workload timestamps and audit privacy. As in the other live tests, the test bundle clicks approval controls automatically.
