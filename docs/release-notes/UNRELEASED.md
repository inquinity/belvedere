# Unreleased

<!--
Add a bullet below in the same commit as any change a Belvedere user would
notice or want -- the test for every line is whether a reader cares. Not what
Belvedere declined, not upstream's version numbers, not About-box or license
housekeeping. Changes that come from a Markdown Preview sync go under a
"### Upstream features included in release" heading. At release,
bin/compose-release-notes.sh builds <version>.md from this file; this comment
and the heading above are dropped. See docs/RELEASE-AUTOMATION.md.
-->

- **⌘R reloads the file from disk.** File ▸ Revert to Saved now works on an unchanged document too, re-reading the file with no confirmation; with unsaved edits it still asks before discarding them.
- **Quick Look status in Settings.** Settings ▸ General ▸ Quick Look says whether Belvedere's Quick Look extension is on, with buttons to open System Settings and to copy the Terminal commands that re-register it, for when a space-bar preview of a Markdown file shows plain text.
