# Persistent terminals in Shurongo

## Try the local prototype

Open **Workspace → New Persistent Studio** for the native profile, or open the arrow beside **+** and choose **New persistent terminal**. Run the following in that local tab.

```sh
echo "Shell $$"
(sleep 12 && echo "Finished in shell $$") &
printf '\033]7501;blocked;question\007'
```

Quit the test app while the command sleeps. Reopen it after 12 seconds. Look for the same shell number, the completion line and the question status. Type `echo $$` to check that the shell still accepts input. Send `printf '\033]7501;done\007'` to clear the waiting state.

The first General window reattaches remembered live shells. The arrow beside **+** also lists persistent shells, grouped by status when you open the picker. Choose a shell to bring it back. Split a persistent shell to start another persistent shell. Closing a tab offers **Detach** to leave it available or **End terminal** to stop it for everyone. Typing `exit` ends the shell. The helper stops after 15 seconds without any shells.

**Use disposable, non-sensitive work during testing.** The helper runs under your Mac account. Programs running as that user can list, read, write and end these shells. Keep production credentials and privileged sessions out of them. The existing local, Studio and SSH buttons still launch regular sessions. No remote daemon, login item or network listener is installed.

## Implementation

Studio displays local and reattached output in SwiftTerm. The standard shell displays it in xterm.js. The existing tab drag and split code keeps the same Session object as the terminal moves between native windows.

| Location | Responsibility |
| --- | --- |
| `Tools/Multiplexer/Command.swift` | CLI, server entry point and interactive attach |
| `Tools/Multiplexer/Server.swift` | One local server and session, layout, PTY ownership, requests and subscriptions |
| `Tools/Multiplexer/TerminalState.swift` | UUIDv7 generation, streaming OSC parser and bounded memory history |
| `Sources/PTY.c`, `Sources/Shell.swift` | Shared PTY creation, I/O, process reaping, working directory and resize |
| `Sources/TerminalWire.swift` | Shared messages, client connection, local identity check and framing |
| `Sources/PersistentTerminal.swift` | Native attachment, reconnect, status picker and split actions |
| `Sources/Session.swift`, `Terminal/session.js` | Input ownership and renderer replay with historical replies suppressed |
| `scripts/terminal-helper.sh` | Compile and sign the bundled helper for the selected architectures |
| `Tests/TerminalServer.py`, `Tests/TerminalViewport.js` | Disposable process tests and real xterm replay checks |

### Identity and lifecycle

The server assigns UUIDv7 identifiers. A session owns an ordered collection of logical windows. Each window contains one terminal block or two blocks that share a window ID and split axis. Separating a pane allocates another window ID and preserves the block ID. A client gets a separate ID for each subscription. The GUI also has its own view IDs, so two views of one block can have independent search, selection and scroll positions.

The prototype represents one session with a flat ordered list of blocks. Each pane owns a Shell, history, status parser and the ID of its current input owner. Only the server mutates these values. Client disconnect drops the subscription. Only an explicit end or process exit removes the block. The helper uses the existing shell process manager and has no knowledge of saved SSH credentials or project permissions.

Reopening uses remembered block IDs and the live server layout. Full native window placement, arbitrary tab ordering, multiple workspace identities and independently oriented splits in the same workspace remain client-side. Shells survive quitting the GUI while the helper is alive. A reboot, logout or helper crash can end them. The helper keeps output in RAM. Shell programs can still write their own history or other files.

## Local protocol v1

The app starts `Contents/Helpers/shurongo` on demand. The helper takes an exclusive lock, creates a private Unix socket in a 0700 directory under the user temporary directory, restricts the socket to 0600 and checks the peer UID on both ends. No TCP port is involved. New child processes receive `SHURONGO_SERVER=unix:///…/server.sock`, `SHURONGO_BLOCK` and `SHURONGO_CLI`. The location identifies the server and conveys no separate authorization. The default server name is versioned. Preview builds can use a separate directory.

Each frame contains a one-byte kind, a four-byte unsigned big-endian payload length and the payload. The initial frame is a JSON-RPC 2.0 call with an integer ID. Use a fresh connection per request. A normal connection closes after the result. An attach, event subscription or run call switches to streaming after its result.

```json
{"jsonrpc":"2.0","id":1,"method":"ls","params":{}}
```

| Kind | Direction | Payload |
| --- | --- | --- |
| 1 | Both | Initial JSON call or response, followed on streams by JSON events |
| 2 | Server to viewer | One bounded historical byte replay on attach, including empty history |
| 3 | Server to viewer | Live PTY output in order |
| 4 | Viewer to server | Binary input from the owning client |
| 5 | Viewer to server | Resize, two unsigned 16-bit big-endian values for columns and rows |
| 6 | Viewer to server | Claim focus and send the same size pair |
| 7 | Viewer to server | Live terminal device reply from the owning client |

The server serializes attach and subsequent output. The snapshot is up to 16 pages of 64 KiB of recent PTY bytes. This can lose prior screen state for a full-screen editor or a very long line. Text and escaped HTML capture expose a recent transcript, capped at 192 KiB before escaping. A future VT screen model should serialize cells, styles, cursor and alternate screen with an output sequence number. Until then the preview makes no claim of exact screen reconstruction.

A subscribed client receives changes without a periodic heartbeat. A viewer with more than 4 MiB of queued frames disconnects and can reattach. The preview supports 16 concurrent blocks and 32 simultaneous socket clients. Control inputs are capped at 64 KiB. Stream input and resize use the last focus claim per pane. The same-account `send` method is an explicit automation path independent of viewer focus.

### Program status

Use ESC, `]`, the payload below, then BEL or ESC followed by a backslash. Chunk boundaries can fall anywhere in the sequence.

- `7501;idle`, `7501;working`, `7501;done`, `7501;errored`
- `7501;blocked;permission`, `7501;blocked;question`, `7501;blocked;login`

Only these labels are accepted. An application must emit them. Claude and Codex do not acquire support just by being launched in a terminal. Output can be spoofed and never grants permission, answers prompts or executes a resume command. OSC 7577 remains inert.

### Command-line examples

Inside a persistent shell the CLI already points at the right server. From the repository, build a standalone helper with `bash scripts/terminal-helper.sh build/test-terminal "$(uname -m)"` and set `cli="$PWD/build/test-terminal/Helpers/shurongo"` instead. Use `new` to start a local session when none exists.

```sh
cli="$SHURONGO_CLI"
"$cli" ls --json
"$cli" api list
"$cli" api describe attach --json
"$cli" llms.txt
"$cli" capture "$SHURONGO_BLOCK" --format=text
"$cli" capture "$SHURONGO_BLOCK" --format=html
"$cli" split "$SHURONGO_BLOCK" right --json
"$cli" layout "$SHURONGO_BLOCK" down
"$cli" run --wait -- /usr/bin/printf 'hello\n'
"$cli" events --json
```

From a **different** terminal, use `attach ID` to take input control and Control-] to detach. Use `send ID TEXT` for exact text, including a return only when you intend to execute it. Avoid secrets in CLI arguments. Use `layout ID separate` to unpair and `end ID` to stop a disposable shell. `run --wait` returns the child exit code. In JSON mode, output chunks are base64. The discovery method `/llms.txt` runs over the socket, with no public HTTP endpoint.

## Extension design

These interfaces describe later milestones. Only the terminal block is implemented today.

1. **Session and window model.** Promote session and window IDs to separate records with stable ordering, split trees, revision checks and atomic move operations. A client keeps its viewport, selected block and last acknowledged output offset. Expose each layout mutation through the same validated request handler for the GUI and CLI.
2. **Block creators.** A registry resolves a typed block kind to a creator with validate, open, attach, snapshot, resize and end operations. A file creator can reuse Shurongo's transfer queue and viewers for directories, CSV and previews. Before inserting a remote path, verify transfer completion and the original destination block, quote for the active shell and never append Return. A tunnel creator can reference an existing tunnel ID and report bind, health and close state through TunnelManager.
3. **Agent activity and resume.** Subscribe a sidebar and optional notifications to status transitions. Coalesce repeats and show only the approved labels. Accept a future OSC 7577 record only for a known provider and opaque validated session ID. Require a trusted launcher and explicit confirmation before resuming. Never interpolate a terminal-provided command. Keep agent authorizations in Olonghon.
4. **Remote access.** Use a verified SSH host and a remote user socket, with per-client authorization and read-only defaults before exposing any control method. Keep independent client geometry. Resolve clicked loopback links against the origin host, require an explicit gesture and bind only local loopback ports. Handle text and image clipboard transfers with user gestures, destination checks and size limits. Never sync the clipboard based on arbitrary terminal output.
5. **Configuration.** Load a validated, capability-limited configuration into an immutable keymap. Define leader sequences, pane resize mode, palette actions and typed directory-change hooks. Add `config check` and `config reload`. Reject conflicts and preserve the last good configuration on reload failure. Keep filesystem, network and process APIs out of the scripting environment by default.

### Verification

Run `bash test.sh` on macOS. The server fixture uses a temporary home and socket and checks real PTYs. For the app round trip, follow the exercise at the top, then split the pane, detach one side, reopen it from the picker and explicitly end both shells. Confirm no new process is created just by reattaching.
