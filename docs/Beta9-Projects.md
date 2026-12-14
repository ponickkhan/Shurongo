# Project workspaces · Beta 9 preview

## Create a project without connecting

1. Choose **Projects → New project**, or press **⌘K** and search for **New project**. Enter a name. Use the pin to keep the project at the top of the library.
2. Under **Terminals**, click saved SSH hosts, **Local** or **Studio** to add tabs. You can add the same host twice. Use a local tab’s **•••** menu to choose a starting directory.
3. Click **Split** on a tab and choose a partner. Choose **Stacked** or **Side by side** for the workspace. Click the pane to focus first in the preview. Drag rows to reorder or use **••• → Move up** or **Move down**. Use **Separate panes** to undo a split.
4. In **Files**, choose **Add location** for each local folder, saved SFTP server, SSH host or Amazon S3 account. Use the same account more than once for different folders. Paste an S3 address into **Bucket** to fill both fields. Leave both fields empty for all buckets. For SFTP, enter an absolute path or a dot for home.
5. Under **Port forwarding**, choose **Add to project** for the rules you need. Save new rules from the main **Port forwarding** page first.
6. Click **Save project**. A project needs at least one terminal, folder or tunnel. To start with the workspace you have open, use **⌘K → Save layout as project**. Review the tabs, file locations and tunnels. **Save a copy** keeps the original layout.

## Reopen and manage

Open **Projects** to see **Open in this window** and **Saved projects**. Search by project or connection name. Select a project to open **Overview**. Nothing connects automatically. The menu beside the project name includes **Edit project**, **Save current layout** and **Close project**.

For example, save API and Worker in a split, a Studio tab, two S3 locations and a database tunnel. **Start workspace** lets you choose terminals and tunnels in one review. Production terminals, terminals with SSH port forwarding and all tunnels start unchecked. **Start selected** checks each saved target again before launch. Authentication still happens separately. **Resume** returns to the last active terminal. Use the play icon beside it to review additional sessions. File locations open separately on demand.

Click the power icon on a connected SSH pane to disconnect just that session. Its attached forwards end with it. Separate tunnels, file panes and transfers stay open. Disconnecting, closing a saved tab or typing `exit` preserves the slot and split. Reconnecting starts a fresh process. Switch projects to keep work running. Quitting ends the processes and reopening restores the saved layout without replaying commands.

- **Terminals** — Select a pane to connect, open a local shell or return to a running session. The eye opens a review for an attached forward. The arrow in a split header shows both panes without starting either one. Hover over an icon to see its action.
- **File locations** — Select a folder to open it or return to its existing tab. The folder name, account and path distinguish locations on the same server. Opening a new location preserves an occupied remote pane in its own tab. Right-click a location to choose a specific pane instead.
- **Port forwarding** — Use the play and stop icons to control a tunnel from Overview. When the project has saved tunnel shortcuts, the sidebar opens **This project**. Choose **All tunnels** for the full library. A shared listener can serve multiple projects. Stopping one owned elsewhere asks for confirmation.

Use the workspace name at the top left to switch between **General**, open projects and saved projects. **Overview** returns to the active project’s starting page. **All projects** opens the library. Background terminals, transfers and tunnels continue. ⌘-click a project to open an independent copy of its saved layout.

### Work with several file connections

1. Open an S3 shortcut from **Overview**. Choose **Files → +** for another pair of panes.
2. Choose **Locations** for a project shortcut, or **Open in left pane** or **Open in right pane** for a saved server or one-time login. To work with SFTP and S3 side by side, open them in opposite panes of the same tab.
3. Use the tab strip to switch. Each tab keeps its folders, selection and filters. The transfer queue belongs to the workspace. **Disconnect** returns one pane to your Mac. Closing a file tab closes its two panes and preserves active transfers.

**Search** (⌘K) under the workspace name finds project locations, connections and commands. **Account** (⌘7) stays at the bottom of the sidebar. The icon beside Account opens appearance controls, terminal settings and the guide. It shows a sun for Light, a moon for Dark or a display for System.

### Close, remove or delete

- **Close project** ends this workspace and keeps its layout saved. Closing from Overview returns to Projects. Active work triggers a confirmation. Save layout changes before closing. Closing the native window ends all its workspaces. Connected tunnels with **Keep running** enabled stay in the menu bar. A separate editor can keep a file connection alive.
- **Edit project → Files → Remove shortcut** and **Edit project → Port forwarding → Remove from project** unlink items when you save. Open file panes, running tunnels, files and saved rules are unaffected. Shortcuts update across open windows. The edited window adopts the saved terminal arrangement immediately. Removed live terminals become temporary tabs. Other windows keep their own terminal arrangement until reopened.
- **Delete saved project** removes the saved layout only. Close the project in all windows, then choose **Projects → ••• → Delete saved project** and confirm. Your saved connections, credentials, files and tunnel rules are unchanged.
- Use **•••** to edit, pin, rename or duplicate a project.
- **Review connections** flags missing or changed references. Replace a missing host explicitly. For a file location, select a replacement and review its configured starting folder. For a tunnel, remove the missing rule and select a saved one. Save changes before reopening. Unsaved Quick SSH targets require a saved host to reopen.
- **⇧⌘T** reopens the last closed tab disconnected. Up to 20 closed tabs stay in memory per workspace. If its former split partner is available, the split returns.
- After an unexpected exit, Shurongo offers the last saved projects for review. No terminal output or commands are replayed. Unsaved windows, transfers and running remote processes cannot be recovered this way.

## Environments and folder handoff

Choose an environment in the SSH host editor. New sessions use the label. **Production** prompts on a paste containing a line break, including a trailing return. The default action cancels. Change this in **Terminal Settings**. An unlabelled host has no production warning. Check the destination regardless of its label.

In an SFTP pane, the terminal button opens a separate SSH login at that path with forwarding disabled. This needs a Unix shell, access to the same path and separate authentication. A restricted SFTP server may not support shell access. Login scripts can change directories.

In a connected SSH terminal, open the folder menu for SFTP. A shell that reports its directory via OSC 7 with the matching host name adds a **Browse reported folder** option. Check the path before choosing it. Shell output is untrusted. Aliases, missing reports and mismatched hostnames can leave only the configured SFTP starting folder available. The app never infers paths from a prompt or opens a reported path automatically.

## Backup and privacy

Local preferences contain the project names, saved IDs, target fingerprints, folder paths, bucket names, positions and open project IDs. Treat names and paths as sensitive. Keep secrets out of labels.

Encrypted file and online backups include project layouts, target labels and remote file bookmarks. Local paths reset to home. Temporary SSH starting paths from the SFTP terminal shortcut stay local. Credentials, route fingerprints, tunnel rules, output, commands and search queries are excluded. In **Account → Restore**, review the backup, select matching targets on this Mac or choose later. Projects with matching names are skipped. If connections arrived in the same import, attach them in the project editor after restore. See [Accounts](Accounts.md).

## Terminal navigation

Use Control-Tab and Control-Shift-Tab to move between tabs without swapping the positions of paired terminals. The active pane has an outline. Use ⌥⌘] to switch panes and ⇧⌘Return to maximize or restore the current one. Switching to another pair restores the split layout. The bottom bar provides session-specific controls and text size. The point-size adjustment lasts for that session.

Use ⌘F for individual occurrences in the current terminal, including alternate-screen applications. ⇧⌘F still searches normal scrollback by matching line. **Latest** appears when reading older output and returns to the live edge.

## Verification · 15 December 2026

- The Apple silicon preview passed strict ad hoc signature verification. The suite printed 119 PASS lines, including offline composition, reorder and focus, removal, disconnected recovery, changed targets, production paste policy, folder quoting, backup redaction, explicit mapping and repeated restore. The allowlist audit covered 134 files.
- The packaged renderer passed search, pause and resume, the four-to-six fixture, 20 detach cycles, paste and directory reports. Over 20 headless runs with eight 5,000-row sessions, p95 was 62.7 ms for the first result and 3.5 ms for live search.
- The terminal tests exercised split order, keyboard cycling and wraparound, expansion, stale responder rejection, repeat matches on a line, backward navigation, case, wide characters and wrapped rows. An alternate-screen test initially selected the preceding wide character instead of the requested letter. It passed after the renderer used the active buffer to detect wrap padding. The viewport test verified that the native bridge receives scroll state changes only when crossing the live edge.
- The new checks cover migration of earlier two-pane layouts, multiple locations on the same account, independent file tabs, cancellation before S3 unlock, S3 address parsing, shortcut edits across windows, stale shortcut rejection and deletion while open. The window model test switched 20 times between a split project and a files-only project. It verified the same pane objects, secondary focus, browser filter, right-to-left transfer direction, a simulated busy transfer, General, cancellation, background closure and independent window ownership. The AppKit responder test rejected background input and stale focus callbacks. The close guard forwarded resizing and respected an existing window delegate’s veto.
- Offscreen SwiftUI renders used disposable sample data. They covered all six themes on Overview, both split orientations, the workspace picker, Start workspace, Resume and the individual SSH disconnect controls. At a 1,000-point window width, the entire “SSH connected” label was visible with a simulated tunnel process. No session, file listing or tunnel started on restore.
- A separate offscreen run showed the connection list, filtered cards, an empty result, and the sort menus’ positions in Connections and Port forwarding at 1,000 points wide. A test-only initializer preselected one of two visible SSH rows for the partial selection toolbar. The same run rendered Files, Activity log, Light, Dark and System, and checked that macOS resolves each appearance symbol.
- The appearance tests covered migration, independent light and dark palettes across relaunch and the terminal background and search contrast mode. The folder tests checked short labels and matching names on different paths. Offscreen snapshots cannot verify active-window glass effects, hover or clicks.
- A separate PTY transport check authenticated two disposable SSH endpoints over private pipes using Studio zsh. The endpoints produced four initial matches. The API shell closed first, the worker alone received an explicit test ping and both endpoints logged cleanup. The test sent the ping directly to the PTY.
- A separate launch test used two real disposable SSH logins over private pipes and a test-only renderer substitute. The test started both in their saved split, closed and reconnected Worker, then disconnected and restarted API. The peer stayed connected each time. A repeat added a clean remote zsh exit, checked the saved layout after exit and reopened Worker from Connections. The second run logged five successful logins and five process cleanups.
- In the terminal preview the same disposable transport test verified per-session text size changes, both size limits and reset before startup. The two sessions connected, disconnected individually, reconnected and handled a clean remote exit. All five logins had corresponding process cleanups. The offscreen toolbar and footer render used the connected sessions with a substitute for the web renderer.
- Native automation failed to start. The offscreen and transport checks cannot establish which terminal receives a real key event. Hold publication pending a live check.

## Release candidate checks

- Both architectures built with optimizations. The app, updater and bundled sharing helper contain Apple silicon and Intel slices. The release suite reported 119 passes. The archive audit, strict ad hoc signature verification and disk image verification passed.
- The isolated Homebrew 7.0.21 tap passed the installation dry run, cask audit and style checks.
- The maintainer ran `Check-Share.command` outside the sandbox against the Beta 9 universal ZIP. The checksum and strict app signature checks passed. The bundled relay transferred two disposable files concurrently over loopback, and both received files matched their sources byte for byte. This test covers local transfers only.
- The light and dark workflow videos use sample SwiftUI views, with captions and visual highlights. Each runs for 28 seconds. The staged page passed local WebKit checks at 320, 390, 760, 1100 and 1440 points, including the embedded screenshot and direct download link without JavaScript.

## Remaining live walkthrough

Use only disposable connections and an isolated profile. In Connections, type an SSH draft, press ⌘F, filter by name and press Return. Verify no connection starts. Press Esc to restore the draft. Switch repeatedly between General, a split project and a files-only project while transferring disposable files. Confirm that removing a shortcut leaves the live browser or listener alone, then cancel a shared tunnel stop. Check the actual input recipient after each return, especially after dismissing search. Test tab cycling, maximizing each pane, restoring the split, changing only one pane’s text size, searching repeated text with ⌘F and returning to live output with Latest. Confirm that cancelling Close Project preserves the work. Verify the window close warning includes hidden projects. Create a three-tab project from an empty window. Drag to reorder, rotate the split, choose the second pane, select two folders and a stopped tunnel. Save, quit, reopen from ⌘K and check for zero automatic logins, listings or tunnel starts. Verify independent connection and authentication, folder handoff, production paste cancellation and approval, and import repair. Repeat the [Beta 8 keyboard and search walkthrough](Beta8-Validation.md#three-terminal-walkthrough) in both orientations with endpoint-side input checks. Remove a target and confirm that other panes open disconnected. Test interruption, clean quit and two windows with the same project separately.
