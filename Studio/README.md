# Shurongo Studio

Open **Studio** from the sidebar, the command palette or **Workspace → Open Studio Workspace** (⌥⌘O). If Studio is already open, its window comes forward. When Studio is active, its commands appear under **Workspace → Studio**. Switch to Files or Terminals and return to Studio to continue your sessions. Studio has its own repository picker, so changing your server project does not switch your code checkout. Press **⌘O** to open a folder or switch between open folders, imported copies and the practice project. A checkmark marks the active workspace. Returning to an open folder restores its unsaved drafts for as long as Shurongo stays open.

- **Open Folder → Edit here** opens files in place. Saves, renames and deletions affect the original folder. Studio stores the editor layout separately. **Initialize Git** creates a local repository only after confirmation. Nothing is staged or uploaded automatically. Click the branch name at the bottom of the file explorer or press ⇧⌘G to stage and commit files. Use the chevron beside the branch name to see recent commits.
- **Import Copy** creates an isolated workspace from a local commit or a public GitHub repository. The original checkout, uncommitted files and remotes stay untouched. This is where managed chat, parallel tasks and combined reviews run.

Git, the Studio runtime and the syntax parsers are included. Browsing files, editing, opening terminals, local version control and indexing need no additional installations. Choose a signed-in provider for AI features. Isolated execution needs Docker and the relevant local image. Terminal commands and personal shell profiles may have their own dependencies.

Markdown opens in reading mode. Switch to Source to inspect the markup. The external app menu and file context menu offer **Open with Default App** and **Open With…**. Save drafts before handing a file to another app. The list icon beside the filename shows symbols, parser errors, and links to local dependencies and their callers. The outline includes unsaved edits. Planning starts from the committed baseline.

Click a line number to select its line. Soft wrapping keeps the original line number. The editor uses bundled Prism grammars to highlight code locally.

## Work with multiple files

Click a file to preview it and double-click to keep it. The first edit keeps a preview open. Each task has its own open files, pinned tabs, selections, scroll positions and split layout. Unsaved edits stay in memory as you move between tabs and tasks. Save them before quitting. You can create files and folders while other drafts are open. A filled dot marks an unsaved file. Closing its last view asks whether to save, cancel or discard it.

Drag a file tab onto another tab to reorder it, onto the other editor to move it, or onto the split button to create a second group. The groups share a draft when both display the same file. Right-click a file for **Open to the Right** or **Open Below**. Drag the divider to resize or double-click to center it. Narrow editors stack automatically. A comparison gets the full width when splitting it again would make the code hard to read.

| Action | Shortcut |
|---|---|
| Save current file · Save all drafts in the task | ⌘S · ⌥⌘S |
| Close current file · Reopen last closed file | ⌥⌘W · ⇧⌥⌘T |
| Previous file · Next file | ⌥⌘[ · ⌥⌘] |
| Split right · Split below | ⌘\ · ⌥⌘\ |
| Toggle editor focus | ⇧⌥⌘F |
| Go to definition · Find references | ⌘-click · ⇧⌘-click, or F12 · ⇧F12 |

Use the editor’s **…** menu to compare with Git HEAD, the original task snapshot or another task’s saved file. The left side is read-only. Edit the working copy on the right and use the arrows to step through changes. If a file changed on disk, copy your draft or compare it with the new version before discarding. Save All preflights every draft and writes each file atomically. A failure during the write phase can leave earlier files saved and the remaining drafts open.

**Follow Agent Edits** is optional. It follows managed Studio file changes in this session and pauses when you type. Agent markers identify managed edits, while the branch indicator points to another task that changed the same path. A terminal write has no verified author. **Review Changes with Related Files** opens the change above a group of up to five related tests, dependencies or callers, when available. Use the arrows to review the next change without marking files individually.

Definition lookup uses indexed declarations. References are word matches, including declarations and comments. Multiple matches can belong to unrelated scopes. Both use supported local text and current drafts. No agent request is made.

## Try one change

1. Open the project picker and choose the local Parcel sample. Open a file in the explorer. Click the palette to compare code colors and adjust the active line. Use the arrow beside **+** to choose a shell. **My Zsh (login)** loads personal startup files, so enable it only for projects you trust.
2. In chat, choose a provider and sign in through its installed tool. Try **Ask** with “Which files determine the shipping fee and what covers its boundary?” A provider may receive source text and attached files. Check your project permissions before sending.
3. Switch to **Assist** to inspect edits before accepting them. For independent tasks, use **Parallel**. Use **Graph** when one task needs another task’s finished changes. Each task works on a separate Git branch.
4. Save drafts and run **Review → Tests**. Open the combined result and then the original checks. Studio reruns the original test files against the combined implementation, so replacing an assertion cannot hide a failure in that original test.
5. Open **Decision** to copy a summary with the revision, branches, changed files, check scope and reviewer note. Approval is local. A combined branch still lives in Studio’s copy. Use the Git workspace to inspect and stage changes. Local commits made by the Studio UI use the Shurongo Studio identity. Imported copies have no origin by default.

Studio permissions govern actions through managed chat. Interactive terminals and tools launched directly use their own permissions. Git worktrees separate edits and do not isolate processes. Review external tools individually before connecting them.

## Verification

- PHP uses php-parser for indexing and PHP 8.4 for linting and standalone assertions. Name an executable test script `*.test.php`. A failed assertion or nonzero exit fails the check.
- JavaScript uses Babel for JS, JSX, CommonJS and ES modules. Write self-contained Node tests in `*.test.mjs`, `*.test.cjs` or `*.test.js`. The runner uses Node 22 and its built-in test runner.
- HTML uses parse5, including inline JavaScript and styles. CSS uses CSSTree, including nested selectors, imports, block balance and selected property values. These are static checks. They cannot verify layout, rendering or browser behavior.
- Python uses the bundled Lezer syntax parser and runs unittest in the verification container. Node and PHP tests do not install dependencies. Framework suites requiring Composer or npm packages need their own prepared environment.
- File discovery retains Studio's text budget of 64 KiB per file, 1 MiB per task and 1,500 entries. Hidden paths, vendor, node_modules and build output are excluded. Dynamically constructed import paths and framework aliases can be missing from the dependency map.

Indexing uses a bundled JavaScriptCore helper. No project code is evaluated during indexing. PHP lint, PHP assertions, Node tests and Python tests run in disposable containers with no network or host mounts. Review the check log for the exact number and kinds of checks performed. Web files without tests receive static checks only. An amber **Static checks only** result means no automated tests ran. A web test file count is a count of files, not individual assertions. Python results report test cases. Unsaved edits are excluded from checks.

Local imports take the committed revision only, with up to 1,500 entries, 16 MiB per file and 64 MiB of checked-out files. Symbolic links and submodules are unsupported. Files can be present in Git without fitting the smaller text limits above.

## Build and test

Build from the repository root with the normal Shurongo prerequisites plus Node.js and npm for bundling. The build installs the locked parser dependencies when missing. For a fresh lockfile install, run `(cd Studio/Web && npm ci --ignore-scripts)`. The build verifies the pinned Git source, compiles the private tools and bundles the source and license. Python is used by development checks only. For isolated checks, start Docker Desktop and provision the local images once.

```sh
docker build -t shurongo-studio-web:1 - < Studio/Web/Dockerfile
docker pull python:3.12-slim
bash build.sh --studio-preview
```

The preview is a separate application in build with its own Studio preferences. No agent login is required to inspect files or run the local verification tests.

Run the checks against the app's bundled parser, policy helper and verification runners.

```sh
STUDIO_DOCKER_CHECKS=1 bash scripts/check-studio.sh "build/Shurongo Workspace Preview.app"
```

For the editor checks, use a logged-in macOS desktop on macOS 14.4 or later. The preview creates disposable Git worktrees and captures only its test window.

```sh
bash scripts/check-studio-tabs.sh
out="$(mktemp -d)"
"build/Shurongo Workspace Preview.app/Contents/MacOS/Shurongo" --studio-verify --verify-multi-file "$out"
```
