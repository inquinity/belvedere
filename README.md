<h1 align="center">Belvedere</h1>

<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Belvedere icon" />
</p>

<p align="center">
  Belvedere is a native macOS app for reading Markdown files — fast, no Electron, no browser
  tab — hardened so that opening a file someone else sent you is safe by default: nothing in
  a document can reach the network, run something, or fake a sign-in prompt.
</p>

<p align="center"><img alt="Platform" src="https://img.shields.io/badge/platform-macOS%2026%2B-blue" />&nbsp;<img alt="Swift" src="https://img.shields.io/badge/swift-6.0-orange" />&nbsp;<img alt="License" src="https://img.shields.io/badge/license-MIT-green" />&nbsp;<img alt="Latest release" src="https://img.shields.io/github/v/release/inquinity/belvedere?label=belvedere" /></p>

---

> Drop a `.md` on the icon (or set Belvedere as your default handler) and get a clean,
> scrollable preview with a real document outline — and nothing the document does reaches
> the network.

## Contents

- [Installation](#installation)
- [Screenshots](#screenshots)
- [Security by Intention](#security-by-intention)
- [Features](#features)
- [Supported file types](#supported-file-types)
- [Requirements](#requirements)
- [Contributing](#contributing)
  - [Building from source](#building-from-source)
  - [Project layout](#project-layout)
- [Origin and credits](#origin-and-credits)
- [License](#license)

## Installation

```sh
brew tap inquinity/tap
brew trust --tap inquinity/tap    # or: brew trust --cask inquinity/tap/belvedere, to trust only this cask
brew install --cask belvedere
```

`brew tap` adds [`inquinity/homebrew-tap`](https://github.com/inquinity/homebrew-tap) as a
software source — it's a public repository you can read before trusting it. `brew trust`
records that review: without it, `brew install` refuses to load a cask from a non-official
tap at all (`Error: Refusing to load cask … from untrusted tap …`). Homebrew records where
the app came from either way, and `brew upgrade --cask belvedere` is how updates arrive
(there is no auto-updater — see below). Each release is signed with a Developer ID and
notarized by Apple, so Gatekeeper verifies it before install without a manual override.

You can also download the latest release directly, as a DMG, from this repository's
[Releases](https://github.com/inquinity/belvedere/releases) page — the same file the cask
installs.

**Dev builds.** To try changes before they are released, install `belvedere@dev` instead: it
follows whichever is newer, the latest release or the latest dev build. Dev builds are signed and
notarized like releases, appear as pre-releases on the Releases page, and show their commit in
About (`2.4.0 build 41 · 1a2b3c4`). Both casks install the same app, so only one can be installed
at a time, and your settings carry across a switch:

```sh
brew uninstall --cask belvedere
brew install --cask belvedere@dev    # if you trusted only the belvedere cask, trust belvedere@dev too
```

Back to releases only: `brew uninstall --cask belvedere@dev`, then `brew install --cask belvedere`.

## Screenshots

<p align="center">
  <img src="docs/screenshot-main.png" width="820" alt="Main window with document outline sidebar" />
</p>

<p align="center">
  <em>Edit Markdown directly with a native formatting toolbar:</em>
</p>

<p align="center">
  <img src="docs/screenshot-edit-mode.png" width="820" alt="Edit Mode with document outline and Markdown formatting toolbar" />
</p>

<p align="center">
  <em>Quick Look preview — spacebar a <code>.md</code> in Finder:</em>
</p>

<p align="center">
  <img src="docs/screenshot-quicklook.png" width="640" alt="Quick Look preview from Finder" />
</p>

<p align="center">
  <em>Customize the toolbar — drag in Print, Copy, Zoom and the rest from <em>View → Customize Toolbar…</em></em>
</p>

<p align="center">
  <img src="docs/screenshot-toolbar-customize.png" width="820" alt="Native macOS toolbar customization sheet showing draggable items" />
</p>

## Security by Intention

Reading, editing, printing, PDF export and Quick Look work the way you'd expect from a
native Mac app. On top of that, Belvedere treats every document as untrusted:

**It never connects on its own** — no crash reporting, no usage analytics, no auto-updater.
The code that would have sent any of that is gone, not just disabled; new versions arrive
only through `brew upgrade`.

**A document can't reach the network, or read files outside its folder, just by being
opened.** Remote images, stylesheets, fonts and scripts are blocked in the app, the editor,
and Quick Look — a remote image shows as a placeholder naming its host instead of loading,
so opening a document never tells its author that you read it. Local images load from the
document's own folder, or from a wider folder you explicitly opened; anything outside that
boundary shows a placeholder with a one-click, not-remembered **Load** button.

**A document can't draw a fake sign-in prompt.** Text fields, dropdowns, and other form
controls are stripped from rendered content — a `<form>` that survives sanitization
elsewhere as inert markup renders as nothing here. Task-list checkboxes still render, and
are ticked in Edit Mode; the reading view is read-only.

**A link never runs or installs something on a click.** A link to an app, script, installer,
or disk image is shown in Finder instead of started, wherever it points. Links to ordinary
documents open as usual.

## Features

- **Native rendering** — `WKWebView` pipeline backed by [swift-markdown](https://github.com/swiftlang/swift-markdown), with heading anchors and link handling. Bare `http://` and `https://` URLs are clickable in the app and Quick Look previews.
- **Edit Mode** — edit Markdown in place with a formatting toolbar for headings, emphasis, lists, quotes, code, and links. Toggle it from the toolbar or with <kbd>⌘E</kbd>. Math renders as you type and opens to its source when you click it. *View → Show Markdown Source* (<kbd>⇧⌘E</kbd>), or the source button on the formatting bar, switches to the plain Markdown text with nothing hidden; Edit Mode opens in the same style next time.
- **Save button** — in the toolbar, lit whenever the document has unsaved changes. Leaving Edit Mode asks Save / Revert… / Continue instead of discarding silently; <kbd>⌘S</kbd> and Save As… work after leaving Edit Mode too.
- **Mermaid diagrams** — fenced `mermaid` code blocks render as diagrams in both the app and Quick Look previews, using a bundled renderer so previews work offline without a CDN request.
- **Text alignment** — *Settings → General → Reading → Text alignment* shows prose left, centred, right or justified; *Automatic*, the default, keeps the document's own alignment. Code, tables and explicit HTML alignment are left alone. Applies in the app and Quick Look.
- **Single new lines** — lines run together until a blank line, as standard Markdown does and as a README is shown on GitHub, so a hard-wrapped file reflows to the window (*Reflow (like a README)*, the default). Choose *Break (like a comment)* in *Settings → General → Reading → Single new lines* to show every new line in the source as a line break, as GitHub shows comments and issues. Settings holds the default for new windows and tabs; *View → Single New Lines* changes the front window only and is not saved. Applies in the app and in Quick Look (which follows the default).
- **Callouts** — a quotation that starts with a tag such as `> [!NOTE]` becomes a callout. *Settings → General → Reading → Markdown flavor* chooses which: *Extended (GitHub and Obsidian)*, the default, takes every type (`[!tip]`, `[!faq]`, `[!bug]` and the rest, with Obsidian's aliases), a title after the tag, and folding with `-` or `+`; *GitHub* takes only GitHub's five alerts with the tag alone on its line, so a file looks as GitHub will show it. Applies in the app, the editor and Quick Look.
- **Math equations** — LaTeX inline (`$x_1 + x_2$`), display (`$$\int_0^1 x^2\,dx$$`), and fenced `math` blocks render with a bundled KaTeX, in the reading view and in Edit Mode. Selecting a rendered formula and copying yields the original LaTeX source.
- **Tables** — columns keep their words whole, and a table wider than the window scrolls sideways in its own box. **Expand Table**, the box with outward arrows just above a table's top left corner in the reading view or the editor, opens a read-only copy in a full-screen window, with the header row pinned while you scroll; press Escape or close the window to return to the document. Drag the edge between two header cells to resize a column, or double-click it to fit the column to its heading; widths are for reading only and are not saved, printed or exported.
- **Printing and export** — *File → Print…* has a Belvedere pane with Font Size (6–48 pt, remembered) and Scale (50–200%, for that print only); scale is applied before the pages are laid out, so tables are refitted and the preview updates. *File → Export…* saves PDF, HTML, PNG or an EPUB book, with a table of contents from the headings and each picture as the reader shows it. Printing, PDF and PNG work from a hidden copy of the page under the same network and folder restrictions as the reader, so the page you are reading never changes, and a table too wide for the paper is fitted to it instead of being cut off.
- **Document outline** — sidebar TOC that mirrors your headings; click to jump.
- **File navigator** — browse Markdown files in the sidebar. Opening a folder (rather than a single file) also sets the containment boundary described above. The filter field below it narrows the tree by name, and the clock button to recently opened files. The **+** menu makes a new file (empty or from the clipboard) or folder, or copies files in, in the selected folder; in a folder you opened with **Open Folder…** it just works, and in a folder Belvedere can only read (for example the folder of a file you opened on its own) it asks you to allow writing there the first time, and the permission lasts until you quit. A file still downloading from iCloud or another cloud folder shows a spinner on its row, and a Loading panel over the reader when it replaces a document you were reading.
- **Inspector panel** — toggleable side panel with file metadata, and word and character counts for the selected text.
- **In-document search** — toolbar search field plus standard <kbd>⌘F</kbd> / <kbd>⌘G</kbd> / <kbd>⌘⇧G</kbd> for next/previous match.
- **Open With** — switch to your real editor (VS Code, Cursor, Zed, Sublime, BBEdit, Nova, CotEditor, TextMate, MacVim, Xcode, TextEdit) without leaving the preview. The list filters to apps that actually declare an editor role for Markdown, and remembers your pick.
- **Open in LLM** — send the current Markdown file to Codex, Claude, or ChatGPT from the toolbar. Supported apps open with file or folder context where possible, with a copy-and-open fallback for longer prompts.
- **Text zoom** — bump preview text up or down with trackpad pinch, the toolbar's <kbd>A A</kbd> control, or <kbd>⌘+</kbd> / <kbd>⌘−</kbd> / <kbd>⌘0</kbd>. Discrete Safari-style stops from 50% to 300%.
- **Customizable toolbar** — drag in the items you actually use via *View → Customize Toolbar…* Standard AppKit affordance, your layout sticks across launches.
- **Copy as Plain Text** — *Edit → Copy as Plain Text* (<kbd>⌥⇧⌘C</kbd>), also in the reader's context menu, copies the selection without Markdown, for pasting into a plain text field. Ordinary Copy still copies the Markdown source.
- **Share = copy the source** — the share toolbar feeds the picker the Markdown text itself, so **Copy** writes the raw source to the clipboard, and Mail, Messages, and Notes get the content in the body instead of a file URL.
- **Quick Look extension** — system-wide `.md` previews from Finder spacebar, Spotlight, and Mail attachments without launching the app. Subject to the same network and containment restrictions above.
- **URL scheme** — open a file or folder from a browser link or another app with `belvedere://file/<absolute path>` (e.g. `belvedere://file/Users/me/project/README.md`). Percent-encode special characters in the path.
- **Default handler** — offers to register itself as the default `.md` opener on first launch.

## Supported file types

`.md`, `.markdown`, `.mdown`, `.mdx`, `.txt`
UTI: `net.daringfireball.markdown`

## Requirements

- macOS 26 or later
- Apple silicon or Intel (the released builds are universal)

## Contributing

Pull requests are welcome. For larger changes, please open an issue first to discuss what
you'd like to change.

1. Fork the repo and create your branch from `main`.
2. Run the app and verify the change end-to-end (UI changes need a manual smoke test — there's no UI test suite yet).
3. Keep PRs focused; one logical change per PR.
4. Match the existing Swift style (no formatter is enforced; mirror nearby code).

A fix that belongs in Markdown Preview itself — rather than being specific to Belvedere's
hardening — is usually better sent there directly; see the upstream contribution track in
[docs/FORK-NOTES.md](docs/FORK-NOTES.md) for how that split is handled.

### Building from source

```sh
git clone git@github.com:inquinity/belvedere.git
cd belvedere
just build
```

Requires [`just`](https://github.com/casey/just) (`brew install just`). `just --list` shows the other tasks, which wrap the scripts in `bin/`. Swift Package Manager resolves [swift-markdown](https://github.com/swiftlang/swift-markdown) on first build.

### Project layout

```
belvedere/              Main app target (AppKit, WKWebView)
belvedere-quick-look/   Quick Look extension (.appex)
scripts/                Build & release scripts (build.sh, release.sh, …) beside tooling inherited from Markdown Preview
Version.xcconfig        Marketing & build version (single source of truth)
```

## Origin and credits

Belvedere began from [Markdown Preview](https://github.com/pluk-inc/markdown-preview) by [pluk-inc](https://github.com/pluk-inc), and owes it the original reader, editor and Quick Look extension. It has since gone its own way: no outbound network connections, a stricter handling of untrusted documents, and its own releases. (Several of the security fixes were sent back to Markdown Preview, but they were not all adopted.) See [docs/FORK-NOTES.md](docs/FORK-NOTES.md) for exactly what differs and why. For Markdown Preview's own branding, screenshots, and ways to support that project, see its repository directly.

Belvedere is also built on:

- [swift-markdown](https://github.com/swiftlang/swift-markdown) — Markdown parser (Apple, cmark-gfm-backed)
- [Mermaid](https://mermaid.js.org/) — Bundled diagram renderer for `mermaid` fenced code blocks
- [KaTeX](https://katex.org/) — Bundled math typesetter for inline `$…$`, display `$$…$$`, and ` ```math ` blocks

## License

[MIT](LICENSE). The app carries upstream's notice and those of the third-party code it includes, in `Belvedere.app/Contents/Resources`. **Acknowledgements**, in the About box and Settings › About, lists each component and the license it is used under, linked to that license in the component's repository.
