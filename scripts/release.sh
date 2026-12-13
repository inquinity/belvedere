#!/usr/bin/env bash
#
# Build, verify and publish a release of Belvedere, one stage at a time:
#
#   check -> build -> notarize -> verify -> push -> draft -> publish -> cask -> record
#
# `just release` prepares the tagged release commit first (docs/RELEASING.md). The stages
# before `push` stay on this Mac and build from the tagged commit; `push`, `draft`, `publish`
# and `cask` change something outside this Mac and do nothing without --go. Nothing here
# builds, notarizes or publishes unless you run the stage.
#
# `build` runs scripts/build.sh --release (with --dev for a dev build), which compiles, signs,
# notarizes and staples the app and packages, signs, notarizes and staples the DMG in one go;
# `notarize` then checks that both really carry a stapled ticket.
#
# Every gh call pins --repo and --verify-tag, and origin's URL is checked before anything is
# pushed: nothing is inferred from remotes. The cask's sha256 comes from the asset downloaded
# back from the release, never from the local file.
#
# --dev runs the same stages for a published dev build (docs/RELEASING.md, "Dev track"): named by the signed
# tag dev-<version>-<n> that `just release --dev` put on HEAD, built and notarized like a release but
# stamped with its commit, pushed as a tag only, published as a GitHub pre-release that is never Latest,
# and written only into the belvedere@dev cask. A release's `cask` stage writes belvedere@dev too, so
# dev-track Macs move on to the release. `record` is not used for a dev build.
#
# The full colour palette is declared in every script by convention, so the set is identical
# everywhere; not every script uses every colour.
# shellcheck disable=SC2034
set -euo pipefail

# Define color codes for terminal output
COLOR_GREEN="\e[32m"         # Used for success messages and instructions
COLOR_RED="\e[31m"           # Used for error messages and warnings
COLOR_YELLOW="\e[33m"        # Used for help text, lists, and informational content
COLOR_MAGENTA="\e[35m"       # Available for general use
COLOR_CYAN="\e[36m"          # Available for general use
COLOR_BLUE="\e[34m"          # Available for general use; does not show on screen well
COLOR_BRIGHTYELLOW="\e[93m"  # Used for highlighting important actions and status
COLOR_RESET="\e[0m"          # Used to reset color formatting

# Function to print colored output
print_colored() {
    local color=$1
    local message=$2
    printf "${color}%s${COLOR_RESET}\n" "$message"
}

# Pinned, never inferred. See reason 2 above.
REPO="inquinity/belvedere"
ORIGIN_URL="https://github.com/inquinity/belvedere.git"
RELEASE_BRANCH="main"
TEAM_ID="45GJWJVQN2"
APP_NAME="Belvedere"
DIST_DIR="dist"
APP_DIR="build.noindex"
CASK_NAME="belvedere"
DEV_CASK_NAME="belvedere@dev"
STAGES="check build notarize verify push draft publish cask record"

stage=""
go=0
dev=0
tap_directory="${TAP_CLONE:-}"

usage() {
    print_colored "$COLOR_YELLOW" "Usage: $(basename "$0") <stage> [--dev] [--go] [--tap DIR] [-h|--help]

Stages, in order: $STAGES
  check     clean tree, signed tag on HEAD, release commit, notes, tests, lint, dead code, origin
  build     scripts/build.sh --release from the tagged commit (signs, notarizes and staples app and DMG)
  notarize  check the app and the DMG carry stapled tickets
  verify    the app is the release build of HEAD; Gatekeeper accepts a quarantined copy of the DMG
  push      (--go) push $RELEASE_BRANCH and the tag to origin; refuses a tag that fails git tag -v
  draft     (--go) create the GitHub Release as a draft with the DMG attached
  publish   (--go) check the draft's download against the recorded SHA-256, then make it public
  cask      (--go --tap DIR) bump $CASK_NAME and $DEV_CASK_NAME in the tap clone from the published
            asset ($DEV_CASK_NAME only with --dev), audit them, commit there (never pushed)
  record    commit the next revision as the new target version

Options:
      --dev       A published dev build, named by the signed tag dev-<version>-<n> on HEAD
                  (just release --dev): pre-release, tag-only push, only $DEV_CASK_NAME; no record.
      --go        Allow the stages that change something outside this Mac.
      --tap DIR   Local clone of the homebrew tap. Default: \$TAP_CLONE
  -h, --help      Show this help"
}

die() {
    print_colored "$COLOR_RED" "error: $*" >&2
    exit 1
}

ok()   { print_colored "$COLOR_GREEN" "  $1"; }

while (( $# )); do
    case "$1" in
        --go)      go=1 ;;
        --dev)     dev=1 ;;
        --tap)     tap_directory="${2:?--tap needs the folder of the local tap clone}"; shift ;;
        -h|--help) usage; exit 0 ;;
        -*)        print_colored "$COLOR_RED" "Unknown argument: $1"; usage; exit 2 ;;
        *)
            [[ -z "$stage" ]] || die "only one stage at a time (got \"$stage\" and \"$1\")"
            stage="$1" ;;
    esac
    shift
done
[[ -n "$stage" ]] || { usage; exit 2; }
[[ " $STAGES " == *" $stage "* ]] || die "unknown stage \"$stage\" (stages: $STAGES)"

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

version="$(scripts/ver)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version \"$version\" in Version.xcconfig is not MAJOR.MINOR.REVISION"
tag="v$version"
# The release commit holds the build number; read it from HEAD, not the working tree.
build_number="$(git show HEAD:Version.xcconfig | awk -F' *= *' '$1 == "CURRENT_PROJECT_VERSION" { print $2; exit }')"
[[ "$build_number" =~ ^[0-9]+$ ]] || die "no build number in Version.xcconfig at HEAD"
release_subject="Release $version build $build_number"
notes_file="docs/release-notes/$version.md"
app="$APP_DIR/$APP_NAME.app"
dmg_name="$APP_NAME-$version.dmg"
dmg="$DIST_DIR/$dmg_name"
verified_marker="build.noindex/release-verified-$version"
release_title="$APP_NAME $version"
expected_stamp="release"

# A published dev build is named by the one signed tag dev-<version>-<n> on HEAD; <n> is its build number.
if (( dev )); then
    [[ "$stage" != "record" ]] || die "record is not used for a dev build: the target version does not move"
    dev_tags="$(git tag --points-at HEAD --list "dev-$version-*")"
    [[ "$(grep -c . <<<"$dev_tags" || true)" == 1 ]] \
        || die "a --dev stage needs exactly one tag dev-$version-<n> on HEAD: run just release --dev first"
    [[ "$dev_tags" =~ ^dev-[0-9]+\.[0-9]+\.[0-9]+-([0-9]+)$ ]] || die "$dev_tags is not a dev-<version>-<n> tag"
    tag="$dev_tags"
    build_number="${BASH_REMATCH[1]}"
    dmg_name="$APP_NAME-$version-$build_number.dmg"
    dmg="$DIST_DIR/$dmg_name"
    verified_marker="build.noindex/release-verified-$version-$build_number"
    release_title="$APP_NAME $version build $build_number (dev build)"
    # A dev build shows its commit, never "release"; the tree is clean, so there is no trailing +.
    expected_stamp="$(git rev-parse --short=7 HEAD)"
fi

scratch="$(mktemp -d "${TMPDIR:-/tmp}/belvedere-release.XXXXXX")"
# The cask stage lists the tap files it has changed and the throwaway tap it made, and clears both lists once
# its commit lands; on any other way out, die or a failed command, the tap clone is put back as it was.
tap_files_to_restore=()
temporary_tap_to_remove=""
cleanup() {
    local file
    for file in ${tap_files_to_restore[@]+"${tap_files_to_restore[@]}"}; do
        git -C "$tap_directory" reset -q -- "$file" 2>/dev/null || true
        git -C "$tap_directory" checkout -q -- "$file" 2>/dev/null || true
    done
    if [[ -n "$temporary_tap_to_remove" ]]; then
        brew untap --force "$temporary_tap_to_remove" >/dev/null 2>&1 || true
        if brew help trust >/dev/null 2>&1; then brew untrust --tap "$temporary_tap_to_remove" >/dev/null 2>&1 || true; fi
    fi
    rm -rf "$scratch"
}
trap cleanup EXIT

require_go() {
    # require_go <what would happen>
    if (( ! go )); then
        print_colored "$COLOR_YELLOW" "$stage would: $1"
        die "$stage changes something outside this Mac; run it again with --go"
    fi
}

dmg_sha256() { shasum -a 256 "$dmg" | awk '{print $1}'; }

# A signed annotated tag on HEAD whose signature verifies.
tag_is_signed_on_head() {
    [[ "$(git cat-file -t "$tag" 2>/dev/null)" == "tag" ]] \
        && [[ "$(git rev-parse "${tag}^{commit}" 2>/dev/null)" == "$(git rev-parse HEAD)" ]] \
        && git tag -v "$tag" >/dev/null 2>&1
}

# The artifact must come from the commit being tagged: HEAD is still the tag, the tree is clean, and the
# app carries the release stamp and the release build number.
app_is_from_head() {
    local plist="$app/Contents/Info.plist" stamp built
    tag_is_signed_on_head || die "HEAD is no longer the signed tag $tag"
    [[ -z "$(git status --porcelain)" ]] || die "the tree is not clean"
    stamp="$(/usr/libexec/PlistBuddy -c "Print :BelvedereBuildStamp" "$plist" 2>/dev/null || true)"
    built="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist" 2>/dev/null || true)"
    [[ "$stamp" == "$expected_stamp" && "$built" == "$build_number" ]] \
        || die "$app is not the build of $tag (stamp '$stamp', build '$built', expected '$expected_stamp', '$build_number').
  Run: just publish build$( (( dev )) && printf ' --dev' )"
}

release_is_draft() {
    gh release view "$tag" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null
}

release_is_prerelease() {
    gh release view "$tag" --repo "$REPO" --json isPrerelease -q .isPrerelease 2>/dev/null
}

stage_check() {
    command -v gh >/dev/null || die "gh is required"
    command -v just >/dev/null || die "just is required"
    local actual_origin
    actual_origin="$(git remote get-url origin 2>/dev/null || true)"
    [[ "$actual_origin" == "$ORIGIN_URL" ]] \
        || die "origin is '$actual_origin', expected '$ORIGIN_URL'. Refusing to release from a clone that is not $REPO."
    ok "origin is $REPO"
    if (( dev )); then
        # A dev build may come from any commit; pushing its tag publishes that commit.
        ok "dev build from $(git rev-parse --abbrev-ref HEAD) at $(git rev-parse --short=7 HEAD)"
    else
        [[ "$(git rev-parse --abbrev-ref HEAD)" == "$RELEASE_BRANCH" ]] || die "not on $RELEASE_BRANCH"
        ok "on $RELEASE_BRANCH"
    fi
    [[ -z "$(git status --porcelain)" ]] || { git status --short >&2; die "the tree is not clean"; }
    ok "tree clean"
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies: run just release$( (( dev )) && printf ' --dev' ) first"
    ok "$tag is a signed tag on HEAD"
    if (( dev )); then
        scripts/compose-release-notes.sh --check || die "the notes for the dev build do not compose"
        ok "notes compose from docs/release-notes/UNRELEASED.md"
    else
        [[ "$(git log -1 --format=%s)" == "$release_subject" ]] || die "HEAD is not the release commit \"$release_subject\""
        ok "HEAD is the release commit"
        [[ -s "$notes_file" ]] || die "$notes_file is missing or empty: run just release first"
        ok "release notes present"
    fi
    if git ls-remote --exit-code --tags origin "$tag" >/dev/null 2>&1; then
        die "$tag already exists on origin"
    fi
    ok "$tag is not on origin yet"
    just lint >"$scratch/lint.log" 2>&1 || { tail -n 20 "$scratch/lint.log" >&2; die "just lint failed"; }
    ok "just lint passes"
    just test >"$scratch/test.log" 2>&1 || { tail -n 20 "$scratch/test.log" >&2; die "just test failed"; }
    ok "just test passes"
    just dead-code >"$scratch/dead-code.log" 2>&1 || { tail -n 20 "$scratch/dead-code.log" >&2; die "just dead-code found new unused code"; }
    ok "just dead-code finds nothing new"
}

stage_build() {
    if (( dev )); then
        scripts/build.sh --release --dev
    else
        scripts/build.sh --release
    fi
    [[ -d "$app" && -f "$dmg" ]] || die "the build left no $app and $dmg"
    app_is_from_head
    ok "built from $(scripts/build-id --commit), which is the tag $tag"
    rm -f "$verified_marker"
}

stage_notarize() {
    [[ -d "$app" && -f "$dmg" ]] || die "$app or $dmg is missing: run build first"
    app_is_from_head
    xcrun stapler validate "$app" >/dev/null 2>&1 || die "$app has no stapled ticket"
    xcrun stapler validate "$dmg" >/dev/null 2>&1 || die "$dmg has no stapled ticket"
    ok "app and image both carry a stapled notarization ticket, SHA-256 $(dmg_sha256)"
}

stage_verify() {
    [[ -d "$app" && -f "$dmg" ]] || die "$app or $dmg is missing: run build first"
    app_is_from_head
    local signature
    signature="$(codesign -dvv "$app" 2>&1 || true)"
    [[ "$signature" == *"TeamIdentifier=$TEAM_ID"* && "$signature" == *"Authority=Developer ID Application"* ]] \
        || die "$app is not signed with a Developer ID Application identity of team $TEAM_ID"
    xcrun stapler validate "$dmg" >/dev/null 2>&1 || die "$dmg has no stapled ticket: run build"
    # A quarantined copy, as a browser or AirDrop would leave it.
    local copy="$scratch/$dmg_name"
    cp "$dmg" "$copy"
    xattr -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");belvedere-release;" "$copy"
    spctl --assess --type open --context context:primary-signature "$copy" >/dev/null 2>&1 \
        || die "Gatekeeper rejects the quarantined $dmg_name"
    ok "Gatekeeper accepts a quarantined copy"
    mkdir -p "$(dirname "$verified_marker")"
    dmg_sha256 >"$verified_marker"
    ok "ready: $dmg (SHA-256 $(dmg_sha256))"
}

require_verified() {
    [[ -f "$dmg" && -f "$verified_marker" ]] || die "the image is not verified: run build, notarize and verify first"
    [[ "$(cat "$verified_marker")" == "$(dmg_sha256)" ]] || die "$dmg changed since it was verified: run verify again"
}

# The notes file without its title (GitHub shows the release title). A dev build's notes are composed from
# UNRELEASED.md, which stays where it is, under a line that says what the build is and how to install it.
render_release_notes() {
    if (( dev )); then
        # Runs inside $(...), where -e is off in bash 3.2: every step's failure is returned by hand.
        scripts/compose-release-notes.sh --version "$version" --name "$APP_NAME" >"$scratch/composed-notes.md" || return 1
        {
            printf 'A dev build for testing, ahead of the %s release: %s build %s, commit %s.\n' \
                "$version" "$version" "$build_number" "$(git rev-parse --short=7 HEAD)"
            printf 'Install it with `brew install --cask inquinity/tap/%s`; it replaces the release-track cask.\n\n' \
                "$DEV_CASK_NAME"
            sed '1{/^# /d;}' "$scratch/composed-notes.md" | sed '/./,$!d'
        } >"$scratch/release-notes.md" || return 1
    else
        sed '1{/^# /d;}' "$notes_file" | sed '/./,$!d' >"$scratch/release-notes.md"
    fi
    printf '%s' "$scratch/release-notes.md"
}

stage_push() {
    if (( dev )); then
        require_go "push the tag $tag to origin (not $RELEASE_BRANCH)"
    else
        require_go "push $RELEASE_BRANCH and $tag to origin"
    fi
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies: run just release first"
    [[ "$(git remote get-url origin)" == "$ORIGIN_URL" ]] || die "origin is not $ORIGIN_URL"
    if (( dev )); then
        git push origin "refs/tags/$tag"
        ok "pushed $tag"
        return
    fi
    git push origin "$RELEASE_BRANCH"
    git push origin "$tag"
    ok "pushed $RELEASE_BRANCH and $tag"
}

stage_draft() {
    local kind=() notes_path
    (( dev )) && kind=(--prerelease --latest=false)
    require_go "create a DRAFT release $tag on $REPO with $dmg_name (not public)$( (( dev )) && printf ', marked as a pre-release' )"
    require_verified
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies"
    notes_path="$(render_release_notes)" || die "the release notes could not be composed; nothing was created"
    gh release create "$tag" "$dmg" --repo "$REPO" --draft ${kind[@]+"${kind[@]}"} --verify-tag \
        --title "$release_title" --notes-file "$notes_path"
    ok "draft release $tag created"
}

stage_publish() {
    require_go "check the draft $tag's download against the recorded SHA-256, then make the release PUBLIC$( (( dev )) && printf ' as a pre-release, never Latest' )"
    [[ "$(release_is_draft)" == "true" ]] || die "there is no draft release $tag (not created, or already published): run draft first"
    ( cd "$scratch" && gh release download "$tag" --repo "$REPO" --pattern "$dmg_name" ) || die "could not download the draft's image"
    [[ "$(shasum -a 256 "$scratch/$dmg_name" | awk '{print $1}')" == "$(dmg_sha256)" ]] \
        || die "the draft's $dmg_name does not match the recorded SHA-256"
    if (( dev )); then
        # Still a pre-release and never Latest: the release track must not see it.
        gh release edit "$tag" --repo "$REPO" --draft=false --prerelease --latest=false --verify-tag
        [[ "$(release_is_prerelease)" == "true" ]] || die "$tag was published but is not a pre-release: fix it on GitHub now"
        ok "dev build $tag published as a pre-release: https://github.com/$REPO/releases/tag/$tag"
        return
    fi
    gh release edit "$tag" --repo "$REPO" --draft=false --verify-tag
    ok "release $tag published: https://github.com/$REPO/releases/tag/$tag"
}

# Reason 3: the hash must describe what people actually download. The cask is changed and committed in the
# tap clone; pushing the tap is a separate, explicit step.
#
# Two casks (docs/RELEASING.md, "Dev track"): a release writes belvedere (version <v>) and moves belvedere@dev
# to the release too (version <v>,<n>); a dev build writes belvedere@dev alone. @dev's version carries the
# build number so that a dev build of <v> and the release of <v> differ and `brew upgrade` moves between
# them; its url line is swapped between the two forms below, both interpolated, as Homebrew's audit requires.
RELEASE_CASK_URL="url \"https://github.com/$REPO/releases/download/v#{version}/$APP_NAME-#{version}.dmg\""
DEV_CASK_RELEASE_URL="url \"https://github.com/$REPO/releases/download/v#{version.csv.first}/$APP_NAME-#{version.csv.first}.dmg\""
DEV_CASK_DEV_URL="url \"https://github.com/$REPO/releases/download/dev-#{version.csv.first}-#{version.csv.second}/$APP_NAME-#{version.csv.first}-#{version.csv.second}.dmg\""

# set_cask_fields <cask file> <version> <sha256> [<url line>]: rewrite those stanzas in place, then check they took.
set_cask_fields() {
    local cask=$1 cask_version=$2 sha=$3 url_line=${4:-}
    # shellcheck disable=SC2016  # the perl program is meant to be unexpanded
    VERSION="$cask_version" SHA="$sha" URL_LINE="$url_line" perl -0pi -e '
        s/^([ \t]*version )"[^"]*"/$1"$ENV{VERSION}"/m;
        s/^([ \t]*sha256 )"[^"]*"/$1"$ENV{SHA}"/m;
        s/^([ \t]*)url "[^"]*"/$1$ENV{URL_LINE}/m if length $ENV{URL_LINE};
    ' "$cask"
    grep -qF "version \"$cask_version\"" "$cask" && grep -qF "sha256 \"$sha\"" "$cask" \
        && { [[ -z "$url_line" ]] || grep -qF "$url_line" "$cask"; }
}

# The build number in a @dev cask's version (<v>,<n>), or nothing.
dev_cask_build() {
    sed -n 's/^[[:space:]]*version "[^",]*,\([0-9][0-9]*\)".*/\1/p' "$1" | head -n 1
}

stage_cask() {
    local release_cask="$tap_directory/Casks/$CASK_NAME.rb" dev_cask="$tap_directory/Casks/$DEV_CASK_NAME.rb"
    if (( dev )); then
        require_go "update Casks/$DEV_CASK_NAME.rb (only) in the tap clone given with --tap and commit it there (nothing is pushed)"
    else
        require_go "update Casks/$CASK_NAME.rb and Casks/$DEV_CASK_NAME.rb in the tap clone given with --tap and commit them there (nothing is pushed)"
    fi
    command -v brew >/dev/null || die "brew is required"
    [[ -n "$tap_directory" && -f "$release_cask" ]] || die "--tap must name the local clone of the tap (it has Casks/$CASK_NAME.rb)"
    [[ -f "$dev_cask" ]] || die "the tap has no Casks/$DEV_CASK_NAME.rb: add the dev-track cask first"
    [[ -z "$(git -C "$tap_directory" status --porcelain)" ]] || die "the tap clone has uncommitted changes"
    [[ "$(release_is_draft)" == "false" ]] || die "$tag is not published: the cask must point at a public download"
    if (( dev )); then
        [[ "$(release_is_prerelease)" == "true" ]] || die "$tag is not a pre-release: a dev build must not look like a release"
    fi
    ( cd "$scratch" && gh release download "$tag" --repo "$REPO" --pattern "$dmg_name" ) || die "could not download the published image"
    local published="$scratch/$dmg_name" sha
    sha="$(shasum -a 256 "$published" | awk '{print $1}')"
    [[ "$sha" == "$(dmg_sha256)" ]] || die "the published image does not match the local one"
    spctl --assess --type open --context context:primary-signature "$published" >/dev/null 2>&1 \
        || die "the PUBLISHED image is rejected by Gatekeeper; not updating the cask"
    ok "$sha matches, and Gatekeeper accepts the download"

    # The build number @dev would get: a dev build's own, or the one the release commit recorded.
    local new_build current_build subject
    if (( dev )); then
        new_build="$build_number"
    else
        new_build="$(git show "$tag:Version.xcconfig" | awk -F' *= *' '$1 == "CURRENT_PROJECT_VERSION" { print $2; exit }')"
        [[ "$new_build" =~ ^[0-9]+$ ]] || die "no build number in Version.xcconfig at $tag"
    fi
    current_build="$(dev_cask_build "$dev_cask")"

    if (( ! dev )); then
        # The release cask must already download from this repository's releases, or the bump would point every install at a 404.
        grep -qF "$RELEASE_CASK_URL" "$release_cask" \
            || die "$release_cask does not download from $REPO releases (want $RELEASE_CASK_URL)"
        tap_files_to_restore+=("Casks/$CASK_NAME.rb")
        set_cask_fields "$release_cask" "$version" "$sha" || die "Casks/$CASK_NAME.rb was not updated as expected; the tap clone is put back"
        ok "Casks/$CASK_NAME.rb: $version"
    fi
    # @dev never moves to a lower build number: a newer dev build stays until a newer release replaces it.
    if [[ -n "$current_build" ]] && (( 10#$current_build > 10#$new_build )); then
        (( dev )) && die "Casks/$DEV_CASK_NAME.rb already holds build $current_build, newer than $new_build"
        print_colored "$COLOR_YELLOW" "  Casks/$DEV_CASK_NAME.rb holds build $current_build, newer than this release's $new_build: left as it is"
    else
        local url_line="$DEV_CASK_RELEASE_URL"
        (( dev )) && url_line="$DEV_CASK_DEV_URL"
        tap_files_to_restore+=("Casks/$DEV_CASK_NAME.rb")
        set_cask_fields "$dev_cask" "$version,$new_build" "$sha" "$url_line" \
            || die "Casks/$DEV_CASK_NAME.rb was not updated as expected; the tap clone is put back"
        ok "Casks/$DEV_CASK_NAME.rb: $version,$new_build"
    fi

    # Audit copies in a throwaway tap before anything is committed. Every cask of the tap goes in, with the
    # pre-release allowlist that @dev needs: brew fails a tap whose allowlist names a cask it does not have,
    # and each of our two casks names the other in conflicts_with. Only the casks written are audited.
    local temporary_tap="inquinity-local/belvedere-test" local_tap audit_status=0 file tokens=()
    brew untap --force "$temporary_tap" >/dev/null 2>&1 || true
    temporary_tap_to_remove="$temporary_tap"
    brew tap-new --no-git "$temporary_tap" >/dev/null
    if brew help trust >/dev/null 2>&1; then brew trust --tap "$temporary_tap" >/dev/null; fi
    local_tap="$(brew --repository "$temporary_tap")"
    mkdir -p "$local_tap/Casks"
    cp "$tap_directory"/Casks/*.rb "$local_tap/Casks/"
    [[ -d "$tap_directory/audit_exceptions" ]] && cp -R "$tap_directory/audit_exceptions" "$local_tap/"
    for file in "${tap_files_to_restore[@]}"; do tokens+=("$temporary_tap/$(basename "$file" .rb)"); done
    brew audit --cask --strict --online "${tokens[@]}" || audit_status=$?
    brew untap --force "$temporary_tap" >/dev/null 2>&1 || true
    if brew help trust >/dev/null 2>&1; then brew untrust --tap "$temporary_tap" >/dev/null 2>&1 || true; fi
    temporary_tap_to_remove=""
    (( audit_status == 0 )) || die "brew audit failed; the tap clone is put back"

    ok "brew audit --cask --strict --online passes"

    git -C "$tap_directory" add "${tap_files_to_restore[@]}"
    if git -C "$tap_directory" diff --cached --quiet; then
        tap_files_to_restore=()
        ok "the tap clone already has these casks; nothing to commit"
        return
    fi
    subject="$CASK_NAME $version"
    (( dev )) && subject="$DEV_CASK_NAME $version,$new_build"
    git -C "$tap_directory" commit -q -m "$subject"
    tap_files_to_restore=()
    ok "committed \"$subject\" in the tap clone (not pushed)"
    print_colored "$COLOR_YELLOW" "Review it, then push the tap yourself (a separate approval): git -C '$tap_directory' push"
}

# Start the next revision as the new target. The build number stays; the next release changes it.
stage_record() {
    [[ "$(git log -1 --format=%s)" == "$release_subject" ]] || die "HEAD is not the release commit \"$release_subject\""
    [[ -z "$(git status --porcelain --untracked-files=no)" ]] || die "the working tree is not clean"
    if [[ "$(scripts/ver)" == "$version" ]]; then
        scripts/bump-version.sh revision
    fi
    git add Version.xcconfig
    git diff --cached --quiet || git commit -q -m "chore: start $(scripts/ver)"
    ok "started $(scripts/ver) in Version.xcconfig"
}

print_colored "$COLOR_BRIGHTYELLOW" "$APP_NAME $version build $build_number: $stage"
"stage_$stage"
