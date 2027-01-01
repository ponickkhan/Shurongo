# Shurongo user guide

## First launch

Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

## Studio workspace

Choose **Studio** in the sidebar or press **⌥⌘O**. If Studio is already open, its window comes forward. Editor and task commands appear under **Workspace → Studio**. Press **⌘O** to open a local folder, try the Parcel sample or import a committed copy for agent tasks. **Edit here** saves directly to the original folder. Save drafts before quitting. [Studio guide](../Studio/README.md)

## Get started

An empty workspace shows the guide once. Reopen it from **Help → Get Started** at any time. Add a test server or choose **Import from SSH config**. Import reads simple named Host entries with a literal HostName from the standard SSH config on this Mac. It offers drafts for review. It does not evaluate commands, follow includes or import private keys. Review the destination, user and port, especially if your normal SSH setup relies on other settings.

1. Choose an environment and a non-interactive SSH key. Select **Save & Connect**. Verify the host fingerprint before trusting it.
2. Return via **Help → Get Started**, choose the saved server, and create a project or open an existing one.
3. In **Agents**, choose your signed-in client. Open **Access** and review server permissions. Choose **Draft a server health question** and the intended Linux server. Check the draft before sending. Normal project permissions apply.

**Go to Connections** goes straight to Connections. You can use SSH without Agents or a usage report.

## Optional usage report

Open **Shurongo → Usage & Privacy**. Reporting starts off. Choosing **Start local report only** records milestones on this Mac. Use **View exact report** and **Save report** if you want to share a copy. The exported file contains a random receipt, the enrollment day in UTC days since 1970, a format version and yes/no milestones. Choose **Stop & clear** to stop counting and erase the local report. Previously shared copies stay with their recipients.

If a build offers automatic sharing, it shows the destination first. With Firebase, **Start & share automatically** creates a separate anonymous login and sends the join day and milestones as they change. Google receives your IP address. **View Firebase fields** shows what was recorded. Local reports never switch to automatic sharing. See the [measurement guide](Pilot.md) for exact counting rules.

## Check a Linux server

In a saved project, open **Monitor**. Confirm the host and environment. Choose the refresh arrow for one reading or **Start live** for a running chart. Select **Memory** to find the largest visible processes by resident memory. Pause to inspect the last reading. Leaving Monitor stops live checks and clears the chart. **History** keeps 30 days of usage summaries on this Mac. Choose **Record in background** to collect readings between visits.

**Ask about this server** opens an editable draft. Sending it asks your chosen agent to request a new snapshot through the project rules. Monitoring itself needs no AI login. [What gets measured and shared](ProjectTools.md#monitor-a-linux-server)

## Choose where checks run

In a saved project, open **Security** and select a Linux server. Start with **Check now**. Review any unavailable checks and confirm the initial account and SSH key references against a trusted record.

| What you need | Choose | Where it runs |
| --- | --- | --- |
| Monitor while the window is closed | **Watch on Mac** | Your awake Mac. Use the shield in the menu bar to stop it. |
| Keep checking security and usage while the Mac is offline | **Always On** | The selected Linux server. It cannot report its own power loss. |
| Know when a site, API or SSH service goes down | **External availability → Add check** | A second Linux server. Choose one on a separate network. |

Open **Channels** to test Telegram, ntfy or a webhook. Check the receiving device before relying on alerts. Each scheduled check keeps a copy of its channel settings. Reapply changes on the server or observer after editing them on your Mac.

For a website, choose **Website or API** and use the final URL of a read-only health endpoint. With one-minute checks and two consecutive failures, an outage normally takes one to two minutes to detect. Phone delivery adds time. [Set up checks and review pending alerts](ProjectTools.md#watch-server-security)

## Use a project from Claude Code or Codex

Shurongo includes [Olonghon](https://github.com/ponickkhan/olonghon) to check agent requests against your project rules. You configure permissions in Shurongo and don’t need a separate Olonghon account or service.

1. Open a saved project and choose **Agents**. Select the signed-in client you use. Review the environment assigned to each saved SSH host before enabling access.
2. In **Access → Action permissions**, enable one disposable host. Ask “Use Shurongo to check uptime on development.” Review **Activity log → Agents**.
3. To continue from an existing chat, choose **MCP settings → Use in existing chats → Link folder…**. Pick the exact folder where the client starts and reconnect MCP. This permission covers that client's chats in that folder. Choose **Open Terminal** or [use the terminal in PhpStorm](ProjectTools.md#use-a-phpstorm-terminal).
4. For automatic discovery, choose **Environment policy**. Docker logs, diagnostic commands and container changes have separate switches. Prefer limited accounts. Start with Ask on sensitive actions.

If a host is unavailable, [fix the SSH connection](ProjectTools.md#fix-an-unavailable-ssh-connection) directly in **Agents**. You can keep your question in place. Once access is enabled, try “Which processes are using the most memory on this server?” Open another tab to check a service without losing the first conversation.

Use **Revoke access** for active in-app runs. Turn off the client or unlink its folder to stop linked calls. Already dispatched work may continue. Only requests made through Shurongo follow this policy. See the [project tools guide](ProjectTools.md) for supported commands, risk limits and data sharing.

### Keep issues separate

Open a new tab with **+** for each issue. The clock opens searchable history. Use **Save chat** for an encrypted copy on this Mac. Temporary conversations disappear when you quit. Preview included history before a follow-up and check whether a reply used a live tool. [Chat and access limits](ProjectTools.md#work-on-multiple-issues-in-agents)

## Connections

Shurongo opens on **Connections**. **Quick SSH** accepts an SSH alias or an address like `alex@example.org:2222`. Choose **New connection → SSH** to save a host. Paste an address into the host field to fill in the username and port, or enter them separately. SFTP also supports a custom port. Choose a saved SSH identity or use OpenSSH configuration for keys and jump hosts. Never enter secrets in host fields. OpenSSH handles authentication interactively. Verify new host fingerprints through a trusted channel.

Click the magnifying glass beside the filters or press **⌘F** to filter saved connections. Press **Esc** or click **Done** to clear the search and return to your Quick SSH draft. **⌘K** searches across the app.

Use **Save & Connect** to start a session. Opening an active host focuses its terminal. A clean shell exit closes a temporary tab. Saved project terminals stay in their split, ready to reconnect. **Disconnect** keeps the terminal visible, and **Reconnect** starts a fresh session with the latest saved settings.

Click the icon beside **Account** or choose **Workspace → Appearance**. The sun selects Light, the moon selects Dark and the display follows macOS. Choose **Clean**, **Paper** or **Porcelain** for light mode and **Midnight**, **Graphite**, **Lagoon**, **Ember** or **Carbon** for dark mode. Choose **Workspace** in Terminal Settings to use the same palette inside your shells. Carbon uses a denser sidebar, compact rows and a focus marker on the active pane. Porcelain uses raised selections, more space and rounded headings. Picking a theme fixes the appearance. To follow macOS, choose your preferred light and dark themes in turn, then select **System**. Shurongo remembers both choices.

Fresh installations start on System. An existing theme selection is preserved when you update. Open editors and terminals using the Workspace palette follow the change. An explicit terminal palette takes precedence.

For interactive SSH, file sessions opened from SSH hosts and background tunnels, Shurongo sets a 15-second connection timeout and sends keepalives after 30 seconds of inactivity with a limit of three unanswered probes. To detect successful login, it enables `PermitLocalCommand` and replaces any configured `LocalCommand` for that invocation with a local echo of a random session marker. Your SSH configuration file stays unchanged.

On first successful login to a saved SSH host, Shurongo uses a private OpenSSH control socket for a second channel on the same connection. This overrides the control socket and persistence settings for that session. It runs `uname -s && grep '^ID=' /etc/os-release || ver`, saves a recognized system label locally, and shows a badge beside the connection. If the check fails, the host keeps its SSH icon and the app can retry on the next connection. Under **Advanced options**, you can disable detection or clear the result to detect again. Quick connections skip detection.

## Projects

Click **+** in **Projects** to arrange local shells and saved SSH hosts without opening a connection. Add two terminals, choose **Split** on one row, select the other tab, then pick **Stacked** or **Side by side**. Click a pane in the preview to focus it first. Choose **Files → Add location** for each S3 bucket, SFTP server or local folder and add saved rules under **Port forwarding**. Use the save icon beside **+** to start with the current layout.

In **Overview → Start workspace**, select the saved terminals and tunnels to start together. Production terminals, SSH hosts with attached forwards and tunnels require explicit selection. Review the targets and click **Start selected**. Authenticate in each session as needed. **Resume** returns to the last active terminal. Click the overlapping windows with a plus to start more sessions. Open SFTP and S3 locations separately from **File locations**.

The power icon beside a connected SSH terminal asks before disconnecting that session. Its attached SSH forwards end with it. Separate tunnels, file tabs and transfers keep running. Closing a saved terminal or typing `exit` leaves the saved slot in place. Choose **•••** beside the project name for **Edit project** or **Close project**. Removing a terminal from the saved layout leaves an active shell open as a temporary tab.

Search by project name with ⌘K. Projects open disconnected in the current window. Click the workspace name at the top left to switch between projects and **General**, where independent tabs live. Returning to an open project resumes its existing sessions. Choose **Overview** to open a file location, start or stop a tunnel, or connect a terminal. For a separate disconnected layout, ⌘-click a project or right-click and choose **Open in New Window**. **Close project** keeps the layout saved. To delete the layout, close it in every window and choose **Projects → ••• → Delete saved project**. Use **⇧⌘T** to reopen a closed tab for review. See [Project workspaces](Beta9-Projects.md) for recovery and backup details.

An SSH host’s **Environment** label applies to new sessions. **Production** enables confirmation for multiline pastes by default. Check the target and contents before you paste. Use **Terminal Settings** to change the confirmation preference.

## Account and backups

**Account** (⌘7) at the bottom of the sidebar can save and restore encrypted connection files without sign-in. Configured builds also offer optional Google and email accounts for manual online backups. Keep the backup password separate from your sign-in password. See [Accounts and backups](Accounts.md) for what transfers and how to restore it.

## Organize connections

Choose **New connection** (⇧⌘N) and select SSH, SFTP or Amazon S3. Use the list and card buttons beside **New connection** to switch layouts. Shurongo remembers your selection. Click a name to connect. The folder icon opens the file browser and the terminal icon opens a shell.

Press **⌘K** or choose **Search** below the workspace name. Search by name, group, service, address or port. Use the arrow keys and Return to choose a result, or Escape to close. A snippet opens a preview.

Choose **Test connection** in an editor to try the current settings without saving. SSH checks authentication without opening a shell or forwarding ports. Verify any new host fingerprint before accepting it. SFTP opens the starting folder. S3 checks listing access at the selected prefix or bucket list. A successful test does not guarantee write access.

Use **••• → Save as template** to keep a preset on this Mac. Choose **New connection → From template** to reuse or remove it. Review the address, starting folders and identity before saving. Templates exclude passwords and S3 keys.

Drag a saved connection, key or standalone tunnel by its name onto another item. The blue line marks the new position. Drop to save it on this Mac. A filtered move leaves hidden items in place. In Connections, exit selection mode before dragging. You can also choose **••• → Manual order** on a connection.

Click the up and down arrows at the right end of the filter row in Connections or Port forwarding. Hover to see the current order. Choose **Recently used** (latest successful connection first) or **Most used** (most successful connections first). Background tunnel retries do not add uses. A drag switches that directory to **Manual**. Use **Clear usage history** or turn off **Remember usage on this Mac** in each sort menu.

Switch between **List** and **Grid** in Connections, Keychain, Port forwarding, Activity log, Share transfers and either Files pane. Select files with ⌘-click or ⇧-click. Press ⌘A for all visible files. Long addresses show their full value on hover. The pin on a tunnel indicates menu bar access.

Click the checklist beside the list and grid controls, then pick connections. The checkbox next to the count selects all visible results. Use the folder to move them to a group, the star to update favorites or the overlapping squares to duplicate them. Click × to exit selection mode. Bulk copies that need passwords or access keys ask for them when opened.

Right-click a connection or open **••• → Duplicate**. Rename the copy, change the address or folder, then choose **Save copy**. The copy keeps the group, favorite, folders, and any SSH key selection or AWS profile. Enter S3 access keys again if needed. For password-based SFTP, you can leave the password blank and enter it when connecting.

Click the star beside a connection to add it to Favorites. Click it again to remove it. Starred hosts appear first. The **Favorites** button shows only starred matches.

Choose **••• → Move to group → New group** to name a group. On other connections, use **Move to group** to reuse that name or choose **Ungrouped** to remove the assignment. You can also type or choose a group while editing a connection. Groups disappear from the list when no hosts use them.

Search, service, group and Favorites filters work together. Service counts reflect the current search, group and Favorites filters. Choose **Clear** to see all hosts.

## Share files between computers

Open **Share** with **⌘6**. Shurongo includes croc. Neither Mac needs to install it separately.

1. Choose **Send**. Drop up to 100 local files from one folder or use **Choose files**. You can also select files in a local Files pane and right-click **Share with code**.
2. Review the selection and click **Create code**. Share the code privately with the intended recipient. Anyone with it can join the transfer.
3. On the other Mac, paste the code under **Receive**, choose a destination and click **Download**. Only enter codes from trusted senders. This accepts the entire transfer.
4. Keep both apps open. You can switch workspaces. After the transfer, click the folder icon to locate the new folder. To cancel, click the stop icon on that row. Create a fresh code to retry.

Start more sends or downloads without leaving Share. Each transfer has its own code and destination. To send the same files to several people, create a separate code for each recipient. Use the eye icon to reveal a code or **Copy code** to copy it without revealing it. **Stop all** cancels active shares in this workspace. **Clear recent** removes finished rows without deleting files.

One sender can use local network discovery at a time. Additional simultaneous sends use croc’s public relay to avoid competing for local ports. Sharing uses croc’s live transfer service and requires network access. There is no offline inbox. Download files from SFTP or S3 to your Mac before sharing.

## Activity log

Open **Activity log** in the sidebar to review SSH connections, file server access, folder creation, transfer batches, tunnels and changes to saved hosts or SSH identities. Search by action, hostname or bucket. Events are grouped by day. Choose **Failed** to isolate errors, or filter by area, outcome or today. Expand an event to see its full target and local timestamp. Use **Copy event** or right-click the row to copy it. The export icon writes the filtered events to JSON, including server and bucket names.

Recording starts enabled. The sliders button lets you pause or clear general activity. Agent audit events are saved separately on this Mac and remain available when general activity is paused or cleared. Shurongo keeps the latest 500 general events in a local JSON file at `~/Library/Application Support/Shurongo/Activity/events.json`. This history can be edited or cleared by the Mac account owner. It only covers actions recorded by Shurongo. Terminal commands and output, raw errors, credentials, filenames and paths are excluded. Previously exported files remain when the log is cleared.

## SSH Keychain

- Open **Keychain → Choose file**. If you already have keys, choose **Add key → Choose file**. Name the private key and enter its passphrase if encrypted. The file stays where it is. Shurongo records its path, digest, public key, fingerprint and settings in local preferences. Changing or moving the private file requires relinking.
- **Paste key** accepts an entire OpenSSH or PEM private key with its BEGIN and END lines. Click the paste box and press ⌘V, or use **Paste from clipboard**. Enter the current passphrase for an encrypted key or choose whether to add a passphrase for an unencrypted key. Shurongo uses a private temporary file during import and saves the imported copy under `~/.ssh/shurongo/`. Clearing the clipboard after saving is optional and only applies if its contents haven’t changed.
- **Generate key** creates an Ed25519 pair with passphrase protection enabled by default in a unique folder inside `~/.ssh/shurongo/`. Back up the file and passphrase. Use **Copy public key** to share the public half with the server administrator.
- For a new key or an unencrypted paste, you can turn off **Protect this key with a passphrase**. Shurongo then saves the private file with owner-only permissions (0600). Anyone who obtains a readable copy can use it.
- Choose **SSH key or agent** on an SFTP connection to use a named key, SSH configuration or a jump host. The plus menu can add a key directly. Files can prompt for a passphrase.
- Search by key name, algorithm, fingerprint or linked connection. Use **In use** or **Unused** to narrow the list. Expand a key to check its fingerprint, public key, local file path and linked connections.
- Editing the name preserves links. Change linked hosts and saved connections before unlinking. Unlinking leaves files and any stored passphrase in place.
- The app icon uses the Midnight artwork. Sidebar controls use macOS symbols.

## Database tunnels

Click a tunnel name to see the full listening address, SSH host and destination. Expanding a row leaves the connection alone. Use the copy icon beside a local address to paste it into a client.

To reuse a tunnel, open **Port forwarding**, right-click its row and choose **Duplicate tunnel**. You can leave the original running. Review the suggested listening port and destination, then choose **Save copy** or **Save & Start**. Duplicating a rule under **Starts with SSH login** creates an independent tunnel through the same host.

1. From a saved SSH host’s **…** menu, choose **Create database tunnel**. You can also click **+** in **Port forwarding**. Choose a saved host or enter an SSH server address, optional user, port and identity. With no saved hosts, the address fields appear automatically. An entered server is stored only within the tunnel.
2. Choose the database preset. For PostgreSQL, enter the database address reachable from the SSH host and its port (usually 5432). Use `localhost` only if the database is on that host.
3. Choose **Save & Start** and complete SSH login. Check **Port forwarding** for host verification and password prompts. For a saved tunnel, turn on its switch. Wait for **SSH connected** before using it. Hover over an action to see its name and target. Background tunnels use their own SSH process with `-N -T` and no connection sharing. They do not request a remote shell. Keep the workspace open unless you enable **Keep running after window closes**.
4. In the database client, use the displayed local address, for example `127.0.0.1` and port `15432`, with the database’s own credentials. In **Port forwarding**, search by server, destination or port. Choose **Active** to see running and starting tunnels. Click the copy icon beside the local address. Turn off its switch to end forwarding.

Each SSH tunnel needs a server reachable from this Mac. You can connect directly with your database client if the database is already reachable and your environment permits that. Multiple tunnels can use the same login and different local ports. Shurongo suggests ports that avoid other saved rules. For local and SOCKS forwards, the editor also checks whether the Mac port is in use. Click the suggested alternative to switch. The check does not reserve a port. The SSH server determines whether a remote port is available. Tunnel sessions use their own rule in place of the host’s built-in rule. Ordinary SSH logins keep their original settings. **Custom** offers local, remote and SOCKS forwarding. SSH connection status does not verify database availability.

### Keep a tunnel running

In **Port forwarding**, edit a stopped tunnel and choose the options you need. Saved tunnels share one running instance across all windows. You can also use **⌘K** to find and start one. Stop it before editing. A duplicate gets a new ID and starts stopped.

- **Keep running after window closes** leaves this tunnel in the Mac menu bar when the window that started it closes. Otherwise closing that window stops it. An unfinished interactive login needs a window. Forwards attached to a terminal always end with that terminal.
- **Pin to menu bar** keeps a shortcut available even while stopped. Active tunnels also appear without pinning. Starting from the menu bar keeps that run alive until you stop it or quit Shurongo. This leaves the saved window behavior unchanged.
- **Reconnect after network loss** applies only to an established SSH connection. Once the network returns, retries use the same address after approximately 2, 5, 10, 20 and 30 seconds. A busy port, changed host, authentication failure or exhausted retries requires your attention. Reconnect your database client and check interrupted transactions separately.
- **Stop** cancels any scheduled retries and checks. Quitting ends all tunnels. Cancelling Quit keeps them running. Launching the app starts none. Stop active and retrying tunnels before installing an update.

These choices are local to this Mac and default to off. Encrypted connection backups exclude tunnel rules and their settings.

### Menu bar shortcuts and alerts

Click the cable icon in the Mac menu bar. It changes to a warning or a reconnect symbol when needed. The count shows connected SSH tunnels. Use the switch to start or stop forwarding. The status shows whether SSH is connected, starting or reconnecting. The circular arrow retries a failed connection. Hover for the exact action and tunnel name. When the menu lists six or more tunnels, search by name, host or port. The copy icon copies the Mac address for local and SOCKS forwards. For sign-in or host review, open the tunnel in Shurongo and retry there. Check any new fingerprint with the server administrator.

Click the tunnel name to expand the route, connection details and service controls. **Open in browser** opens the Mac's loopback address for running custom local web forwards. The shortcut uses HTTP for destination ports 80, 3000, 5173, 8000 and 8080, and HTTPS for 443 and 8443. Use it only for web services you recognize. The arrow in a square opens the selected tunnel from its details or the full directory from the header. **Quit Shurongo** is under **…** and ends running tunnels.

Use the bell here or in **Port forwarding** to choose silent macOS notifications. **Off** is the default. **Needs attention** alerts you when a tunnel requires action. **All changes** also reports connections, interruptions, recovery and stops. Each interruption produces one alert even if Shurongo makes several attempts. Notifications omit connection names and addresses. Click one to review the tunnel. If macOS blocks alerts, check **System Settings → Notifications → Shurongo**.

### Check a MySQL destination

For a local forward, select **MySQL** under **Manual destination check**, save and start the tunnel. Choosing a database port alone leaves checks off. Click the waveform icon in Port forwarding or select **Check MySQL** in the menu bar to read one Classic Protocol greeting. Check the timestamp before relying on a result. Sleep, disconnect and edits clear the result.

**Connected** describes SSH. A MySQL reply indicates that a service answered with a greeting. It cannot verify server identity, permissions or queries. A server error, timeout, closed connection or unrecognized reply leaves SSH running. The three-second check sends no credentials or SQL. A server may log an incomplete handshake, so checks only run on request.


## Reuse a command

Open a connected terminal and press **⌘K**. Choose **Snippets → New snippet**. Try `journalctl -u {{service}} -n {{lines:number}}` and choose **Save & preview**. Enter `queue-worker` and `80`. Confirm the environment, address and expanded command. Choose **Insert into terminal** only at an empty shell prompt. Press Return there to run it. A nested shell may have a different destination. Keep credentials out of saved snippets.

## Terminal

Search for **Terminal Settings** in ⌘K to change the theme, font, cursor or scrollback. To try a denser layout, open **Terminal Settings** with ⌘, and choose **Use Slate preset**. This sets a steady block cursor with 14 px Hack Nerd Font and compact spacing. Missing fonts fall back to Menlo. Choosing **Slate** in the Theme menu alone keeps your current font, spacing and cursor settings.

For work that should continue after you quit, use the arrow beside **+** and choose **New persistent terminal**. This local prototype allows other programs under your Mac account to read and control its shells. [Try the quit and reopen exercise](Persistent-Terminals.md).

Drag a tab by its name, folder or program icon to move it left or right in the same window. Move the pointer across the neighboring tab’s edge or drag half a tab width, then release. To move one place at a time, right-click the tab and choose **Move tab left** or **Move tab right**. Dragging past a split partner puts the earlier tab on the left or on top. Keyboard focus stays with the same terminal. As the strip fills up, paths shorten first. Use the chevrons to reveal more tabs, or the eye to jump directly to an open session. The close button remains separate from the draggable area. Drag empty title bar space to move the window.

Drag a tab beyond the window edge and release to open the same terminal in a new window. You can also right-click the tab and choose **Move Tab to New Window**. The existing shell, SSH login and scrollback move with the tab. Other tabs and standalone tunnels stay in their original workspace. To bring the tab back, drop it on the original window’s top bar or choose **Return Tab to Original Window** while that workspace is open. Tab transitions follow the Mac’s Reduce Motion setting.

Use the eye to filter open terminals by folder, name or status. Press Return to focus the first match. The **⌘** button opens the command palette. The workspace switcher lets you filter projects, create a project from your search, start a local session or add an SSH host.

Use the pane controls to open a new local shell alongside or below the current terminal. If two panes are already paired, those buttons change the split direction. Narrow panes group layout actions under **…**.

To move a terminal within a window, hover over its name just above the prompt. The icon changes to a four-way arrow. Drag the name onto the other pane to **Swap panes**, or onto its own tab to **Separate into tabs**. To pair two single terminals, drag one pane’s name onto the other tab. Release when the destination shows the action you want. You can also choose **Swap panes** from the split menu.

Every theme shows the current local folder in the tab and above the pane. Try `cd` in a local shell. Right-click the tab to copy the path or open another tab there. Choose **Split in this folder** from the split menu to work alongside it. The original project still starts in its saved folder.

The active pane shows the branch or a short commit ID when it finds a regular local `.git/HEAD` file. Linked worktrees with a `.git` redirect are skipped. Shurongo reads the physical folder of the local session shell. A nested shell, a terminal multiplexer or a manual SSH command may be working somewhere else. Use the prompt inside that session to confirm its location.

For saved SSH connections, Shurongo shows a folder when the server sends an OSC 7 file URL matching the configured hostname. Otherwise the host remains visible. Shurongo leaves remote startup files alone. The reported path is a hint from the server. Check the destination before acting.

Shurongo shows a matching icon and name when it recognizes a foreground program in a local tab. For example, run `caffeinate -t 10` to see a coffee cup for ten seconds. Switching tabs keeps the cup visible. When the command ends, the tab returns to zsh or Studio. Background jobs, very short commands and programs inside a saved SSH connection do not drive these icons. The app checks the local foreground executable name without reading its arguments or parsing your prompt.

Open **Workspace → New Studio Shell** with ⌥⌘T to use Shurongo’s own prompt and command suggestions alongside your usual local shell.

The prompt comes from your shell. Leave **Studio for new local shells** off to use your existing zsh setup, including Powerlevel10k. SSH sessions keep the remote prompt. The preset leaves your shell, scrollback and paste preferences alone.

Press Command-T for a local login shell. Each session runs in its own pseudo-terminal. Switching to Connections or Files keeps sessions alive. Closing the window ends them.

### Typing over SSH

At an empty shell prompt, click **Compose** in the pane header or press **⌘J**. Edit locally with no round trip per key. Type part of a command, use ↑ and ↓ to highlight a suggestion and press Tab to complete it. Return inserts your line in the selected terminal without adding a newline. Review what the shell received before pressing Return there. Esc cancels. Use the regular terminal for passwords, interactive programs and full-screen editors.

Choose **Remember in this tab** for a draft you want to reuse. The last 40 opted-in lines stay in memory for this connection. A leading space skips recall. **Clear recent** removes them. For commands you want across sessions, save a snippet with ⌘K. Never save secrets in drafts or snippets.

The remote shell still handles directory and file completion, history, and line editing. Common Bash shortcuts include Tab for completion, ↑ for the last command, Control-R for history search and Control-U to clear back to the beginning of the line. Availability depends on the remote shell. Shurongo does not import its history or install a server profile. A server can still log the commands you send.

## Files

If a saved S3 host cannot open its Keychain item, check the macOS error shown and choose **Retry**. For a temporary connection, choose **Enter keys → Connect once**. This keeps the stored item and saved host unchanged. Only enable **Save replacement keys in macOS Keychain** if you intend to change the stored credentials. Check the displayed server before entering keys. The Keychain status number can be shared for troubleshooting. Never share keys or tokens.

For a password-only SFTP account, choose **Connections → New connection → SFTP → Password**. Enter the server address, port (usually 22), username and password. Leave Remote folder blank for the server home directory. Local folder can point to a folder on your Mac, such as `~/Downloads`. It opens in the opposite pane if that pane is local and idle. Choose **Save & Connect** and verify the fingerprint with the server administrator before trusting a new server. SFTP does not need a web URL or shell access. FTP and FTPS are separate protocols and are unsupported.

**Remember password in macOS Keychain** is optional. Without it, Save stores only the connection settings. Save & Connect uses the typed password once. A blank password prompts in Files. For a one-time connection, choose **One-time SFTP connection…** from either pane’s location menu. Password mode connects directly to the address you enter. Use **SSH key or agent** for SSH configuration aliases and jump hosts.

On the first connection, **Verify server identity** displays the SSH host key fingerprint. Compare it with the fingerprint from your administrator before selecting **Trust host**. For a local test server, use the fingerprint printed when you started it. Cancel if you cannot verify the match. Shurongo keeps the typed password ready during this check. Disconnecting ends a one-time login. Reconnecting without retyping requires a saved connection with **Remember password in macOS Keychain** enabled.

When you reopen a saved SFTP host, Shurongo offers the stored password once for a recognized password prompt. Verification codes and other challenges stay interactive. If the server asks for the password again, enter the new one and select **Update saved password after sign-in** to replace the Keychain item only after successful login. If Keychain is unavailable, unlock it or edit the host to replace the password.

While an SFTP pane is connected, Shurongo keeps a file channel open. After 30 seconds of inactivity it asks the server to resolve the current directory. This read-only check repeats while idle and stops when you disconnect the pane. A server may still enforce a session limit.

If the session ends, the pane keeps its last successful listing in memory. **Last updated** shows when it was read. Click the time for connection details. You can still filter, sort, copy paths and view the last known properties. **Refresh**, opening a folder or using the navigation arrows starts one connection to the same server using the original sign-in method. A one-time password must be entered again. No sign-in attempts run while the folder sits idle.

Refresh before editing or transferring files. Shurongo checks the directory again before following a folder selected from the previous listing. It does not replay file operations. Review interrupted jobs separately in Transfers. Eject the pane to clear the listing and return to your Mac.

Each file pane shows modification dates and times in your Mac’s time zone when available. Use the sort menu to choose **Newest first** or **Oldest first**, or turn off **Show dates** for compact rows. Right-click a file or folder and choose **Properties**, press **⌘I** with one row selected, or click the info button in the footer. The sheet uses the current listing. Refresh the folder to see changes. S3 folder prefixes have no modification date.

On an SSH connection, the folder icon opens SFTP in the right pane. The terminal icon starts a shell separately. In Files, choose **Locations** for project shortcuts. Choose **Open in left pane** or **Open in right pane** to browse a saved connection, SSH host or one-time connection. The **+** beside Locations opens another pair of panes in this workspace. Opening Files alone does not sign in to a remote host.

For a saved SSH host, Shurongo uses its username, port, identity and SSH configuration for an independent file connection. It requests no remote shell and disables forwarding for this connection. Verify fingerprints and answer authentication prompts in the pane. The server must allow SFTP. Folder navigation and transfers share a private SSH control socket. Disconnect releases the pane’s connection while an ongoing transfer can keep it alive until finished.

Under **Connections → … → Edit → Starting folders**, set separate absolute paths for **Files · SFTP** and **Terminal · SSH**. Blank fields keep server defaults. Setting a terminal path runs a quoted directory change and starts a login shell on a Unix server. Leave this blank on restricted shells, non-Unix systems or hosts with a configured remote command. Changes apply on the next connection.

Use the eject icon beside the path in either SFTP or S3 pane to cancel its listing and return to its previous local folder. This clears pane navigation history. Saved hosts, active SSH tabs, tunnels, and queued or running transfers are separate. Use **Transfers** to stop a copy.

1. Use the location menu at the top of each pane to choose a local folder, an SFTP server or an S3 bucket. The separate terminal button opens a shell tab or focuses the host’s existing session.
2. Choose **New → New folder** on the destination side. The dialog shows where the folder will be created. Leave **Open after creating** on to go straight into it. For S3, open a bucket first. Creating a folder writes an empty object whose key ends in a slash.
3. Select files or folders. Command-click toggles an item, Shift-click selects a range and **⌘A** selects every visible item matching your filter. Use the transfer button or drag to the other pane. Finder drops use the open destination folder. Drag items from one Finder folder at a time.
4. Check the destination, names, sizes and skipped items. Folder transfers require one local pane. Nested hidden items are excluded by default. Including them can send private files such as .env. Links are skipped. **Keep both** renames a conflicting folder as a whole. **Skip existing** skips that tree. Replace is available for eligible file-only downloads.
5. Open **Files → Transfers** in any project to see all batches. Filter by status or project. Expand a row to see its relative paths and data counts. The folder icon returns to the project. Switching projects leaves transfers running.

### Rename or remove items

In list or grid view, right-click a selection or use the pencil and trash icons at the bottom of the pane. **F2** renames one item. **⌘⌫** opens a confirmation for the selected items. Return still opens a file or folder.

A lock marks items used by unfinished transfers. When one unfinished download fits entirely inside a selected local folder, **Move to Trash** offers **Remove download**. Confirm to clear its temporary files, then review the folder before moving it to Trash. You can cancel at this point to keep the completed files. For other locks, choose **View Transfers**. Shurongo skips locked items in mixed selections. If you renamed a folder containing a partial file, restore its original name and location before cleanup.

- **This Mac** moves items to Finder’s Trash. Use Put Back in Finder to restore them. Renaming leaves an existing destination untouched.
- **SFTP** supports renaming files and folders. Delete is permanent. Check the server, folder and item count before confirming. Deleting a folder includes hidden files. Links, special files, and unfinished transfer files can block a deletion. Other writers can race a remote operation. Avoid changing a folder from two clients at once.
- **Amazon S3** lets you delete files and folders inside a bucket. Select them in the remote pane, right-click and choose **Delete…**, or press **⌘⌫**. Review the bucket, folder names, total size and object count. The count includes hidden files and folder markers. Shurongo lists the folders again before deletion and checks each object's ETag when deleting it. If the listing changed, refresh and review the selection again. **Stop** lets the current delete request finish. Earlier deletions remain in effect. Shurongo cannot undo an S3 deletion.
- **S3 rename** copies one object up to 5 GB within the same bucket, checks the new object’s ETag and length, then requests deletion of the original using its original ETag. Bucket defaults can affect the new copy. If the operation stops midway, check both names before retrying. Folder rename, bucket deletion and changes through custom endpoints are unavailable.

Multi-item removal stops on the first error. Items already removed stay removed. Refresh the folder before selecting the remaining items.

Select an item and press **⌘I** to open Properties. Long paths wrap in their own field. Hover to read the full path or use **Copy path**. For names with hidden direction or control characters, **Copy escaped path** copies the visible escapes.

### Troubleshoot an S3 deletion

If a deletion fails, read the operation in the sheet. **ListObjectsV2** means Shurongo was checking the folder contents. **DeleteObject** means it requested deletion of an object. **Copy details** copies the operation, HTTP status, recognized error code and request ID when available. It excludes filenames, bucket paths, credentials and raw server messages.

- **AccessDenied** on DeleteObject — check the permissions for the affected object and the bucket policy. Shurongo uses [conditional deletes](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-deletes.html) to protect changed files. This requires both `s3:GetObject` and `s3:DeleteObject`.
- **ExpiredToken** — renew your temporary credentials and reconnect.
- **SignatureDoesNotMatch** — check the region and key pair. If they are correct, include the copied details in a private support request.
- **PreconditionFailed** — refresh and inspect the object before deciding whether to delete it.

An HTTP 403 without a recognized error code does not establish which permission or setting caused the rejection. Keep the request ID for troubleshooting. Avoid testing permissions by deleting a file you want to keep.

### Resume a transfer

**Pause** keeps confirmed progress. **Stop** ends this run and cancels automatic retries. Neither removes completed files. After relaunch, unfinished jobs wait offline. Open the original project, reconnect the original service in Files and browse to the original folder before choosing **Resume**. If a saved connection, folder, source or destination changed, review it before starting a fresh transfer.

**Remove download** works offline for stopped, paused or failed S3 and SFTP downloads. It deletes only verified temporary files for that job and clears the transfer. You lose the ability to resume it. Completed files and folders stay on your Mac. The Files transfer bar also offers shortcuts to Finder, errors and Transfers.

For uploads, **Discard** requests removal of the job’s remote partials or cancellation of an incomplete S3 multipart upload. If cleanup is pending, reconnect and choose **Retry cleanup**. For a discarded SFTP upload whose server is unavailable, **Remove from list** archives the local transfer record and releases the source. Remote partial files may remain. To keep cleanup available, choose **Details → Unlock source** instead. Later cleanup may require restoring the unchanged originals to their original location.

### Create and edit text files

Choose **New → New file** in the destination pane. Enter a name, type or paste plain text, and press **⌘S**. Local and SFTP files start with owner-only access (0600). New S3 objects use the bucket’s access rules. To edit an existing S3 object, download a local copy.

Double-click a local or SFTP file to edit UTF-8 text up to 1 MB. For local dotfiles like `.env`, enable **Show hidden files** in the sort menu. Use the line numbers and the line and column display to locate a reported error. Wrapped text keeps its original line number. Click the magnifying glass or press **⌘F** to search. The built-in editor keeps unsaved text in memory. Close the window to discard your draft. The transfer arrows still open copy review.

For **Open With**, right-click the file and choose a trusted editor. This creates a private temporary copy on your Mac. Save and close that copy in the other app, then click **Review changes** in Shurongo. Check the contents and press **⌘S** to save back. Shurongo removes its working copy on import or discard. A crash may leave temporary files and other apps may keep backups. Use the built-in editor for secrets.

Saving checks the original again and stages a replacement beside it. If the original changed, keep your draft open and reopen the original separately to compare. Avoid simultaneous writers. Another write can still race the final rename. SFTP replacement requires the OpenSSH atomic rename extension and matching ownership. It preserves ordinary Unix permission bits, including execute bits. SFTP v3 cannot preserve special ACLs, extended attributes or hard-link relationships. Use server-specific tools for files that depend on them.

### Transfer verification and cost

- **SFTP transfers** need read access even for uploads. Shurongo reads the source before downloading and checks a private staged upload before renaming it. The progress bar tracks file bytes. When it fills, wait for verification to finish before disconnecting.
- Open **Transfer details** to see payload and extra verification reads separately. An uninterrupted 10 GB transfer between your Mac and SFTP normally moves about 20 GB of file data. If you resume after 6 GB, checking those saved bytes adds another 6 GB of traffic. The percentage beside the check shows how far it has progressed.
- Shurongo adjusts the number of simultaneous S3 download requests automatically. Speed and time remaining use about six seconds of recent progress to smooth out bursts.
- During an S3 download, the progress bar includes bytes still arriving or waiting for an earlier part. Open **Details** to compare **Receiving** with **Saved**. Shurongo saves consecutive blocks in order. After a pause or restart, it continues from the saved position, so the percentage can drop.
- S3 downloads check the object version on each request. Local SHA-256 checks protect saved partials. This does not independently authenticate the source. Large S3 uploads use 8 MiB parts and require support for checksums, listing parts and conditional completion. Interrupted uploads can incur storage charges. Check your bucket’s multipart lifecycle settings.
- Recoverable interruptions get up to three retries with delays around one, two and four seconds. Longer server wait requests can require manual retry. Check permissions, space and changed files if a job needs review.

- Standalone SFTP entries use the system SSH client with strict known-host checking, batch authentication and SFTP v3. Choose an SSH identity or use OpenSSH configuration. Set a custom port in the connection editor. The list shows regular files and directories with mode information.
- S3 works without AWS CLI. Shurongo uses URLSession and CryptoKit to sign and send HTTPS requests. Enter keys in Connections or select an existing static-key profile. Temporary keys require their session token. SSO, role assumption and external credential helpers are unsupported. A profile requiring one of these may need temporary keys after upgrading.
- The native client lists buckets and object prefixes, follows pagination, downloads files and uploads with an overwrite guard. Resumable uploads from this Mac support up to 10,000 parts. Checkpoints require a service that can list part checksums.
- For an S3-compatible service, expand the advanced settings under **Access keys**, enter a trusted HTTPS endpoint without a path and set the signing region. Use keys issued specifically by that provider. The client uses path-style addressing for these servers. The provider must support the requested operations and conditional writes.
- Automated tests use synthetic data and an injected transport. AWS, third-party endpoints and Keychain prompts still need live verification.
- Use disposable data during evaluation. Recovery of individual files copied between two remote services or two local folders can require a fresh review.
- The smoke suite uses temporary files and the local macOS SFTP server over pipes. It tests S3 parsing with fixtures and makes no cloud requests.

The bundled xterm.js renderer and FitAddon come from the locally cached Playwright trace viewer, with an adapted module wrapper. See [MIT license](../Terminal/LICENSE).

## Terminal workspace

After a failed or disconnected SSH session, use the reconnect control in its pane. When the shell has reported a matching absolute location, choose **Reconnect normally** or the last reported folder. A missing directory falls back to the login directory. The app opens a new login without replaying commands. A normal shell exit still closes its tab.

- Click **+** in the tab bar or beside **Terminals** for a new local tab. It uses the active local shell’s last detected folder. From an SSH tab, it opens locally in your home folder. Click the arrow beside **+** to choose **Local zsh** for your usual login shell, **Studio** for the bundled profile or a saved SSH host for a new remote tab. Search by name, address or group. The picker follows the Connections sort order. Use ↑ and ↓ to select a result and Return to open it. File-only S3 and SFTP hosts are in Files.
- **⌘T** opens the default local profile. **⌥⌘T** opens Studio. In **Terminal Settings → Studio & SSH**, choose **My zsh** for new native Studio shells to load your login files, plugins and history. Choose **Built-in** for the Studio prompt, hints and shortcuts below. Switching profiles leaves existing shells alone. With **My zsh**, your plugins control completion and history. Selecting output by command requires shell integration.
- In Studio, press **Tab** to complete a command or path. With multiple matches, **Tab** and **Shift-Tab** cycle through the list. **Return** accepts the highlighted match without running the command. **Control-G** cancels the menu. Press **→** at the end of the line to accept a gray hint.
- Type part of a command and use **↑** or **↓** to recall commands starting with that text. **Control-R** searches anywhere in the current shell’s history. For a fuzzy match, type a few letters and press **Control-X**, then **Control-R**. For example, `t3wk` recalls `tail -n 3 logs/worker.log`. Review the line before running it. This searches the last 500 entries and offers up to 40 single-line matches. A space at the beginning of a command excludes it.
- Try **Tab** after `git statu`, `docker compose lo`, `npm run ` or `php artisan route`. Studio uses system Git completions, common subcommands and simple script names from a local package.json up to 512 KiB. It does not start Docker or boot Laravel to look up commands. Project-specific Artisan extensions need your own zsh setup.
- In a live local Studio shell, **Command-click** a visible file path such as `src/worker.swift:42` to reveal it in Finder. The file must be in the current folder or one of its subfolders. This action skips persistent sessions, SSH tabs, hidden link targets and paths outside that folder.
- Built-in Studio keeps history in memory for that shell. By default, inline hints use built-in commands and project filenames. In **Terminal Settings → Studio & SSH**, turn on **Include recent commands from this session** to suggest matches from the last 50 entries in new Studio shells. Arguments can appear on screen. A leading space excludes a command from hints. This does not hide terminal output or erase a persistent session’s replay buffer.
- Studio uses native macOS input with Metal when available. **⇧⌘O** selects the most recent command output. **⌘C** copies it. Use **⌥⌘↑** or **⌥⌘↓** to move between prompts. Programs that take over the screen may not emit command boundaries.
- Studio asks before pasting several lines or removing hidden control characters. Check the destination and cancel if the preview is incomplete.
- In a project, **⌘J** lets you keep a specific inserted draft on this Mac. **Clear saved** removes that project’s saved drafts. Shurongo keeps up to 40 in plain text. Never include credentials. A leading space prevents saving. SSH history stays on the server.
- For a disposable local job, try **Workspace → New Persistent Studio**. Read [how to detach, resume and end it](Persistent-Terminals.md) first. Any process under the same Mac account can control persistent shells.
- If a connected SSH session exits with status 255, the tab shows **SSH interrupted**. Use the reconnect arrow for a new shell or the folder action for the last folder reported by the server. The latter requires a known host key. A new login cannot recover a terminated remote process. No commands are replayed.
- Local, Studio and SSH panes share a compact header and matching margins. Your ordinary local and remote shells keep their own prompts. Studio shows the folder in the header. The built-in prompt shows elapsed time and a checkmark or exit status after each command. Choose **Two lines · Git** in Terminal settings to include the folder and branch in the prompt of new Studio shells.
- Shurongo groups Bangla text so vowel signs and conjuncts can be drawn together. A shell’s line editor may still show some Unicode joiners as codes while typing.

- Press **Control-Tab** or **Control-Shift-Tab** to cycle through terminals. Click either tab in a split to focus its pane. The outline shows which pane is active.
- Use the split menu to add a local or Studio shell, pair an existing tab, change the arrangement or separate the panes. **⌥⌘]** focuses the other pane. **⇧⌘Return** maximizes the active pane or restores the split. Both sessions stay open.
- Change text size in one pane with **⌘=** and **⌘−**. Press **⌘0** to return to the size in Terminal Settings. The point-size menu in the pane header offers the same controls.
- Press **⌘F** to find text in the active pane. Return advances through occurrences, including repeats on one line. Use the up arrow button to go back or **Aa** to match case. Escape returns to the terminal. After scrolling up, click **Latest** to return to live output.
- Use **Reconnect** on an ended session to start a fresh process with the latest saved host settings. **Recent** lists up to 30 launches per workspace, including unsuccessful attempts. It clears when the workspace closes. Reopening a host also reapplies its original forwarding settings.
- Use **Snippets** to save and filter single-line commands. Return in the search field inserts the first match into the current pane. Check the prompt before inserting anything. Snippets are stored in plain text. Shell Tab completion is provided by the running shell.
- Open the sliders button or press **⌘,** for Terminal Settings. Choose a color theme, typeface, size, spacing, cursor style and scrollback. Appearance applies across local and SSH tabs. Reducing scrollback discards older output. Optional fonts must already be installed.
- **New connection → SSH** and **Edit** can reference an existing identity file. Other hosts can reuse the path. The private key stays on disk. The Keychain toggle opts in to OpenSSH's UseKeychain option. When off, the system SSH configuration applies.
- Each host can also request one built-in local, remote or dynamic SOCKS forward. Local and dynamic modes request a listener on this Mac’s loopback interface. Remote mode requests loopback on the SSH server, whose configuration controls the final binding. The rule starts with SSH. A binding failure can prevent login. Hover over the forwarding icon to see the requested mode and port.

### Find across sessions

1. In a terminal window, press **⇧⌘F**, choose **Workspace → Find Across Sessions**, or search for it with **⌘K**. Use **⌘F** for a single pane or the file editor.
2. Type literal text. **Aa** turns on case matching. The filter beside the count shows which sessions are included. Choose a host to search all its logins or check individual tabs. Duplicate titles include the tab number.
3. Use **↑** and **↓** in the field, then press **Return**. Shurongo focuses the source pane and selects the first occurrence. The panel stays open. Press **⇧⌘F** to return to the field or **Escape** in the panel to close it.
4. For live results, choose **Follow**. You can also select a single-line ID and press **⇧⌘L** or choose **Follow across sessions** in the terminal footer. This starts a new, case-insensitive search across all open terminals in this workspace. Characters such as `*` and `[` are literal. Blank selections and queries over 512 UTF-16 units are excluded.
5. Scroll up to read. Choose the new-match count to return to the latest line. **Pause** leaves terminals running. **Resume** checks retained output for missed matches. Editing the text, case or scope returns to a snapshot. Choose **Follow** again when ready.

Existing results appear in tab and buffer order. New lines appear in arrival order. A wrapped line counts once even if the text occurs twice. A service must print the same ID for a match to appear. Only the normal buffer is searched. Returning from a full-screen editor resumes that pane. Files, Activity, background tunnels and other windows are excluded.

The panel keeps up to 500 results with 240 UTF-16 units per excerpt. Older output can expire. If a target changes, use **Search again**. Closing or clearing a source removes its matches. New and reconnected sessions need explicit inclusion. Clear the field or close the panel to discard the query and results. Use care when sharing your screen.

## Saved file connections

Choose **Connections → New connection → Amazon S3** or **SFTP**. Name and save the connection. Click its name to open the folder on the right side of Files. Filter by service or favorites. Existing connections from Vault appear here automatically.

For S3, paste a folder address like `s3://example-bucket/Team/Reports/`. You can also paste a simple `aws s3 ls` command. Shurongo parses the address without executing the pasted command. Choose an existing AWS profile or enter access keys. **Check identity** contacts AWS STS to show the account number. It does not validate bucket permissions. **Save** alone makes no remote request.

Connection names, profile names, addresses and regions are local preferences. AWS keys supplied in Connections are stored separately in macOS Keychain. **Files → location menu → Amazon S3** supports one-time use without saving keys to Keychain. Pasting export lines is optional and leaves the clipboard unchanged. Temporary credentials must be replaced when expired. Removing a shortcut deletes its saved key entry but does not revoke AWS access or clear already open panes. Switch those panes to a local folder or quit Shurongo to end use.

## About and updates

Open **Help → About Shurongo** to see the installed version, project and license. Choose **Shurongo → Check for Updates** to check immediately or turn off automatic checks. Beta builds include newer betas and stable releases. Stable builds only suggest stable releases.

By default, Shurongo checks daily while active and opens Software Update once for each new version. Close the window to leave the update in the sidebar. **Remind Me Later** brings the window back after 24 hours. **Skip Version** hides this release until a newer one arrives. Manual checks still show a skipped release.

Shurongo checks a small file called `updates.json` on its website. No GitHub login, API token or Homebrew command is needed. If the website is unavailable, Shurongo keeps the last known result and retries after 5 minutes, then 15 minutes, then hourly while active. The site may request a longer wait. You can also choose **Try Again** or **View releases on GitHub**.

Choose **Update Now** to download the signed release from GitHub in the background. The sidebar shows progress and reopens Software Update. All official installations use the same installer, including copies originally installed with Homebrew. Check **About Shurongo** for the installed version. Homebrew lists the version and build together. After an in-app update, a matching Homebrew 7 receipt refreshes on the next upgrade check. A dry run previews changes without refreshing the receipt.

Keep Shurongo open until you’re ready to install. Save edits, finish transfers and shares, and close active sessions and tunnels. Choose **Install & Restart** when the checklist clears. An installer window shows progress and reopens Shurongo. If macOS prevents an update, use the release page and check your Applications folder permissions. A manually built app without the release key links to the GitHub download.
