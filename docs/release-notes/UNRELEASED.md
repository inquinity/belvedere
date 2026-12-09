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

- **⌘R reloads the file from disk.** File ▸ Revert to Saved now works on an unchanged document too, re-reading the file with no confirmation; with unsaved edits it still asks before discarding them.
- **Quick Look status in Settings.** Settings ▸ General ▸ Quick Look says whether Belvedere's Quick Look extension is on, with buttons to open System Settings and to copy the Terminal commands that re-register it, for when a space-bar preview of a Markdown file shows plain text.
- **About shows the build number.** The About box and Settings ▸ About read "Version 2.3.0 build 23" (the version, then the build number); a build made from source adds its own number and the commit it came from, so it cannot be mistaken for the release it started from.
- **Tables whose lines end in spaces are tables in the editor.** A table with two spaces after each line (a common hard-line-break habit) showed as raw `| a | b |` text in edit mode, with a plain text menu on right-click, though reading mode drew it correctly. It now shows as the editable grid with the Row and Column menu. Editing such a table tidies it: the trailing spaces are dropped from its lines.
