# Releasing Belvedere → GitHub Releases and the Homebrew tap

**The procedure is `docs/RELEASING.md`** (the shared conventions for all four apps, copied here from the
homebrew tap): `just release` makes the release commit and the signed tag, `just publish <stage>` runs
`scripts/release.sh` one stage at a time, and the stages that leave this Mac need `--go`. This file keeps
Belvedere's own history and the reasons behind its decisions. The decisions below were written for the
2026-10 design, in which `just release <seg>` built the DMG before the commit and tag existed and
`scripts/publish-release.sh` published it; since 2026-11-30 the tag comes first and the DMG is built from
it, `scripts/publish-release.sh` is gone, and the cask is committed in the tap clone and never pushed by
the script. Where a decision below names the old script or `--draft`, read the matching stage instead.

## The flow

```sh
# 1. Accumulate release notes as you work: add a bullet to
#    docs/release-notes/UNRELEASED.md in the same commit as any change a reader
#    would care about.  Preview the composed notes at any time: just notes

# 2. If the scope grew, raise the target version (the file always holds the next release):
just bump minor            # or major

# 3. Cut the release: composes the notes, takes the next build number, commits "Release <v> build <n>",
#    makes the signed tag v<v>, then runs the check stage. Builds and pushes nothing.
just release

# 4. On this Mac, from the tag (each needs your go-ahead):
just publish build         # signs, notarizes and staples the app and dist/Belvedere-<v>.dmg
just publish notarize      # the tickets really are stapled
just publish verify        # the app is the release build of the tag; Gatekeeper accepts a quarantined copy

# 5. Outside this Mac (each needs --go):
just publish push --go     # main and the tag to origin
just publish draft --go    # the GitHub Release, as a draft with the DMG
just publish publish --go  # make it public, after checking the download against the recorded SHA-256
just publish cask --go --tap <path to the tap clone>   # bump + audit + commit belvedere and belvedere@dev in the tap clone
git -C <tap clone> push    # separate approval: the tap is shared

# 6. Start the next version:
just publish record        # commits "chore: start <next revision>"

# 7. Verify:
brew update && brew upgrade --cask belvedere
```

`just release` refuses to run with a dirty working tree, or when the target version is not above the
latest release tag; commit or stash anything unrelated first, including docs whose claims the release
makes stale.

## Dev builds

A published dev build is the dev track of `docs/RELEASING.md`: signed and notarized like a release,
published as a GitHub pre-release that is never Latest, and installed only through the `belvedere@dev`
cask. The release cask never sees it. It can come from any commit, so a fix branch can be tried on
another Mac before it merges; pushing its tag publishes that commit.

```bash
# 1. Notes must compose, as for a release (UNRELEASED.md is read, not moved).
# 2. Tag it: the next build number n, the signed tag dev-<v>-<n> on HEAD. No commit, nothing built or pushed.
just release --dev

# 3. On this Mac, from the tag:
just publish build --dev      # dist/Belvedere-<v>-<n>.dmg; About shows "<v> build <n> · <commit>"
just publish notarize --dev
just publish verify --dev

# 4. Outside this Mac (each needs --go):
just publish push --dev --go      # the tag only, never main
just publish draft --dev --go     # a draft pre-release, not Latest
just publish publish --dev --go   # public, still a pre-release
just publish cask --dev --go --tap <path to the tap clone>   # belvedere@dev only
git -C <tap clone> push           # separate approval
```

There is no `record` for a dev build. A release's `cask` stage writes `belvedere@dev` as well as
`belvedere`, so dev-track Macs move on to the release; it leaves `@dev` alone if `@dev` already holds a
newer build. `@dev`'s version is `<v>,<n>`, so `brew upgrade` sees a dev build of 2.4.0 and the 2.4.0
release as different versions.

## Key decisions

### 1. A separate publishing script, not a `build.sh` flag (then `scripts/publish-release.sh`, now `scripts/release.sh`)

`build.sh`'s scope is "build locally". Publishing is a different concern and has to be
independently re-runnable when step 6 succeeds but step 7 fails. `build.sh --release`
keeps producing the DMG; `publish-release.sh` ships one that already exists.

Not GitHub Actions: the Developer ID identity and notary profile live in the local
login keychain by design (see `FORK-NOTES.md` — the fork stays off cloud infra). CI
notarization is a separate, larger project. Deferred.

### 2. The script validates a human release commit; it does not create one

Preconditions it enforces: clean tree, on `main`, `HEAD` tagged `v<v>`, `HEAD` subject
is `Release <v> build <n>`, `Version.xcconfig` marketing version equals `<v>`,
`dist/Belvedere-<v>.dmg` exists and `stapler validate`s. Then it does only the push,
the GitHub release, and the cask bump.

Release commits are permanent history on a published branch — a script silently
committing to `main` is what the High-risk gate in `CLAUDE.md` is about. You review,
commit, and tag; the script does the mechanical outward steps.

### 3. Emit `Belvedere-<v>.dmg` (no space) from `package_dmg` directly

One line in `build.sh` (`dmg_path="$DIST_DIR/$APP_NAME-$version.dmg"`, volume name
unchanged) means `scripts/publish-release.sh` uploads the DMG verbatim. `FORK-NOTES.md`'s
`dist/Belvedere 1.1.0.dmg` mention is left as-is — that is the historical name of the
1.1.0 artifact, built before this change.

### 4. Release notes come from a required per-version file, accumulated as work lands

The fork keeps no changelog file: upstream's `CHANGELOG.md` was removed in 2.0, and the
per-version files in `docs/release-notes/` are the record. `gh --generate-notes` is noisy for this commit style. So:

- **`docs/release-notes/UNRELEASED.md`** is a running list. When a change is one a
  Belvedere user would notice or want, the same commit adds a bullet here — the
  `README.md` / fixture rule from `CLAUDE.md` ("documentation that describes behaviour
  is part of the behaviour") applied to release notes.
- **The test for every line is whether a reader cares.** The notes say what changed for
  someone using Belvedere. They do not carry upstream's version numbers, what
  Belvedere declined from upstream, what it carries on top of Markdown Preview, or
  About-box and license housekeeping: those are ours to track, in `docs/FORK-NOTES.md`
  and `docs/Upstream-Changed.md`. Changes that arrive with a Markdown Preview sync go
  under a *Upstream features included in release* heading, written for readers, with
  no PR numbers — on Belvedere's release page a bare `#123` would link to Belvedere's
  own `#123`. (Until 1.3.0 the notes also had a "Based on Markdown Preview x.y.z"
  line, a "Changes on top of" section from `ON-TOP-OF-UPSTREAM.md`, and a generated
  list of upstream commits; all three were dropped by that test.)
- `just release` runs **`scripts/compose-release-notes.sh`**, which writes
  **`docs/release-notes/<v>.md`** as `# Belvedere <v>` and *New in this release* from
  `UNRELEASED.md`, and the release commit resets `UNRELEASED.md` to the stub.
- HTML comments are dropped, which is where maintainer instructions
  live. Composition fails — before the build, so no version is bumped — if
  `UNRELEASED.md` still holds the empty stub, or has instructions outside a comment.
  1.2.0's release page went out with its "# Unreleased" heading and instruction
  paragraph; that is the failure this closes.
- `scripts/publish-release.sh` passes `docs/release-notes/<v>.md` as `--notes-file` and
  refuses to publish if it is missing.

Notes live in **this repo**, next to the releases they describe, not in the tap repo —
the tap carries casks for several apps, so per-app notes don't belong there.

### 5. `--draft` mode, and dry-run by default

`--draft` → `gh release create --draft` and skip the cask bump, so nothing installs.
Promote later once the build is checked on a second Mac (the QA step `FORK-NOTES.md`
still wants) by re-running without `--draft`: `just publish --go`. Finding the release
already there, it re-uploads the DMG, refreshes the notes, publishes the draft
(`gh release edit v<v> --draft=false`), then bumps the cask. The usual preconditions
apply, so promote before anything else lands on `main`: `HEAD` must still be the
release commit.

A run without `--draft` publishes any draft it finds rather than refusing. Leaving it
a draft is never right: the cask bump would point `brew` at assets that aren't publicly
downloadable, so every install 404s. The same path recovers the draft `gh release
create` leaves behind when its upload fails and its own cleanup fails too.

The reverse is refused: `--draft` against a release that is already published stops
before touching it. It cannot un-publish the release, and because it skips the cask
bump, re-uploading the DMG would leave the cask's sha256 describing the old file, so
every install would fail its checksum. Re-run without `--draft` to re-publish.

The default run is a dry run that prints every command and mutates nothing; `--go`
makes it act.

### 6. Releases live on `inquinity/belvedere`; the tap holds only the cask

1.1.0 through 1.2.4 were first published as releases on `inquinity/homebrew-tap`,
because the source repository was private then and a cask cannot download from a
private repository without a token. The source is public now, and the tap's own README
already states the rule — an app's releases go on its own repository where that is
public — which `yatu` and `qltextview` follow. Belvedere was the exception. Moved
2026-09-28, for three reasons:

- **The tag and the release are the same object.** `just publish` already pushes `v<v>`
  to this repository; the release now attaches to that tag (`--verify-tag`). On the tap,
  `gh release create` cut a second, unrelated `v<v>` tag from the tap's own `main`.
- **"Latest release" means Belvedere's.** The cask's `livecheck` (`strategy
  :github_latest` on the download URL) and the README badge both read the hosting repo's
  latest release. On a multi-app tap that is whichever app released last.
- **It is the shape an official Homebrew cask expects** — the vendor's own download
  location, with the homepage and the download in the same repository — should
  Belvedere ever be submitted.

All six earlier releases were copied here byte-for-byte from the tap's assets (each
checked against the tap's recorded sha256, so the cask's checksum did not change) with
notes from `docs/release-notes/` — identical to the tap's, except that 1.2.0's link to
1.2.1 now points here — and the cask's `url` was switched in one tap commit with no
version bump. `scripts/publish-release.sh` refuses to run if the cask's `url` does not point here,
so a release can never go up in one place while `brew` fetches from another.

**Cleanup done:** the six tap copies were left in place so that nothing mid-flight (a stale
`brew` cache, an old link) broke during the switch. They are gone. On 2026-12-09 the tap had no
releases and no tags, and its cask downloaded from `inquinity/belvedere` (v2.2.0). Deleting them
needed `--cleanup-tag`, because those tags existed only on the tap and pointed at the tap's own
commits, not at Belvedere source. Never pass `--cleanup-tag` for a release on this repository —
see Rollback.

## The old `scripts/publish-release.sh` — preconditions and steps (historical)

Kept as the record of the 2026-10 design. The script no longer exists: its checks and steps are now the
stages of `scripts/release.sh` (see the table in `docs/RELEASING.md`), run one at a time with
`just publish <stage>`.

```
preconditions (fail fast):
  gh auth ok + write access to inquinity/belvedere and inquinity/homebrew-tap
  clean tree on main; HEAD tagged v<v>; HEAD subject "Release <v> build <n>"
  Version.xcconfig MARKETING_VERSION == <v>
  dist/Belvedere-<v>.dmg exists; xcrun stapler validate passes
  tap repo checkout found (--tap-repo, or `brew --repository inquinity/homebrew-tap`) and clean
  the tap's committed Casks/belvedere.rb downloads from inquinity/belvedere releases
  docs/release-notes/<v>.md exists (composed by scripts/compose-release-notes.sh in the release commit)

steps (each idempotent — safe to re-run after a mid-way failure):
  1. git push origin main
  2. git push origin v<v>                       # refuse if already on origin, unless --force
  3. sha = shasum -a 256 dist/Belvedere-<v>.dmg
  4. gh release create v<v> dist/Belvedere-<v>.dmg --repo inquinity/belvedere --verify-tag \
       --title "Belvedere <v>" --notes-file docs/release-notes/<v>.md [--draft]
     (release already exists? -> gh release upload --clobber, then gh release edit --notes-file;
      still a draft and no --draft? -> gh release edit --draft=false   # the promote step
      already published and --draft? -> refuse, before any upload)
  5. sed -i '' the version + sha256 lines in <tap>/Casks/belvedere.rb
     (skip if already <v> with this sha256; same <v> with a new sha256 re-points it)
  6. (tap) git commit -m "belvedere <v>" && git push                   (skip if --draft)
  7. print: brew update && brew upgrade --cask belvedere

flags: --go (default: dry run) · --draft · --tap-repo <path> · --force
```

## Rollback

Revert the cask bump commit in the tap and push it, **then** `gh release delete v<v>
--repo inquinity/belvedere --yes` — in the other order, the cask points at a deleted
asset in between and every `brew install` 404s. **Do not pass `--cleanup-tag`**: the
release sits on the source tag,
which stays as history along with the release commit on `main`. Anyone who already
installed is unaffected; re-installers may hit CDN-cached bytes, so **prefer rolling
forward with `<v+1>`** over unpublishing.

## Out of scope

- CI-based notarization (needs secret provisioning the fork avoids).
- The second cask — `scripts/release.sh` is Belvedere-specific. Parameterize the
  cask token, bundle id, and source repo when the second app lands.

## Status of the decisions above

Decisions 1–5 settled (2026-09-09) and shipped in `scripts/publish-release.sh` +
`scripts/build.sh`, which `scripts/release.sh` replaced on 2026-11-30: a separate publishing script; it validates a human release commit
rather than making one; `package_dmg` emits `Belvedere-<v>.dmg`; release notes are a
required per-version file accumulated in `UNRELEASED.md`, kept in this repo; default
run is a dry run needing `--go`. Exercised with `--go` for 1.2.0 through 1.2.4.
Decision 6 — releases on `inquinity/belvedere` — settled and applied 2026-09-28; every
release since has gone out from there, and the tap holds only the cask.
