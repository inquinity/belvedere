# Belvedere roadmap

What is planned, what is open, and what is done, one line each. The reasoning, the
investigation and the decisions behind an item are in [FORK-NOTES.md](docs/FORK-NOTES.md), under
*Item notes*, by the same ID. What a release says to readers is in `docs/release-notes/`.

IDs are permanent: **F** feature (a bug in a feature is an F too; the item says when it is
one), **S** security, **H** housekeeping, **UF** an upstream feature being watched, **UC** a
contribution to upstream. A number is never reused or changed. The release an item belongs to is a column, because a target slips and an ID must
not. Older notes use earlier numbering; the mapping is in FORK-NOTES, *ID mapping*.

## Plan

**2.0 shipped 2026-10-06** (tag `v2.0.0`, build 17). Its scope is everything under *2.0* in Done below. It was reviewed branch-wide and hand-tested on an M5 (macOS 26), an Intel Mac (macOS 26) and an Apple silicon Mac (macOS 27), so the x86_64 slice has run. Rosetta is never used.

**Leaving the GitHub fork link (H12): done on 2026-10-08, one thing left.** The new `inquinity/belvedere` is populated and the names are swapped; the old repository is now `inquinity/markdown-preview`, cleaned down to a contribution fork. Left: delete the two private test repositories `zz-tt-belvedere` and `zz-tt-markdown-preview` (the CLI token cannot delete repositories). The backup and the transition scripts are in `~/dev/backups/belvedere-repo-2026-10-07/`.

**2.1.0 shipped 2026-11-15** (tag `v2.1.0`, build 21): callouts with a Markdown flavor setting (F27), the first cherry-picked upstream round (H15), updated libraries (H14), Mermaid 12.3.0 (H13), the spare-reader setting (F28) and the end of the reader/editor diagram size difference (F22). Chosen as 2.1.0 rather than 2.0.4 for the weight of the change, not 3.0, because nothing changes for a reader's documents, settings or supported Macs.

**2.2.0 shipped 2026-11-19** (tag `v2.2.0`, build 22): the export rewrite (F29), the third upstream round (H16) and Edit as plain text (F13).

**2.3.0 shipped 2026-12-10** (tag `v2.3.0`, build 37): a file opens in one window only (F30), drop a folder on a window (F14), the Defaults pane for the default app and Quick Look handler (F19), and tables with trailing spaces in the editor (F31). S7 was dropped from the plan on 2026-11-19: trusted folders and bookmarks are not wanted, and the `/` read-only entitlement stays.

**Next (2.4):** F15, search inside the files of the opened folder. Dev builds can now be published to the `belvedere@dev` cask before a release (H22). `Version.xcconfig` targets 2.3.1 until `just bump minor` raises it.

**Unscheduled:** the ideas, upstream work and housekeeping under Open.

## Open

| ID | Item | Where it stands | Release |
|---|---|---|---|
| **F15** | Search the text of files across the opened folder | Planned for 2.4 (decided 2026-12-09), on ⇧⌘F, beside Go to File on ⇧⌘O. | 2.4 |
| **S7** | Trusted folders and bookmarks | Trust a folder, take a security-scoped bookmark, and drop the `/` read-only entitlement. Not planned (decided 2026-11-19). | — |
| **F32** | Bug: Go to File's Option-Return opens nothing | Found 2026-12-13 in F30's hand test. Option-Return should open the chosen file in a new window; instead the palette stays open and a line break is typed into its field. Return and Command-Return work. Option-Return reaches the field as `insertNewlineIgnoringFieldEditor:`, which `FileSearchPanelController` does not handle. | — |
| **F12** | Reword the “Continue” button on leaving edit mode | Idea: the word does not say the changes stay unsaved. | — |
| **F18** | Bug, unconfirmed: stray whitespace after an italic table cell | Seen once while editing; not reproduced. The editor reads a cell with `innerText`, a suspect. | — |
| **UC1** | Offer click-to-load upstream | As its own PR. The containment PR (#337) was closed 2026-10-01; the maintainer would revisit strict folder boundaries "with a clear experience for blocked images", which is what this is. | — |
| **UC2** | Pitch an optional network-egress block upstream | Low priority; the maintainer floated it. | — |
| **UF1** | Upstream render-extension registry (their PR 429) | Reviewed, not imported; revisit if it merges and is reviewed. | — |
| **UF2** | Pele, upstream's replacement for Mermaid | Declined 2026-11-12: about four weeks old, 22 releases in that time, and it draws diagrams differently from GitHub. Revisit when the four checkpoints in the item notes are met. | — |
| **H5** | Understand the Greptile comments on our upstream PRs | Not started. | — |
| **H6** | Two click-to-load test gaps | The `too large` label and duplicate references to one blocked file are untested. | — |

## Done

Newest release first.

### 2.3.0 (released 2026-12-10)

| ID | Item | Outcome |
|---|---|---|
| **F30** | A file is open in at most one window | Opening a file another window or tab already has shows that one, from the sidebar, links, back and forward, Go to File, ⌘O, Finder and the Dock, matched by file identity (symlinks and other spellings of a path included). A rename onto a path another window shows never closes a window with edits. Hand-tested 2026-12-09, and the last four rows of checklist 5e (a minimized window, a window on another Space, Go to File, ⌘O) on 2026-12-13 with 2.3.1 build 39. That test found F32, a Go to File bug F30 did not cause. |
| **F14** | Drop a folder on a window or sidebar to open it | One folder opens in that window; Markdown files open as Open does; anything else, and two folders, do nothing (decided 2026-12-09). Hand-tested 2026-12-10 (checklist 5b, Dropping on a window). |
| **F19** | Default app and Quick Look settings | A Settings ▸ Defaults pane shows which app opens Markdown and which previews it in Quick Look, and its buttons make Belvedere both, with no Terminal commands. Hand-tested by the owner 2026-12-10 (checklist, Defaults pane); `scripts/test-markdown-handler.sh` sets up the test. |
| **F31** | Editor showed a table with trailing spaces as raw text | A table whose lines end in two spaces (as in `samples/full.md`) now gets the grid and the Row/Column menu in the editor. Editing it drops the trailing spaces. Hand-tested 2026-12-09. |

### 2.2.0 (released 2026-11-19)

| ID | Item | Outcome |
|---|---|---|
| **F29** | Export from a hidden copy of the page, fitted tables, Expand Table | Printing, PDF and PNG work from a hidden copy under the reader's folder boundary and content policy; wide tables are fitted to the page; Scale is applied before pagination; Expand Table (a box with outward arrows, just above the table) opens a full-screen copy; printing from Finder shows the dialog. Upstream GH-476, GH-510 and GH-653, security- and code-reviewed, hand-tested. |
| **H16** | Third upstream round | EPUB export, text alignment, live math and plain-text source mode in the editor, column resizing and a pinned header in Expand Table, selection word counts, Copy as Plain Text, the navigator's filter and + menu (write access lasts until quit; no bookmarks entitlement), a Loading panel for cloud files, the editor bundle's library updates and three upstream fixes. Upstream GH-480, GH-517, GH-534, GH-555, GH-563, GH-564, GH-566, GH-630, GH-637, GH-641, GH-651, GH-657, GH-659, GH-663. |
| **F13** | Edit as plain text | Done through upstream's source mode (GH-651): *View → Show Markdown Source*, ⇧⌘E. |

### 2.1.0 (released 2026-11-15)

| ID | Item | Outcome |
|---|---|---|
| **H15** | First upstream round taken by cherry-picking | Markdown Preview 0.0.64–0.0.72 fixes, ⌘1–⌘9 tab switching, and media only through `md-asset`, served to the reader as images only. |
| **H14** | Library updates | DOMPurify 3.4.17 (with `command` and `commandfor` forbidden), KaTeX 0.19.1, highlight.js 11.12.0, swift-markdown 0.9.0, each checked against its published package. |
| **F28** | Setting to turn off the prepared spare reader | Settings ▸ General ▸ Optimize renderer performance, on by default. |
| **F22** | Mermaid size differed 1–4 px between reader and editor | Now within 1 px, with Mermaid 12.3.0, early configuration and shared settings; the layout tests are back to 1 px. |
| **H13** | Update Mermaid from 11.15 to 12.x | 12.3.0, with diagrams kept at their 11.15 size and look, Mermaid configured before its own on-load pass can draw, the editor using the reader's settings, and notices for the 79 packages bundled in it and the code compiled into them that is known. |
| **F27** | Callouts (`> [!NOTE]` and other types) and a Markdown flavor setting | Every `[!type]` callout from upstream (pluk-inc/markdown-preview GH-629), with folding; Settings ▸ General ▸ Reading ▸ Markdown flavor, Extended (GitHub and Obsidian, the default) or GitHub, which matches GitHub's own alert rules. Hand-tested with `samples/callouts.md`. |

### 2.0.3 (released 2026-11-04)

| ID | Item | Outcome |
|---|---|---|
| **S9** | A file or link dropped on a web view became the page | A drop no longer replaces the document; a dropped SVG's script could run with the host bridge. |

### 2.0.2 (released 2026-11-03)

| ID | Item | Outcome |
|---|---|---|
| — | Click-to-load and SVG images | **Load** works for SVG images such as README badges, as images only. |

### 2.0.1 (released 2026-10-08)

| ID | Item | Outcome |
|---|---|---|
| **F25** | Wide tables squeezed to a letter per column in the editor | Fixed. |
| **F26** | Changes to the open file made by another app | Reloads by itself unless there are unsaved edits, then asks. |

### 2.0 (released 2026-10-06)

| ID | Item | Outcome |
|---|---|---|
| **F9** | Open Folder from inside the app | File ▸ Open Folder…, no shortcut; Dock drop; works with no window open. |
| **F17** | Tab in a table cell selects its contents | Tab, Shift-Tab and Enter select the next cell’s text. |
| **F20** | Search for Document is now Go to File… | In the Go menu, still ⇧⌘O. |
| **F23** | Full Width default, Quick Look Width, a width per window | Plus Single new lines (Reflow default), and the reader’s place kept on any re-render. |
| **F24** | English only | Chinese localization removed. |
| **F5** | Link destination bar | A native bar shows where the hovered link really goes. |
| **F6** | ⓘ callout for the outline-highlight setting | Labelled row, subtitle and popover in Settings. |
| **F10** | ⌘N opens a window, not a tab | Whatever the Prefer tabs setting says; ⌘T still opens a tab. |
| **F11** | ⌘O into a file that is already open | Decided: the window that has the file is raised; otherwise a new window. |
| **S8** | Each window has its own folder boundary | Audited, nothing shared; a test forbids a static boundary. |
| **S2** | A link could start a program, reopened | Symlinks, `.terminal`, per-file "Open With" choices and other launchers got past the 1.2.2 check. Now an allowlist: only images, audio, video, PDFs, plain text and folders open from a link. |
| **H8** | Rename project, folders and keys to `belvedere` | `belvedere://`, `belvedere.*` settings keys, one-time key migration. |
| **H10** | Minimum macOS is 26 | Every `#available(macOS 26)` check and fallback removed: one code path for the window chrome. 26.1 and 27 checks stay. |
| **H11** | Universal build | Release builds carry arm64 and x86_64, and the build script checks both. |
| **H12** | Belvedere is no longer a GitHub fork | The repository was replaced, not detached: the old repository became `inquinity/markdown-preview`, the contribution fork, and a new non-fork `inquinity/belvedere` took the name, with all history, tags and the ten releases. README and About credit Markdown Preview as the origin. The ten releases were re-created, so GitHub shows 2026-10-08 as their date; each release's notes say the original date, taken from its tag. See Plan for what is left. |
| **F21** | Go to File matched scattered letters | A letter may sit at most three characters past the last, unless at a word start. |

### 1.3.2

| ID | Item | Outcome |
|---|---|---|
| **F8** | Wide tables squeezed to a letter per line | Regression from 1.3.0 fixed. |

### 1.3.1

| ID | Item | Outcome |
|---|---|---|
| **S3** | Leaving edit mode dropped the opened-folder boundary | Saving and leaving edit mode no longer reset the folder boundary. |
| **S4** | Boundary parameters defaulted to `nil` | Defaults removed, so a missing boundary is a build error. |
| **F4** | Dev builds say so in About | About shows `Version x (dev <commit>)` for non-release builds. |
| **S6** | Belvedere never writes inside an app bundle | `AppBundleWriteGuard` refuses any path inside a `*.app`. |
| **H7** | Sponsor material removed | Funding file, sponsor logos, Amore skill files and upstream logo deleted. |

### 1.3.0

| ID | Item | Outcome |
|---|---|---|
| **H3** | `brew uninstall --zap` left folders behind | Fixed in the tap: zap now covers the Quick Look, group and script folders. |

### 1.2.2

| ID | Item | Outcome |
|---|---|---|
| **S2** | A link could start a program | A clicked link naming an app, installer or executable is shown in Finder, never run. |

### 1.1.0

| ID | Item | Outcome |
|---|---|---|
| **F3** | Homebrew tap | Public `inquinity/homebrew-tap`; `brew install --cask inquinity/tap/belvedere`. |

### 1.0.6

| ID | Item | Outcome |
|---|---|---|
| **F1** | Product name and icon | Named Belvedere, new bundle identifier, Split Signal / Geometric B icon. |
| **S1** | CSP on the app preview page and editor | Content-security policy in place; math and editing verified. |
| **F2** | Click-to-load for deferred content | Out-of-boundary local images show a placeholder with Load; remote images are labelled only. |
| **H1** | Pass/fail criteria in manual-test files | `EXPECT` / `FAIL IF` notes in every fixture, plus the manual checklist. |
| **H2** | Application menu still said Markdown Preview | Renamed; Check for Updates and crash-report items removed. |

### No release (tooling, closed or resolved)

| ID | Item | Outcome |
|---|---|---|
| **H22** | Publish dev builds before a release | Done 2026-12-13, not yet used end to end. `just release --dev` tags a dev build `dev-<version>-<build>` (never a `v` tag, so never a release); `just publish <stage> --dev` builds, notarizes and publishes it as a GitHub pre-release and moves only the `belvedere@dev` cask, which also follows each release. The two casks conflict, so a Mac is on one track. The first real dev build is the first full test. The convention is shared in `docs/RELEASING.md`. |
| **H19** | Keep the notary profile name out of the public repo | Done 2026-12-09. `scripts/build.sh` no longer defaults the signing identity or the notary profile. Both are read through the shared `scripts/local-secret`: the environment, then the git-ignored `Secrets.xcconfig` (copy `Secrets.xcconfig.example`), then, for the identity only, the keychain's single Developer ID identity. `--release` stops and names the missing setting. (First listed as H8; see *ID mapping* in FORK-NOTES.) |
| **F7** | ⌘R reload from disk | Done. With unsaved edits, ⌘R (Revert to Saved) asks and then discards them: released and hand-tested in 2.2.0. Re-reading an unchanged file was added and then dropped on 2026-12-09 (never released); not planned, see the fork notes. |
| **H20** | Compiler warnings to zero | Done 2026-12-09. A Release build prints none of its own; the link bar's fade and the table context menu are hand-tested. Two tooling notices stay, recorded in `docs/dead-code-notes.md`. |
| **H21** | Cleanup before release is policy | Done 2026-12-09, in the shared conventions (*Cleanup before release* in `docs/RELEASING.md`): warnings, dead code, docs checked against the tree and stray builds are cleaned up before a release, or the reason they stay is written down. |
| **H18** | Sign release tags | Done 2026-11-30. `just release` makes a signed tag (`git tag -s`) and `scripts/release.sh` refuses a tag that fails `git tag -v`. Tags before v2.2.1 stay unsigned. (First listed as H7; see *ID mapping* in FORK-NOTES.) |
| **H4** | Delete six old Belvedere releases on the tap repo | Done; found done on 2026-12-09. The tap has no releases and no tags, and its cask downloads from `inquinity/belvedere`. |
| **H17** | Monthly upstream watch | Set up 2026-11-19: a read-only scheduled task on the 1st of each month reports new upstream commits and pull requests since the review mark in `docs/Upstream-Changed.md`, with a security pass and a proposed disposition for each. `just check-upstream` counts from the same mark. |
| **H9** | Stray Belvedere builds in the application list | Dev builds go to `build.noindex`; `just clean-apps` unregisters strays. |
| **S5** | Launch arguments saved as shared settings | Not reproducible; closed. |
| **F16** | Table editing failures on macOS 27 | A test-harness fault, not an editor bug. |

### Earlier milestones

| # | Milestone | Status |
|---|---|---|
| **M0** | Repo setup: remotes, `rerere`, tracking scripts, notes | done |
| **M1** | Upstream contributions: advisory, CSP, URI allowlist | closed out 2026-10-01: the advisory was accepted, the containment, CSP and link PRs were closed (the link guard was redone upstream in a smaller form). Further contributions are prepared in `inquinity/markdown-preview`. |
| **M2** | Identity and release: team, bundle IDs, app group, release pipeline | done |
| **M2b** | New app icon | done |
| **M3** | Deprivileging: telemetry stubbed, Sparkle removed, `network.client` dropped | done |
| **M3b** | Quick Look CSP | done |
| **M4** | Containment: `md-asset:` confinement | shipping here; open upstream |
| **M5** | Distribution: notarized DMG, Homebrew tap | done |
