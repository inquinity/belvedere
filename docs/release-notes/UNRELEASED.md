# Unreleased

<!--
Add a bullet below in the same commit as any change a user would notice: the test for every line is
whether a reader cares. Reader value only, not internal housekeeping and not what was declined. At release,
scripts/compose-release-notes.sh builds <version>.md from this file; this comment and the heading above
are dropped.
-->

- **Dev builds through Homebrew.** `brew install --cask belvedere@dev` follows the newest of the latest
  release and the latest dev build, so you can try changes before they are released. It replaces the
  `belvedere` cask rather than sitting beside it; see the README.
