# Third-party notices

Shurongo includes Git 2.56.0 as separate executables for local Git operations and HTTPS transport. The app includes the full upstream source, component notices, license and build script in Contents/Resources (Git-source.tar.xz, Git-COPYING and Git-build.sh). See [the pinned build](scripts/studio-git.sh) for the source URL, checksum and compilation options.

The Studio workspace bundles Lezer Python, Lezer Common, Lezer LR and Lezer Highlight for Python syntax analysis. Their licenses are included in Studio-Web-LICENSES.

The Studio workspace bundles Prism for highlighting, plus Babel, CSSTree, parse5 and php-parser for local source analysis. See [the locked dependencies](Studio/Web/package-lock.json). Their license texts ship in the app under Contents/Resources/Prism-LICENSE and Studio-Web-LICENSES. The [embedded Olonghon runtime](Studio/Gate/embedded/LICENSE) ships with Studio-Olonghon-LICENSE.

Studio uses [SwiftTerm 1.99.6](https://github.com/migueldeicaza/SwiftTerm/tree/2ac12e98beadedc67cd56e622285a38f369075b8). Its [MIT license](ThirdParty/SwiftTerm-LICENSE) ships in the app at Contents/Resources/SwiftTerm-LICENSE. Shurongo applies [a local patch](Tools/Studio/Bangla.patch) to shape Bengali text with Core Text in both Metal and Core Graphics.

The terminal renderer in `Terminal/xterm.js` bundles xterm.js and FitAddon with a wrapper adapted for the local web view. The JavaScript body and CSS match the locally cached trace viewer in `playwright-core` 1.65.1. The local wrapper replaces the Rolldown runtime import with a module initializer and exposes the default export as `window.xterm`. Exact upstream xterm.js and FitAddon versions remain unconfirmed. The source and ZIP audit in scripts/audit.py pins both files by SHA-256. The [xterm.js copyright and MIT permission notice](Terminal/LICENSE) is included in source and under `Contents/Resources/Terminal/LICENSE` in the app.

The macOS OpenSSH tools are invoked from the operating system. They are not distributed in this archive.

The terminal license applies to the identified third-party components. Shurongo is distributed under the [MIT license](LICENSE).

Shurongo embeds [croc 11.5.4](https://github.com/schollz/croc/tree/v11.5.4) as a separate executable. Its [MIT license](ThirdParty/croc-LICENSE) is also included in the app under `Contents/Resources/croc-LICENSE`.

The light and dark [Sign in with Google buttons](https://developers.google.com/identity/branding-guidelines) are provided by Google and used unmodified. The Google name and logo are trademarks of Google LLC.

## Olonghon

Shurongo’s agent permissions use [Olonghon](https://github.com/ponickkhan/olonghon). Copyright (c) 2026 Olonghon contributors. Shurongo includes the [MIT license](ThirdParty/Olonghon/LICENSE) in the app at `Contents/Resources/Olonghon-LICENSE`.

The [bundled source](ThirdParty/Olonghon) includes Olonghon’s MCP workflow package and a command adapted for Shurongo’s project actions. Shurongo supplies the [native policy checks](Sources/OlonghonPolicy.swift), approval dialogs and local relay. The [River Teal mark](Assets/Olonghon.svg) is adapted from Olonghon’s artwork for AppKit rendering.

Claude Code and Codex are provided separately by their respective vendors.
