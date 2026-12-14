# Shurongo user guide

## First launch

Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose **System Settings → Privacy & Security → Open Anyway** next to Shurongo. Confirm when prompted.

This beta is ad hoc signed and hasn’t been notarized by Apple. If macOS reports malware or damage, stop. [Apple’s first-launch guide](https://support.apple.com/en-us/102445) explains the alerts.

## Connections

Shurongo opens on **Connections**. **Quick SSH** accepts an SSH alias or an address like `alex@example.org:2222`. Choose **New connection → SSH** to save a host. Paste an address into the host field to fill in the username and port, or enter them separately. SFTP also supports a custom port. Choose a saved SSH identity or use OpenSSH configuration for keys and jump hosts. Never enter secrets in host fields. OpenSSH handles authentication interactively. Verify new host fingerprints through a trusted channel.

Click the magnifying glass beside the filters or press **⌘F** to filter saved connections. Press **Esc** or click **Done** to clear the search and return to your Quick SSH draft. **⌘K** searches across the app.

Use **Save & Connect** to start a session. Opening an active host focuses its terminal. A clean shell exit closes a temporary tab. Saved project terminals stay in their split, ready to reconnect. **Disconnect** keeps the terminal visible, and **Reconnect** starts a fresh session with the latest saved settings.

Click the icon beside **Account** or choose **Workspace → Appearance**. The sun selects Light, the moon selects Dark and the display follows macOS. Choose **Clean** or **Paper** for light mode and **Midnight**, **Graphite**, **Lagoon** or **Ember** for dark mode. Picking a theme fixes the appearance. To follow macOS, choose your preferred light and dark themes in turn, then select **System**. Shurongo remembers both choices.

Fresh installations start on System. An existing theme selection is preserved when you update. Open editors and terminals using the Workspace palette follow the change. An explicit terminal palette takes precedence.

For interactive SSH, file sessions opened from SSH hosts and background tunnels, Shurongo sets a 15-second connection timeout and sends keepalives after 30 seconds of inactivity with a limit of three unanswered probes. To detect successful login, it enables `PermitLocalCommand` and replaces any configured `LocalCommand` for that invocation with a local echo of a random session marker. Your SSH configuration file stays unchanged.

On first successful login to a saved SSH host, Shurongo uses a private OpenSSH control socket for a second channel on the same connection. This overrides the control socket and persistence settings for that session. It runs `uname -s && grep '^ID=' /etc/os-release || ver`, saves a recognized system label locally, and shows a badge beside the connection. If the check fails, the host keeps its SSH icon and the app can retry on the next connection. Under **Advanced options**, you can disable detection or clear the result to detect again. Quick connections skip detection.

## Projects

Choose **Projects → New project** to arrange local shells and saved SSH hosts without opening a connection. Add two terminals, choose **Split** on one row, select the other tab, then pick **Stacked** or **Side by side**. Click a pane in the preview to focus it first. Choose **Files → Add location** for each S3 bucket, SFTP server or local folder and add saved rules under **Port forwarding**. **Save layout** starts with the current workspace.

In **Overview → Start workspace**, select the saved terminals and tunnels to start together. Production terminals, SSH hosts with attached forwards and tunnels require explicit selection. Review the targets and click **Start selected**. Authenticate in each session as needed. **Resume** returns to the last active terminal. Click the play icon beside it to start more sessions. Open SFTP and S3 locations separately from **File locations**.

The power icon beside a connected SSH terminal asks before disconnecting that session. Its attached SSH forwards end with it. Separate tunnels, file tabs and transfers keep running. Closing a saved terminal or typing `exit` leaves the saved slot in place. Choose **•••** beside the project name for **Edit project** or **Close project**. Removing a terminal from the saved layout leaves an active shell open as a temporary tab.

Search by project name with ⌘K. Projects open disconnected in the current window. Click the workspace name at the top left to switch between projects and **General**, where independent tabs live. Returning to an open project resumes its existing sessions. Choose **Overview** to open a file location, start or stop a tunnel, or connect a terminal. For a separate disconnected layout, ⌘-click a project or right-click and choose **Open in New Window**. **Close project** keeps the layout saved. To delete the layout, close it in every window and choose **Projects → ••• → Delete saved project**. Use **⇧⌘T** to reopen a closed tab for review. See [Project workspaces](Beta9-Projects.md) for recovery and backup details.

An SSH host’s **Environment** label applies to new sessions. **Production** enables confirmation for multiline pastes by default. Check the target and contents before you paste. Use **Terminal Settings** to change the confirmation preference.

## Account and backups

**Account** (⌘7) at the bottom of the sidebar can save and restore encrypted connection files without sign-in. Configured builds also offer optional Google and email accounts for manual online backups. Keep the backup password separate from your sign-in password. See [Accounts and backups](Accounts.md) for what transfers and how to restore it.

## Organize connections

Choose **New connection** (⇧⌘N) and select SSH, SFTP or Amazon S3. Use the list and card buttons beside **New connection** to switch layouts. Shurongo remembers your selection. Click a name to connect. The folder icon opens the file browser and the terminal icon opens a shell.

Press **⌘K** or choose **Search** below the workspace name. Search by name, group, service, address or port. Use the arrow keys and Return to run a command, or Escape to close.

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

Recording starts enabled. The sliders button lets you pause recording or clear all events. Shurongo keeps the latest 500 events in a local JSON file at `~/Library/Application Support/Shurongo/Activity/events.json`. This history can be edited or cleared by the Mac account owner. It only covers actions recorded by Shurongo. Terminal commands and output, raw errors, credentials, filenames and paths are excluded. Previously exported files remain when the log is cleared.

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

To reuse a tunnel, open **Port forwarding**, right-click its row and choose **Duplicate tunnel**. You can leave the original running. Review the suggested listening port and destination, then choose **Save copy** or **Save & Start**. Duplicating a rule under **Starts with SSH login** creates an independent tunnel through the same host.

1. From a saved SSH host’s **…** menu, choose **Create database tunnel**. Alternatively, use **Port forwarding → New tunnel**. Choose a saved host or enter an SSH server address, optional user, port and identity. With no saved hosts, the address fields appear automatically. An entered server is stored only within the tunnel.
2. Choose the database preset. For PostgreSQL, enter the database address reachable from the SSH host and its port (usually 5432). Use `localhost` only if the database is on that host.
3. Choose **Save & Start** and complete SSH login. Check **Port forwarding** for host verification and password prompts. For a saved tunnel, click the play icon. Hover over an action to see its name and target. Background tunnels use their own SSH process with `-N -T` and no connection sharing. They do not request a remote shell. Keep the workspace open unless you enable **Keep running after window closes**.
4. In the database client, use the displayed local address, for example `127.0.0.1` and port `15432`, with the database’s own credentials. In **Port forwarding**, search by server, destination or port. Choose **Active** to see running and starting tunnels. Click the copy icon beside the local address. Click **Stop** on its row to end forwarding.

Each SSH tunnel needs a server reachable from this Mac. You can connect directly with your database client if the database is already reachable and your environment permits that. Multiple tunnels can use the same login and different local ports. Shurongo suggests ports that avoid other saved rules. For local and SOCKS forwards, the editor also checks whether the Mac port is in use. Click the suggested alternative to switch. The check does not reserve a port. The SSH server determines whether a remote port is available. Tunnel sessions use their own rule in place of the host’s built-in rule. Ordinary SSH logins keep their original settings. **Custom** offers local, remote and SOCKS forwarding. SSH connection status does not verify database availability.

### Keep a tunnel running

In **Port forwarding**, edit a stopped tunnel and choose the options you need. Saved tunnels share one running instance across all windows. You can also use **⌘K** to find and start one. Stop it before editing. A duplicate gets a new ID and starts stopped.

- **Keep running after window closes** leaves this tunnel in the Mac menu bar when the window that started it closes. Otherwise closing that window stops it. An unfinished interactive login needs a window. Forwards attached to a terminal always end with that terminal.
- **Pin to menu bar** keeps a shortcut available even while stopped. For a pinned rule with background operation off, the menu offers to keep just this run active until quit. Choose **Show in Shurongo** and **Retry** for interactive login or fingerprint review. Check any new fingerprint with the server administrator.
- **Reconnect after network loss** applies only to an established SSH connection. Once the network returns, retries use the same address after approximately 2, 5, 10, 20 and 30 seconds. A busy port, changed host, authentication failure or exhausted retries requires your attention. Reconnect your database client and check interrupted transactions separately.
- **Stop** cancels any scheduled retries and checks. Quitting ends all tunnels. Cancelling Quit keeps them running. Launching the app starts none. Stop active and retrying tunnels before installing an update.

These choices are local to this Mac and default to off. Encrypted connection backups exclude tunnel rules and their settings.

### Check a MySQL destination

For a local forward, select **MySQL** under **Manual destination check**, save and start the tunnel. Choosing a database port alone leaves checks off. Click the waveform icon in Port forwarding or select **Check MySQL** in the menu bar to read one Classic Protocol greeting. Check the timestamp before relying on a result. Sleep, disconnect and edits clear the result.

**Connected** describes SSH. A MySQL reply indicates that a service answered with a greeting. It cannot verify server identity, permissions or queries. A server error, timeout, closed connection or unrecognized reply leaves SSH running. The three-second check sends no credentials or SQL. A server may log an incomplete handshake, so checks only run on request.


## Terminal

Press Command-T for a local login shell. Each session runs in its own pseudo-terminal. Switching to Connections or Files keeps sessions alive. Closing the window ends them.

## Files

If a saved S3 host cannot open its Keychain item, check the macOS error shown and choose **Retry**. For a temporary connection, choose **Enter keys → Connect once**. This keeps the stored item and saved host unchanged. Only enable **Save replacement keys in macOS Keychain** if you intend to change the stored credentials. Check the displayed server before entering keys. The Keychain status number can be shared for troubleshooting. Never share keys or tokens.

For a password-only SFTP account, choose **Connections → New connection → SFTP → Password**. Enter the server address, port (usually 22), username and password. Leave Remote folder blank for the server home directory. Local folder can point to a folder on your Mac, such as `~/Downloads`. It opens in the opposite pane if that pane is local and idle. Choose **Save & Connect** and verify the fingerprint with the server administrator before trusting a new server. SFTP does not need a web URL or shell access. FTP and FTPS are separate protocols and are unsupported.

**Remember password in macOS Keychain** is optional. Without it, Save stores only the connection settings. Save & Connect uses the typed password once. A blank password prompts in Files. For a one-time connection, choose **SFTP server…** from either pane’s location menu. Password mode connects directly to the address you enter. Use **SSH key or agent** for SSH configuration aliases and jump hosts.

When you reopen a saved SFTP host, Shurongo offers the stored password once for a recognized password prompt. Verification codes and other challenges stay interactive. If the server asks for the password again, enter the new one and select **Update saved password after sign-in** to replace the Keychain item only after successful login. If Keychain is unavailable, unlock it or edit the host to replace the password.

Each file pane shows modification dates and times in your Mac’s time zone when available. Use the sort menu to choose **Newest first** or **Oldest first**, or turn off **Show dates** for compact rows. Right-click a file or folder and choose **Properties**, press **⌘I** with one row selected, or click the info button in the footer. The sheet uses the current listing. Refresh the folder to see changes. S3 folder prefixes have no modification date.

On an SSH connection, the folder icon opens SFTP in the right pane. The terminal icon starts a shell separately. In Files, choose **Locations** for project shortcuts. Choose **Open in left pane** or **Open in right pane** to browse a saved connection, SSH host or one-time connection. The **+** beside Locations opens another pair of panes in this workspace. Opening Files alone does not sign in to a remote host.

For a saved SSH host, Shurongo uses its username, port, identity and SSH configuration for an independent file connection. It requests no remote shell and disables forwarding for this connection. Verify fingerprints and answer authentication prompts in the pane. The server must allow SFTP. Folder navigation and transfers share a private SSH control socket. Disconnect releases the pane’s connection while an ongoing transfer can keep it alive until finished.

Under **Connections → … → Edit → Starting folders**, set separate absolute paths for **Files · SFTP** and **Terminal · SSH**. Blank fields keep server defaults. Setting a terminal path runs a quoted directory change and starts a login shell on a Unix server. Leave this blank on restricted shells, non-Unix systems or hosts with a configured remote command. Changes apply on the next connection.

Use the eject icon beside the path in either SFTP or S3 pane to cancel its listing and return to its previous local folder. This clears pane navigation history. Saved hosts, active SSH tabs, tunnels, and queued or running transfers are separate. Use **Transfers** to stop a copy.

1. Use the location menu at the top of each pane to choose a local folder, an SFTP server or an S3 bucket. The separate terminal button opens a shell tab or focuses the host’s existing session.
2. Choose **New → New folder** on the destination side. The dialog shows where the folder will be created. Leave **Open after creating** on to go straight into it. For S3, open a bucket first. Creating a folder writes an empty object whose key ends in a slash.
3. Check individual files, Command-click to toggle them, or Shift-click to select a range. Click the checklist at the bottom of the pane or press **⌘A** with the file list focused to select every file matching the current filter. Folders and their contents are excluded. Use the bottom transfer button or drag the selection to the other pane. You can also drag files from one Finder folder onto either file list. The open folder is the destination, even when you drop on a folder row. Open an S3 bucket first. Review the names and destination before confirming. Drops copy the files and leave the originals in place. Folders and symbolic links are excluded from Finder drops, and a mixed batch is rejected in full.
4. Review the filenames and destination. For downloads, use **Change save folder** to choose or create a local folder. **Keep both** suggests a unique name. **Skip existing** skips conflicts in a batch. **Replace** requires confirmation and is available for existing regular local files. Shurongo checks the original file’s identity and metadata again before renaming the finished download into place.
5. Browse Files, use Connections or switch to a shell while the queue runs. Use the sidebar progress indicator to return to Files. Select more files and use **Queue** to add another batch. Each batch keeps its own destination. **Show in Finder** reveals the last successful local copy.

### Create and edit text files

Choose **New → New file** in the destination pane. Enter a name, type or paste plain text, and press **⌘S**. Local and SFTP files start with owner-only access (0600). New S3 objects use the bucket’s access rules. To edit an existing S3 object, download a local copy.

Double-click a local or SFTP file to edit UTF-8 text up to 1 MB. For local dotfiles like `.env`, enable **Show hidden files** in the sort menu. Use the line numbers and the line and column display to locate a reported error. Wrapped text keeps its original line number. Click the magnifying glass or press **⌘F** to search. The built-in editor keeps unsaved text in memory. Close the window to discard your draft. The transfer arrows still open copy review.

For **Open With**, right-click the file and choose a trusted editor. This creates a private temporary copy on your Mac. Save and close that copy in the other app, then click **Review changes** in Shurongo. Check the contents and press **⌘S** to save back. Shurongo removes its working copy on import or discard. A crash may leave temporary files and other apps may keep backups. Use the built-in editor for secrets.

Saving checks the original again and stages a replacement beside it. If the original changed, keep your draft open and reopen the original separately to compare. Avoid simultaneous writers. Another write can still race the final rename. SFTP replacement requires the OpenSSH atomic rename extension and matching ownership. It preserves ordinary Unix permission bits, including execute bits. SFTP v3 cannot preserve special ACLs, extended attributes or hard-link relationships. Use server-specific tools for files that depend on them.

### S3 downloads to this Mac

- Choose **Parallel requests** in the download review. The default is eight, with options for one, four or twelve. Up to four files can run at once and share the request limit. With spare connections, AWS objects of at least 32 MiB with an ETag use parallel ranges. Shurongo sizes each range from 8 to 32 MiB based on the file size and request limit. For example, a 900 MiB file uses 48 requests with the default eight slots, before any retries. This can increase GET request counts. Custom endpoints use whole-file requests. A listed ETag is sent with If-Match. Each range must match the ETag, expected byte offsets and length. The completed file is checked against its listed size when available.
- The pause and play icons control the active batch while the app stays open. The stop icon cancels its requests, discards unfinished downloads and continues with the next queued batch. Open **Queue → Stop all** to also clear waiting batches. Completed files stay in place. Temporary network and server failures get up to two retries. **Retry failed** starts failed S3 downloads again.
- Other transfer types run one file at a time. **Stop after file** allows the active file to finish.

- Standalone SFTP entries use the system SSH client with strict known-host checking, batch authentication and SFTP v3. Choose an SSH identity or use OpenSSH configuration. Set a custom port in the connection editor. The list shows regular files and directories with mode information.
- S3 works without AWS CLI. Shurongo uses URLSession and CryptoKit to sign and send HTTPS requests. Enter keys in Connections or select an existing static-key profile. Temporary keys require their session token. SSO, role assumption and external credential helpers are unsupported. A profile requiring one of these may need temporary keys after upgrading.
- The native client lists buckets and object prefixes, follows pagination, downloads files and uploads with an overwrite guard. Files above 16 MiB use sequential multipart upload with up to 10,000 parts. After a failure it attempts to abort the upload. It cannot resume after a restart.
- For an S3-compatible service, expand the advanced settings under **Access keys**, enter a trusted HTTPS endpoint without a path and set the signing region. Use keys issued specifically by that provider. The client uses path-style addressing for these servers. The provider must support the requested operations and conditional writes.
- Automated tests use synthetic data and an injected transport. AWS, third-party endpoints and Keychain prompts still need live verification.
- Copies use temporary storage for remote sources. Uploads and ordinary copies refuse existing targets. An interrupted SFTP upload may leave a partial file. The queue is in memory. Restart recovery, recursive directory copy and independent checksum verification are unavailable. Use disposable data during evaluation.
- The smoke suite uses temporary files and the local macOS SFTP server over pipes. It tests S3 parsing with fixtures and makes no cloud requests.

The bundled xterm.js renderer and FitAddon come from the locally cached Playwright trace viewer, with an adapted module wrapper. See [MIT license](../Terminal/LICENSE).

## Terminal workspace

- Click **+** in the tab bar or next to Sessions. Choose **Local zsh** for your usual login shell, **Studio** for the bundled profile or a saved SSH host for a new remote tab. Search by name, address or group. The picker follows the Connections sort order. Use ↑ and ↓ to select a result and Return to open it. File-only S3 and SFTP hosts are in Files.
- **⌘T** opens the default local profile. **⌥⌘T** always opens Studio. Studio is a separate interactive zsh profile that skips personal startup files. It keeps command history in memory for the current session. Use Tab to complete commands and paths. Inline hints come from a small built-in list. Press → at the end of a line to accept a hint without running it.
- Studio’s two-line prompt shows the current folder, Git branch in ordinary checkouts, nonzero exit status and elapsed time for commands lasting at least two seconds. The compact option uses one line. Studio settings apply to new local shells. SSH hosts retain their own shell configuration.

- Press **Control-Tab** or **Control-Shift-Tab** to cycle through terminals. Click either tab in a split to focus its pane. The outline shows which pane is active.
- Use the split menu to add a local or Studio shell, pair an existing tab, change the arrangement or separate the panes. **⌥⌘]** focuses the other pane. **⇧⌘Return** maximizes the active pane or restores the split. Both sessions stay open.
- Change text size in one pane with **⌘=** and **⌘−**. Press **⌘0** to return to the size in Terminal Settings. The point-size menu at the bottom of each pane offers the same controls.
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

If GitHub’s release list is unavailable, Shurongo checks the public Homebrew cask for a newer version. If neither source can confirm the result, automatic checks retry after 5 minutes, then 15 minutes, then hourly while active. GitHub may request a longer wait. You can also choose **Try Again** or **View releases on GitHub**.

Choose **Update Now** to download in the background. The sidebar shows progress and reopens Software Update. Homebrew checks the installed tap and fetches the matching cask. Official ZIP installations verify a publisher signature. If the tap is behind GitHub, try again later. To update manually with Homebrew, finish your work, quit Shurongo and run `brew upgrade --cask ponickkhan/tap/shurongo`.

Keep Shurongo open until you’re ready to install. Save edits, finish transfers and shares, and close active sessions and tunnels. Choose **Install & Restart** when the checklist clears. An installer window shows progress and reopens Shurongo. If macOS prevents an update, use the release page and check your Applications folder permissions. A manually built app without the release key links to the GitHub download.
