# Standalone investigation lab

For the integrated project overview, permission indicator, history and live revocation, see [Workspace investigations](WorkspaceInvestigations.md). These instructions cover the earlier standalone entry point.

This is a separate macOS build from the Shurongo Beta 10 source. It compiles the Shurongo sources with a dedicated entry point, uses Project, ProjectLink, ProjectCatalog, Host and SSHIdentity, and leaves the normal workspace and publishing path unchanged. It cannot select a saved connection. Nothing needs to be installed into Applications.

## Run with a native prompt

Use macOS 14 or later, Command Line Tools, Go 1.27.5, Python 3 and a signed-in native Claude Code or Codex CLI. Set `OLONGHON_SOURCE` to the local Olonghon embedded checkout with the `shurongo-lab` helper (tested at `ee6b6f2`). From this repository run one of the following.

```sh
./scripts/investigate.sh claude
./scripts/investigate.sh codex
./scripts/investigate.sh both
```

The build uses ad-hoc signing. The first run may download Go dependencies. Each client gets an empty working directory and temporary MCP settings. AI usage may count against your subscription. The prompt asks why a synthetic nightly sync failed. If you allow a session, the client may send its filtered evidence to its provider.

Review the app name and process in the macOS dialog. **Deny** is the default and timeout is 45 seconds. **Allow once** authorizes up to three reads, 3 KiB of filtered rows and five minutes, ending sooner on disconnect. Each CLI has its own prompt. The launcher prints a private results folder. For an allowed run, compare the answer with the sanitized SSH command list and Olonghon audit. For denial, expect a decision and no grant. Delete the results directory when finished.

## What the test covers

- The Shurongo lab process must be a direct, same-user child of the signed CLI. Shurongo applies [dynamic code validation](https://developer.apple.com/documentation/security/seccodecheckvalidity(_:_:_:)) against the expected Apple Developer ID chain, signing team and identifier. It compares the parent PID, user and code hash again after consent and around each read. A wrapper, unknown parent or mismatched signature is rejected before a dialog. The check identifies the running client process, without attesting a cloud account or model.
- Swift creates a fresh in-memory project and SSH host for each approval. Only the private inherited socket supplies the verified client, local actor, project UUID and resource revision to Olonghon. MCP standard input cannot supply that binding. The helper creates its own session nonce. Replacing the key or host record invalidates the approved target.
- Each disposable service listens on a random IPv4 loopback port with fresh Ed25519 keys. System OpenSSH pins the host and uses a single test identity. Passwords, agents, user configuration and forwarding are disabled. The service understands three named reads and rejects other commands. A deliberately failed child process stands in for a worker. A synthetic log and a read-only SQLite diagnostic view supply the remaining evidence. Database-level negative checks cover writes and base table reads.
- The service records successful operations independently. The third read closes it and removes its files before delivery. Earlier disconnect closes the private channel. End of input and a service lifetime limit allow independent cleanup if the parent exits. Force-killing every process can interrupt cleanup or the final audit flush.
- The agent should cite H7, L9 and J42 and report an offline worker. No evidence establishes why the worker stopped.

## Reproducible checks

```sh
bundle=$(./scripts/investigation-build.sh test)
python3 -I Tests/InvestigationSSH.py "$bundle"
python3 -I scripts/investigation.py "$bundle" both --test deny
python3 -I scripts/investigation.py "$bundle" both --test allow
```

Only the separate test bundle contains the timer that presses native buttons. The manual bundle rejects those arguments. The SSH check uses two isolated instances, a wrong user, key and host pin, unsupported commands, one allowed read and teardown. The client checks require a rejected direct Python launch, signed process identity, distinct projects and sessions, one grant per accepted client, three distinct read events, matching service records and final revocation. Test screenshots capture AppKit content with a transparent background.

## Remaining work

Keep real connections disabled. Before expanding scope, review host and helper distribution signing, test actual sleep, screen lock and session changes, add operator-initiated live revocation, and verify the real adapter permissions and permitted result schemas on a disposable replica. A signed local process can be instructed by someone else. It cannot vouch for a particular human. The current build has no account federation or cross-device trust.
