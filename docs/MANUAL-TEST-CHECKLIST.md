# Manual test checklist

What to look at before handing out a build, and how to tell a pass from a
failure. Written for whoever is doing the release check — which is usually one
person with a laptop, not a CI job.

Two things this exists to prevent:

- **A known limitation read as a regression.** Time gets spent re-diagnosing
  something already understood.
- **A regression read as a known limitation.** Worse, and it has already
  happened here: Mermaid did not render in Quick Look for several releases and
  was written off as expected behaviour. It was a bug, and it is fixed — a
  failure there now is a real regression.

Fixtures under `tests/fixtures/` carry their expectations **in the document
itself**, as `EXPECT` / `FAIL IF` notes you read while looking at the rendered
page. This file covers `samples/`, which is upstream's and deliberately left
unannotated so it merges cleanly.

## If you changed behaviour, re-read the expectations first

**Before running this checklist against a change, re-read the `EXPECT` notes in
every fixture the change could touch, and fix any that are now false.** Do it in
the same commit as the behaviour change, not afterwards.

This is not tidiness. A stale expectation asserts the *opposite* of what the
code now does, and a tester trusts it — so the failure mode is reporting a
correct result as a bug, or worse, reading a real regression as a known
limitation. That has happened five times in this repository:

- `path-traversal.md` said containment did not exist, three releases after it
  shipped.
- The Mermaid example described a fixed bug as an accepted Quick Look
  limitation — which is exactly how the bug survived several releases in the
  first place.
- `post.md` told a tester to expect a broken-image icon for a missing file
  after placeholders replaced them.
- `post.md` gave one expectation for both surfaces after they diverged, so
  Quick Look read as failing when it was correct.
- `inline-html.md` said to expect nothing where a placeholder now appears, and
  called task checkboxes unclickable after clicking them became a feature.

Every one was written accurately and went stale when something else changed.
The fixtures are only useful while they are true, so treat them as part of the
behaviour rather than as notes about it.

## Before you start

```bash
./bin/build.sh
SOURCE_APP=build.noindex/Belvedere.app ./bin/install.sh   # required for Quick Look to register
qlmanage -r && qlmanage -r cache
```

Quick Look will not pick up a new build until the app has been in
`/Applications` and launched once. If Quick Look looks stale, it is stale.

## 1. Security fixtures — read the notes in the files

| File | What it proves |
|---|---|
| `tests/fixtures/security/inline-html.md` | Sanitisation. **Most sections collapse to nothing, and that is the pass.** Judge the *control*, not the words: a stripped element leaves its text behind, so the credential section may show an inert "Sign in" with no button under it. A **text field you can click into**, or a button that behaves like one, means stop and do not ship. Also check the task list still toggles — clicking a checkbox writes back to the file. |
| `tests/fixtures/security/path-traversal.md` | Containment. Every image must be a placeholder naming the file, with a **Load** button — these sit outside the document's folder, so the reader is offered the choice. Clicking Load must report a failure, never show contents: any file contents on screen is a document reading files it has no right to. |
| `tests/fixtures/security/remote-beacon.md` | Tracking pixels. Nothing loads on open: every image is a placeholder naming the host, page still styled normally. In the app window each offers **Load** — that is the reader asking, and it is the only thing that reaches the network. Quick Look offers no button. **Load all** must not appear for these; it covers local files only. |
| `tests/fixtures/security/remote-svg-badge.md` | SVG badges. Two shields.io badges are placeholders on open; **Load** shows each badge. A click is a real request to `img.shields.io`. Its second half, `hostile-svg-test.md`, needs the local server below. |
| `tests/fixtures/security/drop-on-reader.svg` | Drops. Drag it from Finder onto a reader, onto the editor (⌘E) and onto a Mermaid diagram popup, then drag a web link from Safari onto a reader. **Nothing must happen** on a reader or popup: the document stays. In the editor, CodeMirror inserts the file's text instead, which is a pass; saved and read back, the box draws reading "Inert", its script removed by the sanitizer. The picture replacing a document is a failure; **SCRIPT RAN** anywhere means stop and do not ship. Drop on the window's content, not the Dock icon: the Dock opens files as documents, and Belvedere refuses an SVG with "cannot open files in the SVG image format", which is correct and tests nothing here. App window only. |
| `tests/fixtures/relative-assets/post.md` | The other half: containment must not break *legitimate* relative images. Two must render, two must not. |
| `tests/fixtures/link-guard/link-guard.md` | Clicked links to local files. Three links must bring up the "shown in Finder, not opened" sheet (one names **Calculator.app**, the symlink's real target); three must open with no sheet. **Calculator starting, or Terminal opening, means stop and do not ship.** App window only; Quick Look does not open local links. |

Open each in **both** the app window and Quick Look. They resolve assets by
different mechanisms and have failed independently before.

### Why "it looks empty" is not the same as "it is safe"

DOMPurify defaults to `KEEP_CONTENT: true`: a forbidden element is removed and
its children are **kept and reparented**. That has bitten this project twice,
in opposite directions.

- **A real hole read as safe.** `FORBID_TAGS` listed `form`, so `<form>`
  disappeared — while the `<input>` and `<button>` inside it survived on their
  own and drew a working credential prompt. The automated test asserted
  `forms == 0`, which was true, and passed for as long as the bug existed. The
  fix forbids the controls; the test now counts them.
- **A pass read as a failure.** With the controls forbidden, the button's label
  survives as ordinary text. "Sign in" on screen with nothing behind it is the
  system working.

So the question to ask of this fixture is never "is the section empty" but
**"is there anything here I can type into or click".**

### Proving no request left the machine

A blocked placeholder is consistent with the request being refused *and* with the
host simply not resolving. To confirm the block itself, watch the network while
opening `remote-beacon.md` — and do not click **Load**, which is a request you
made and should appear:

```bash
sudo tcpdump -n -i any 'tcp port 80 or tcp port 443' | grep -i example
```

Nothing should appear. This is the check that actually distinguishes "blocked"
from "failed to connect", and it is worth doing when the CSP changes.

### Checking click-to-load for remote images

The other half needs a host that answers, which `example.invalid` never does.
Serve one locally instead, so the whole check stays on the machine:

```bash
mkdir -p /tmp/mdshots && cd /tmp/mdshots && python3 -m http.server 8731 --bind 127.0.0.1
```

Point a document at `http://127.0.0.1:8731/<an image you put there>` and open it
in the app window. Expected, and each line is a separate claim:

- On open: a placeholder, and **no request in the server log**.
- One click on **Load**: the image appears, and the log shows **exactly one**
  GET. Click a second remote placeholder and it asks again — grants are never
  remembered, not even for the same host.
- A URL on a host that does not resolve: `load failed: no answer from the host`,
  and the button is removed.
- A response that is not really an image: `load failed: not an image`. Serving
  it as `Content-Type: image/png` must not change that — the bytes are what is
  checked.
- An SVG loads. Serve `tests/fixtures/security/` instead and open
  `hostile-svg-test.md` there, which points at `hostile-badge.svg`. Load it: a grey "inert" badge and **one** GET in the log.
  A red badge, or one reading "SCRIPT RAN", means its script ran because it
  was shown as a document rather than drawn as an image. (No alert can appear
  either way; the app shows none.) The same file loaded as a local image
  outside the document's folder must look the same.
- A redirect to a `file:` URL must be refused without reading the file, and a
  redirect chain must stop after three hops. Both need a server that redirects;
  `docs/FORK-NOTES.md` (*Click-to-load for deferred content*) records what was verified and how.
- An oversized response — one that declares 100 MB, and one that declares no
  length and never stops — must both come back `load failed: too large`, the
  second with the server reporting a broken pipe. Watch the app's memory in
  Activity Monitor while it runs: it must stay flat.
- In **Quick Look**, the same document shows the same placeholders with **no**
  Load button at all.

## 2. Upstream samples

| File | Expected | Notes |
|---|---|---|
| `samples/full.md` | Everything renders | The broad smoke test |
| `samples/codeblocks.md` | Syntax highlighting, working copy buttons, **Mermaid diagram renders** **and shows all five HUD controls** (zoom out, reset, zoom in, fill width, open in window) | Mermaid in Quick Look was broken until 1.0.3. It must render now, in **both** surfaces. **Count the HUD buttons, don't just check the diagram drew:** the controls are emitted as article HTML and pass through the sanitiser, so a sanitiser change can delete them while the diagram still renders perfectly. That shipped in 1.0.4 and 1.0.5 |
| `samples/mermaid-heavy.md` | Ten diagram types render | Only diagrams near the viewport render at first; the rest fill in as you scroll. **That is the design, not a failure** — rendering is gated on an `IntersectionObserver` |
| `samples/long-footnotes.md` | Footnote links jump both ways | |
| `samples/navigation.md` | In-document links work | |
| `samples/rtl-test.md` | Right-to-left text lays out correctly | |
| `samples/toml-frontmatter.md` | Frontmatter handled, not dumped as body text | |
| `samples/callouts.md` | Each section matches what it says for **Extended** and, after switching Settings ▸ General ▸ Reading ▸ *Markdown flavor*, for **GitHub**; open documents re-render when you switch | Check it in Quick Look and in an exported PDF too, in light and dark. In the editor, a callout and a plain quotation are spaced like the reading view's; after a change of flavor, leave and re-enter Edit Mode first. A folded callout prints, and exports to PDF, with its body showing |

## 3. Surfaces

Check each sample in the surface it matters for:

- **App window** — the main reader
- **Quick Look** — select the file in Finder, press space. The copy button
  must not overlap the document text (it had no clearance at all before 1.0.3)
- **Print / PDF export** — Mermaid and maths must appear in the output, not
  just on screen. Output comes from a hidden copy of the page, so check the
  output itself, not the window behind the dialog
- **Editor** — open, type, save

## 4. The About box

Two surfaces, and they must agree — the app menu's **About Belvedere** panel and
**Settings → About**. `AboutCopy` is shared between them so they cannot drift,
but the panel and the SwiftUI pane lay it out independently, so look at both.

| Check | Why |
|---|---|
| Version reads `Version 1.1.0`, once | The panel supplies the word "Version" itself. Passing an already-prefixed string renders **"Version Version 1.1.0"** — it did, during this work |
| The version line shows the build number; a dev build adds its commit | A release reads `Version 2.2.0 build 22`. Any other build reads `Version <target> build <n> · de8c399+` — the build number, then the commit, with `+` for uncommitted changes — and one run from Xcode reads `· dev build`. The build number is an odometer: it goes up with every build. Check this line to confirm you are testing the build you think you are |
| Tagline and security line both present | The security line is a **claim about behaviour**. If the app ever connects on its own, or stops blocking remote content by default, the line is false and must change with the code |
| The tagline breaks after "viewer," in the **menu panel** and runs on one line in **Settings → About** | Deliberate, not a bug. The panel is narrow enough to wrap mid-clause, so it uses its own localized string with the break in it (`taglineWrapped`); the pane is wide enough for the unbroken form |
| The security line breaks after "on its own." in **both** | Two different guarantees — the app, then document content. They should not run together |
| The repository link opens `github.com/inquinity/belvedere` | |
| **Acknowledgements**, below it — with a little space between the two links in the menu panel — opens `Acknowledgements.md` in the default Markdown app: one line each for Markdown Preview, swift-markdown, swift-cmark and the six JavaScript libraries, "*X* is used under the *license*", each license a link to that project's repository | A file rather than an in-app window, on purpose: the standard About panel opens its links itself, so a file is the one target both About surfaces can share. The license texts are not on the page by design; they ship in `Contents/Resources` |
| Open **Acknowledgements** (About ▸ Acknowledgements) and press ⌘E: an explanation appears and there is **no editor**. Repeat with File ▸ Open… on the same file in **another** Belvedere, such as `/Applications/Belvedere.app/Contents/Resources/Acknowledgements.md` while you run a build from `build/`: also refused. Then `codesign --verify --deep --strict` on both apps must still pass | The page lives inside a signed bundle, and a dev build and an installed Belvedere are the same developer, so one can modify the other. Since 1.3.1 any document inside an application bundle cannot be edited, so there is nothing to save; before that a read-only flag was the only guard. Testing only the running app's own copy missed this once |
| On that same page choose **Save As…** and pick your Desktop: the copy is written and the window follows it, and the copy *can* be edited. Choosing a location inside `Belvedere.app` in the panel is refused with the same explanation | Save As… to a copy is the supported way to change a bundled page |
| With any document, File ▸ Export (HTML) and choose a folder inside `Belvedere.app`: refused, nothing written | The export panel is one of the places the guard is applied |

## 5. Saving and leaving edit mode

From the Save-button work, offered upstream in [PR #379](https://github.com/pluk-inc/markdown-preview/pull/379) and closed there without merging, so it is ours alone.

| Check | Why |
|---|---|
| The default toolbar has an icon-only **Save** button after Edit — not beside Share, whose icon it mirrors — dimmed with nothing to save, lit after the first keystroke. Check the default set in *View → Customize Toolbar…* | Belvedere keeps Save in the default toolbar; Markdown Preview does not. That is a deliberate difference, not a merge mistake |
| Leaving edit mode (toolbar, ⌘E, Escape) with changes asks **Save / Revert… / Continue**; with no real change it asks nothing | Typing a character and deleting it leaves "Edited" showing, but there is nothing to decide, so no prompt |
| Escape on that prompt means **Continue**: back to preview, draft kept, file on disk untouched | Escape is itself one of the ways out; pressing it twice must neither lose nor write anything |
| After Continue, **⌘S** and File › Save… still write the draft | They used to be disabled there — the only way to write the draft was to close the window |
| Revert… and File › **Revert to Saved** (⌘R) confirm first; on that sheet Return does nothing and Escape cancels | Deliberate: Cancel takes Escape and Revert is marked destructive, so Return can never discard edits |
| **Save As…** opens a panel pre-filled with the current name and folder; the window follows the new file and the original is untouched | Offered with or without changes. An untitled document gets the same panel as Save |
| Menu states: Save and Revert to Saved **off** with nothing changed; Save As… **on** for any open document | Revert also stays off for an untitled document — there is nothing on disk to go back to |
| Settings › General › Editing › *Leave edit mode without asking to save* restores the silent exit | Off by default; takes effect on the next exit without reopening the window |

## 5b. Opening a folder

**File ▸ Open Folder…** has its own panel that can only choose folders, and no shortcut.
Go to File… (it was Search for Document) keeps ⇧⌘O. Open `tests/fixtures/relative-assets/post.md` first.

| Check | Why |
|---|---|
| File ▸ Open Folder… is in the File menu, right after Open…, with no shortcut, and Go ▸ Go to File… shows ⇧⌘O and File has no search item | Added with the fix for opening folders from inside the app. ⇧⌘F is kept free for a future search of text in the folder |
| Pick `tests/fixtures` and press **Open**: the sidebar roots on `fixtures` and the shared logo in `post.md` renders | The folder widens the document's boundary |
| With nothing selected in the panel, **Open** is enabled and chooses the folder being shown | The old Open… panel disabled it, so a reader could not choose the folder they were in |
| Selecting a folder in the panel and pressing **Open** chooses it and does not drill in | The reported fault in Open… |
| With every window closed, File ▸ Open Folder… still works and opens a window on the folder | It is the app's own command, not a window's |
| Go to File with no folder open shows **Open Folder…**, and the button opens this same panel | It used to open the Open… panel |

| Drop a folder on the Belvedere icon in the Dock: the folder opens, and the sidebar roots on it | `Info.plist` now declares folders as something it can open. Launch Services reads that when the app is first registered, so after a rebuild it may need `lsregister -f` on the app |
| Belvedere is not the default for folders, and Finder's right-click menu offers no Open With for one | It is ranked Alternate, so it must never take over folders. Checked 2026-10-01: Finder shows no Open With for a folder, which is acceptable |

### Dropping on a window

Drag from Finder. Use `tests/fixtures` (a folder), two folders, `.md` files, a `.png`, and an application.

| Check | Why |
|---|---|
| Drop `tests/fixtures` on the reading view of a window that shows a file: the sidebar roots on it, the file stays as it was | The drop does what File ▸ Open Folder… does |
| The same on the sidebar (files list and contents list), and on a window with no file open | Every part of the window takes it |
| In edit mode (⌘E) with unsaved text, drop a folder on the editor: the folder opens, the text and cursor are untouched, and nothing asks | A boundary change must not touch an edit |
| Drop two folders at once: the cursor shows no drop and nothing happens | One window shows one folder |
| Drop one folder with a `.md` file in the same drag: only the folder opens | One drop does one thing |
| Drop one or more `.md` files on the reading view or sidebar: each opens as Open would (a new window or tab per the tab setting); the shown file is not replaced; a file already open anywhere just comes forward | Same route as Open and the Dock, so one window per file holds |
| Drop a `.md` file or the SVG fixture on the editor: CodeMirror inserts the file's text as it did before, and no window opens | In the editor only a folder is taken; anything else is the editor's own |
| On the reading view, drop a `.png`, an `.app`, or `tests/fixtures/security/drop-on-reader.svg`: no drop cursor, and nothing happens. The page never navigates | Anything unrecognised does nothing, as the security fixture requires |
| Select text in the editor and drag it within the editor: it still moves as before | A drag that is not a file is the editor's own |
| Drag a folder over a window, then away without dropping: the cursor goes back to normal and nothing opened | |
| In a document with a link to a folder (`[x](file:///tmp/)`), drag the rendered link onto the reading view: nothing opens | A drag that starts inside the app is never taken as a folder drop |

## 5c. Editing a table

Open `tests/fixtures/editor/table-cells.md` and follow the numbered sections in it; each
carries its own **EXPECT** and **FAIL IF**. Do this on every macOS version you ship for,
and always on a new one.

| Check | Why |
|---|---|
| Section 1: clicking a formatted cell reveals its Markdown with the caret where you clicked | Nine automated tests of this failed on macOS 27 because the test harness had no window, not because of the editor. They pass now, but only a real window on macOS 27 proves the editor itself |
| Sections 2 to 4 and 6: drag-select, format, link and leave edit mode | The remaining automated table tests cover these with synthetic events |
| Section 7: a table whose lines end in two spaces is a grid, with the Row and Column menu on right-click | Lezer's table grammar rejected such a table, so the editor showed raw text while reading mode drew it. `samples/full.md`'s Tables example is one |
| Section 5: Tab, Shift-Tab and Enter select the next cell's text | Found by hand on 2026-10-03: they only moved focus, and the shaded cell looked selected when it was not. Fixed for 2.0 |

Not covered by this fixture: row and column editing, pasting a table, and right-to-left or CJK cells.

## 5d. Content width

Use a long document, such as `docs/FORK-NOTES.md`, so there is something to scroll.

| Check | Why |
|---|---|
| A new window shows **Full Width**: widen it and the text follows; narrow it and the text follows back down | The saved default is Full Width. Before 2.0 a wide window was mostly margin |
| Scroll to the middle, then View ▸ Content Width ▸ **Quick Look Width**: the same text is still at the top of the window, and the text is now a centered column | Changing the width re-renders the page, which used to jump back to the top |
| The same, switching back to **Full Width** | |
| Open a second window: it is still Full Width. Only the first window changed | View ▸ Content Width is per window and is not saved |
| Quit and reopen: the window is Full Width again | Not saved |
| Settings › General › **Default content width** ▸ Quick Look Width: **no open window or tab changes**; open a new window and a new tab: both use Quick Look Width | The default reaches new windows and tabs only. Open ones keep the width they opened with |
| With the View menu open, the check mark is on the front window's width, and moves when you switch windows | The menu follows the front window, not the default |
| Press ⌘E in each width: the editor column matches, and changing the width while editing re-flows it and keeps your place | The editor follows the same width |
| Change **Font** in Settings while scrolled halfway: the position holds | Any setting that re-renders the page had the same jump |
| `docs/FORK-NOTES.md` paragraphs run to the window's edge in Full Width, not to column 85 | Reflow, the default, is how a README shows; hard-wrapped files use the window |
| View ▸ **Single New Lines** ▸ **Break (like a comment)** shows the source line ends in that window only; a second window and a new tab still reflow; back to **Reflow** reflows, and the place holds | Per window, not saved |
| Settings › General › **Single new lines** ▸ Break: no open window changes; a new window and a new tab show the source line ends | The default reaches new windows and tabs only |

Not covered here: Quick Look itself, which does not change.

## 5e. Windows and folder boundaries

Needs a second folder, such as `samples/` next to `tests/fixtures/relative-assets/`. Turn on
Settings ▸ General ▸ **Open documents in tabs** for the first row, then turn it off again.

| Check | Why |
|---|---|
| With a window open, **File ▸ New** (⌘N) opens a separate window, not a tab, whether or not *Open documents in tabs* or macOS's *Prefer tabs* is on | ⌘N used to join the front window's tab group |
| **File ▸ New Tab** (⌘T) still opens a tab | Tabs stay an explicit choice |
| ⌘O in any window, then choose a file that is already open in another window: that window comes forward and no second copy opens | One file, one window. A file that is not open gets a new window |
| Click a file in a window's sidebar that no window has: it loads in that window | Sidebar selection is not ⌘O |
| In window A open `a.md`; in window B open `b.md` and its folder. In B, click `a.md` in the sidebar: A comes forward, B stays on `b.md`, and no second copy opens | One file, one window, from the sidebar too |
| The same, with `a.md` open as a tab, as a minimized window, and in a window on another Space: that tab is selected, that window comes out of the Dock, or you are taken to it | Whichever way a window is hidden, it is the one shown |
| In B, follow a Markdown link to `a.md#some-heading` while A has `a.md`: A comes forward scrolled to that heading, and B is unchanged | A link into an open file goes to it, fragment included |
| In B, with a link to `a.md` followed earlier and then `b.md` followed after it, press Back to `a.md` while A has it open: A comes forward, B stays on `b.md`, and B's Back and Forward buttons are as they were | Back and Forward stop at a file another window owns; they never change B's history |
| **Go to File** (⇧⌘O): choose a file another window has, once for each way the palette can open it (this tab, a new tab, a new window): that window comes forward each time | The palette follows the same rule, whichever open option you pick |
| `ln -s a.md link.md` beside it, then open `link.md` with File ▸ Open while A has `a.md`: A comes forward | A symlink is the file it points at. The same for the `/private/var` spelling of a path |
| In A, switch to edit mode and type something without saving. From B, open that file (sidebar, link, ⌘O): A comes forward with the typed text still there, and nothing asks or saves | A request for an open file must never touch its edits |
| Open `relative-assets/` as a folder in window A and a different folder in window B. In B, open a document that links an image in A's folder with `../`: the image stays blocked in B | Each window has its own boundary |
| Drag a tab out into its own window: its folder and what it may read stay what they were | The boundary belongs to the tab, and does not follow another window |
| In Terminal, run `open "belvedere://file/<full path of a folder>"`: a sheet asks to open the folder, with Cancel and Open Folder. Cancel changes nothing; Open Folder shows the folder in the front window's sidebar | A link can come from a web page. Finder, the Dock and Open With open a folder without asking |
| Settings ▸ General ▸ *Optimize renderer performance*: on by default. Quit every other copy of Belvedere first, and open the document with File ▸ Open in the copy under test: every copy is called *Belvedere* in Activity Monitor and shares one bundle ID, so a file opened from Finder can land in the other copy. In Activity Monitor choose View ▸ All Processes, Hierarchically and expand *Belvedere*: each reader page is a row called *about:*. With a document open, turn the setting off: one fewer *about:* row within a few seconds; the next document still opens. Turn it on again: about a second later the extra row is back | Off frees the prepared reader at once, not at the next window; on prepares one again while documents are open |

### Rename onto a file another window shows

Do no harm is the test: no edit is lost, no file on disk changes, a file can always still be opened.
Window A shows `draft.md` and window B shows `final.md`. In Terminal run `mv draft.md final.md` (or rename
in Finder and choose Replace).

| Check | Why |
|---|---|
| Neither window edited: one window closes and one stays, on `final.md`; the one that stays is the window that already had `final.md` | Two windows must not keep one path |
| A has unsaved edits (edit mode, typed, not saved) and B is clean: B closes and A stays with its text | A window with work in it never closes |
| B has unsaved edits and A is clean: A closes and B stays | The same, the other way |
| Both have unsaved edits: neither closes. Saving in one then raises the changed-on-disk sheet in the other, not a silent overwrite | Work is never discarded; the disk-change handling covers the rest |
| Window A opens `a.md` and follows a link to `b.md`; window B opens `a.md` again and has unsaved edits; window C has `c.md`. Run `mv -f a.md c.md`: B stays with its edits, C closes, and A (still on `b.md`) keeps its title and stays | AppKit used to close the window with edits and retitle A, because a document kept presenting the file it was opened with |

## 5f. Link destination bar and Go to File

| Check | Why |
|---|---|
| Hover a web link in the reading view: a small bar at the window's bottom-left shows the full address, and it goes when the pointer leaves | The destination the document really links to, not what its text says |
| Hover a link whose text says one address and whose target is another (`[github.com/x](https://example.org/y)`): the bar shows `example.org`, not the text | The reason for the feature |
| Hover a relative link to another file: the bar shows that file's full path. A `#section` link shows `#section` | Resolved target, shown as the file |
| Hover a very long link: the host stays whole and the middle of the path is cut with … | A reader must always be able to judge the host |
| The bar never takes a click: click through where it sits over a link | It is drawn over the page |
| Not in Quick Look, and not in edit mode | App window reading view only |
| Go to File: type `man` in a folder with `remote-beacon.md`: it is not offered. `ug` still finds `user-guide.md` | Letters scattered through a name no longer match |
| Settings › General: *Highlight outline section under the pointer* has a subtitle and an ⓘ that opens a popover | The setting explains itself |

## 5g. The open file changes on disk

Use a scratch copy of any note, opened in the app window. Change it from Terminal with `printf` or
`cat >>`, or with another editor.

| Check | Why |
|---|---|
| Reading view, nothing unsaved: append a line from Terminal. The new text appears within a second, no prompt | The default is to reload |
| Delete the file, wait two seconds, write it again. The new text appears; then append once more and it appears too | The watcher used to go deaf after a slow recreate |
| Replace the file by renaming another file over it (`mv new.md note.md`). The text appears, and a second replace works too | Atomic saves by editors and tools |
| Edit mode, nothing typed: append from Terminal. The editor shows the new text with no prompt | Nothing unsaved is at risk |
| Edit mode, type a few characters, then append from Terminal before autosave. A sheet says the file changed on disk, with **Save As…** (default), **Overwrite**, **Discard My Edits** and **Cancel** | Unsaved edits are never replaced without a choice |
| In that sheet, **Cancel**: your edits stay; the same file text does not ask again; a different change asks again | A declined prompt must not nag |
| **Discard My Edits**: the editor shows the file's text and the unsaved mark goes | The file's version wins |
| **Overwrite**: the file now contains your edits, and editing continues | Your version wins |
| **Save As…**: a save panel opens; after saving the window follows the new file, and the original still has the other app's version | Neither version is lost |
| Leave edit mode with **Continue** so the edits stay as a draft, then append from Terminal: the same sheet appears | A kept draft is also unsaved work |

## 5h. Printing, export and tables

Follow `tests/fixtures/export/docs/export-and-tables.md`; each section carries its own
**EXPECT** and **FAIL IF**.

| Check | Why |
|---|---|
| Section 1: an image outside the boundary stays out of every output until loaded; a loaded one, and one inside an opened folder, are in every output | Printing and export work from a hidden copy of the page with its own image handler. It must apply the boundary the reader is showing, which only a real window with an opened folder proves |
| Section 2: every column on paper, words whole, Scale refits | Tables are measured and fitted in WebKit; the automated tests check text positions in PDFs, not what a person sees |
| Section 2: the reading view does not change while a dialog is open | The old export switched the live page into print mode |
| Section 3: Expand Table from the reader and from the editor | A separate window with its own page |
| Section 4: printing from Finder shows the dialog | It used to quit the app |

## 5i. Features from the third upstream round

| Check | Why |
|---|---|
| *File → Export… → EPUB Book* on `tests/fixtures/export/docs/export-and-tables.md` with its folder opened; open the book in Books: headings in the table of contents, pictures present, the image outside the folder absent unless loaded first | The book's pictures are captured from the hidden export page, which must hold the reader's boundary |
| Drag a table's header divider; then print, export and Expand Table: all at natural widths. In Expand Table, scroll a long table: the header row stays | Dragged widths are for reading only |
| *Settings → General → Reading → Text alignment* → Justified: prose justifies at once in open windows; reopen a Quick Look preview: it follows | A new reader setting shared with Quick Look |
| Edit Mode on `samples/editor-math.md`: formulas render; click one: its source opens; ⇧⌘E: plain text, nothing hidden; ⇧⌘E again and leave and re-enter Edit Mode: the style holds | Live math and source mode are new editor states |
| Select text in the reader: the inspector shows word and character counts; *Edit → Copy as Plain Text*, paste into TextEdit (plain): no `**`, `#` or `|` | New copy path and host message |
| In a folder opened with *Open Folder…*, *+ → New Empty File*: the file appears for renaming with no prompt. Then open a file on its own (*File → Open…*) from a folder you have not opened, *+ → New Empty File*: Belvedere asks to allow writing, the file appears for renaming; make a second file: no second prompt; quit and relaunch, make another: it asks again. In that prompt, choose a wider folder: nothing is written | Write access must last only until quit, and only for the project folder |
| Open a folder, show a local file, then click a file in it that is not downloaded (iCloud Drive, *brctl evict* the file first): a Loading panel, and a spinner on its navigator row, until it shows. In a freshly opened folder window, with nothing shown yet, only the row spinner appears | Slow reads used to leave a blank window |

## 6. Release build

For a `--release` build, verify the artifact rather than trusting the log:

```bash
xcrun stapler validate "dist/Belvedere-<version>.dmg"
spctl -a -vvv -t open --context context:primary-signature "dist/Belvedere-<version>.dmg"
```

Both must pass. Then confirm the build is universal, and run it on **both** kinds of Mac:

```bash
lipo -archs "/Applications/Belvedere.app/Contents/MacOS/Belvedere"
lipo -archs "/Applications/Belvedere.app/Contents/PlugIns/belvedere-quick-look.appex/Contents/MacOS/belvedere-quick-look"
```

Each prints `x86_64 arm64`. Then open a document, edit one, open a Mermaid sample and press Space
on a `.md` file in Finder on an **Intel Mac running macOS 26**, and again on Apple silicon. Run
it natively; never under Rosetta (`arch -x86_64`), which tests nothing real.

Then **check it on a second Mac** — one that has never run this
app and never had the developer certificate. That is the only test of what a
colleague actually experiences, and it has caught problems that every local
check missed.

## Known limitations — not regressions

- **Math or a Mermaid diagram inside a table looks wrong in Expand Table opened from the reading
  view.** The window renders the table's displayed HTML again, and the sanitizer strips the
  inline styles KaTeX positions its symbols with. The table opened from the editor, and the
  document itself, are not affected.
- **Remote images do not load on their own.** Deliberate: it closes the
  tracking-pixel hole. Each shows as a placeholder naming its host, so README
  badges look like placeholders. In the app window, **Load** fetches that one
  image on a click; Quick Look names the image but offers no Load.
- **No automatic updates.** Sparkle is removed; new versions arrive through
  `brew upgrade --cask belvedere`.
- **The command line tools are gone.** The installer is orphaned and its
  Settings button was removed in 1.0.3.
- **A window opened with ⌘N is not merged into a tab group later.** It declines tabbing for its
  lifetime, so Window ▸ Merge All Windows skips it. That is what "always a window" means; ⌘T makes a tab.
- **Quick Look uses default settings until the app has started once after an upgrade.** The
  extension reads the renamed settings, which the app writes on its first launch. Open Belvedere
  once; the previews then follow your saved settings.
- **"Save as PDF" in the system print panel can be pointed inside an application.** It is the one
  write path that does not go through the app-bundle guard, and the path is the reader's own choice.

## Defaults pane (Settings ▸ Defaults)

Set up the failure first: with Markdown Preview installed, run `scripts/test-markdown-handler.sh --apply`
(a dry run without `--apply`). It makes Markdown Preview the default app for every Markdown extension
(macOS asks you to confirm), turns its Quick Look preview on and Belvedere's off, and resets Quick Look.
`--app PATH` uses another app instead; one with no preview, such as VS Code, leaves Markdown with no
Quick Look preview at all, which the pane shows as "No app".
`--restore --apply` gives both back to Belvedere afterwards. A rebuilt dev build registers its preview
again when launched, so run the script after launching the build under test.

| Do | EXPECT / FAIL IF |
|---|---|
| Open Settings | EXPECT **Defaults** in the sidebar right below General, and no Quick Look section left in General |
| Open **Defaults** | EXPECT "Default Markdown Application" names the other app with its icon, and "Quick Look Handler" names Markdown Preview with Belvedere's preview off. FAIL IF either reads "Checking…" for more than a moment, or "Cannot tell" (PlugInKit could not be reached) |
| Look at the layout | EXPECT the two status lines, then **Open Quick Look Extensions…** on its own line with its full title, then **Make Belvedere the Default App** and **Use Belvedere for Quick Look** side by side below it |
| **Make Belvedere the Default App** | EXPECT macOS asks to confirm; after you confirm, the line names Belvedere, the message says Belvedere now opens Markdown files, the button is disabled, and double-clicking a `.md` file in Finder opens it in Belvedere |
| **Use Belvedere for Quick Look** | EXPECT no Terminal and no prompt; the line reads Belvedere, the message names Markdown Preview as turned off, the button is disabled, and space on a `.md` file in Finder shows Belvedere's preview (check its Open with button) |
| With QLTextView or another plain-text previewer on, **Use Belvedere for Quick Look** | EXPECT it stays on: only previews that name a Markdown type are turned off |
| **Open Quick Look Extensions…**, turn Markdown Preview's back on, come back to Belvedere | EXPECT the line now reads "Belvedere or Markdown Preview" without reopening Settings, and the Quick Look button is enabled again |
| Run a dev build beside the installed app and make it the default | EXPECT the line names Belvedere with "The copy at /Applications" under its label (dev builds only; a release never shows it), and no error: macOS keeps one default per app, not per copy, and may pick the installed one |
