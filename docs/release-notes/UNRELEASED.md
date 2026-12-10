# Unreleased

<!--
Add a bullet below in the same commit as any change a Belvedere user would
notice or want -- the test for every line is whether a reader cares. Not what
Belvedere declined, not upstream's version numbers, not About-box or license
housekeeping. Changes that come from a Markdown Preview sync go under a
"### Upstream features included in release" heading. At release,
scripts/compose-release-notes.sh builds <version>.md from this file; this comment
and the heading above are dropped. See docs/RELEASING.md.
-->

- **Make Belvedere the default, and the Quick Look preview, from Settings.** A new Defaults pane shows which app opens Markdown files and which previews them when you press space in Finder. One button makes Belvedere the default app; another turns Belvedere's Quick Look preview on and turns off other apps' Markdown previews, with no Terminal needed.
- **About shows the build number.** The About box and Settings ▸ About read "Version 2.3.0 build 23" (the version, then the build number); a build made from source adds its own number and the commit it came from, so it cannot be mistaken for the release it started from.
- **Tables whose lines end in spaces are tables in the editor.** A table with two spaces after each line (a common hard-line-break habit) showed as raw `| a | b |` text in edit mode, with a plain text menu on right-click, though reading mode drew it correctly. It now shows as the editable grid with the Row and Column menu. Editing such a table tidies it: the trailing spaces are dropped from its lines.
- **A file opens in one window only.** Opening a file that another window or tab already shows, from the sidebar, a link, Back or Forward, Go to File, ⌘O, Finder or the Dock, brings that window forward instead of making a second copy, so two windows can no longer hold different edits of one file. That includes the same file reached through a symlink or another spelling of its path.
- **Renaming a file over an open one no longer closes a window with unsaved edits.** When a file is moved onto the path another window shows (a replace in Finder, `mv -f`), a window that has edits stays open, and so does a window that is on another file. Only a window with no edits is closed. A window that followed a link to another file is no longer retitled after the file it left.
- **Drop a folder on a window to open it.** Drag a folder from Finder onto the reading view, the editor or the sidebar and it opens in that window's sidebar, as File ▸ Open Folder… does; the file you are reading stays put, and unsaved edits are untouched. Drop one or more Markdown files on the reading view or sidebar and each opens as it would from Open. Anything else dropped there, or two folders at once, does nothing. In the editor only a folder is taken; other drops are the editor's own, as before.
