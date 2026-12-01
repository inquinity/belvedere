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
# `build` runs scripts/build.sh --release, which compiles, signs, notarizes and staples the
# app and packages, signs, notarizes and staples the DMG in one go; `notarize` then checks
# that both really carry a stapled ticket.
#
# Every gh call pins --repo and --verify-tag, and origin's URL is checked before anything is
# pushed: nothing is inferred from remotes. The cask's sha256 comes from the asset downloaded
# back from the release, never from the local file.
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
STAGES="check build notarize verify push draft publish cask record"

stage=""
go=0
tap_directory="${TAP_CLONE:-}"

usage() {
    print_colored "$COLOR_YELLOW" "Usage: $(basename "$0") <stage> [--go] [--tap DIR] [-h|--help]

Stages, in order: $STAGES
  check     clean tree, signed tag on HEAD, release commit, notes, tests, lint, dead code, origin
  build     scripts/build.sh --release from the tagged commit (signs, notarizes and staples app and DMG)
  notarize  check the app and the DMG carry stapled tickets
  verify    the app is the release build of HEAD; Gatekeeper accepts a quarantined copy of the DMG
  push      (--go) push $RELEASE_BRANCH and the tag to origin; refuses a tag that fails git tag -v
  draft     (--go) create the GitHub Release as a draft with the DMG attached
  publish   (--go) check the draft's download against the recorded SHA-256, then make it public
  cask      (--go --tap DIR) bump the cask in the tap clone from the published asset, audit it,
            commit it there (never pushed)
  record    commit the next revision as the new target version

Options:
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

scratch="$(mktemp -d "${TMPDIR:-/tmp}/belvedere-release.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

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
    [[ "$stamp" == "release" && "$built" == "$build_number" ]] \
        || die "$app is not the release build of $tag (stamp '$stamp', build '$built', expected 'release', '$build_number').
  Run: just publish build"
}

release_is_draft() {
    gh release view "$tag" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null
}

stage_check() {
    command -v gh >/dev/null || die "gh is required"
    command -v just >/dev/null || die "just is required"
    local actual_origin
    actual_origin="$(git remote get-url origin 2>/dev/null || true)"
    [[ "$actual_origin" == "$ORIGIN_URL" ]] \
        || die "origin is '$actual_origin', expected '$ORIGIN_URL'. Refusing to release from a clone that is not $REPO."
    ok "origin is $REPO"
    [[ "$(git rev-parse --abbrev-ref HEAD)" == "$RELEASE_BRANCH" ]] || die "not on $RELEASE_BRANCH"
    [[ -z "$(git status --porcelain)" ]] || { git status --short >&2; die "the tree is not clean"; }
    ok "on $RELEASE_BRANCH, tree clean"
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies: run just release first"
    ok "$tag is a signed tag on HEAD"
    [[ "$(git log -1 --format=%s)" == "$release_subject" ]] || die "HEAD is not the release commit \"$release_subject\""
    ok "HEAD is the release commit"
    [[ -s "$notes_file" ]] || die "$notes_file is missing or empty: run just release first"
    ok "release notes present"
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
    scripts/build.sh --release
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

# The notes file without its title (GitHub shows the release title).
render_release_notes() {
    sed '1{/^# /d;}' "$notes_file" | sed '/./,$!d' >"$scratch/release-notes.md"
    printf '%s' "$scratch/release-notes.md"
}

stage_push() {
    require_go "push $RELEASE_BRANCH and $tag to origin"
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies: run just release first"
    [[ "$(git remote get-url origin)" == "$ORIGIN_URL" ]] || die "origin is not $ORIGIN_URL"
    git push origin "$RELEASE_BRANCH"
    git push origin "$tag"
    ok "pushed $RELEASE_BRANCH and $tag"
}

stage_draft() {
    require_go "create a DRAFT release $tag on $REPO with $dmg_name (not public)"
    require_verified
    tag_is_signed_on_head || die "$tag is not a signed tag on HEAD that verifies"
    gh release create "$tag" "$dmg" --repo "$REPO" --draft --verify-tag \
        --title "$APP_NAME $version" --notes-file "$(render_release_notes)"
    ok "draft release $tag created"
}

stage_publish() {
    require_go "check the draft $tag's download against the recorded SHA-256, then make the release PUBLIC"
    [[ "$(release_is_draft)" == "true" ]] || die "there is no draft release $tag (not created, or already published): run draft first"
    ( cd "$scratch" && gh release download "$tag" --repo "$REPO" --pattern "$dmg_name" ) || die "could not download the draft's image"
    [[ "$(shasum -a 256 "$scratch/$dmg_name" | awk '{print $1}')" == "$(dmg_sha256)" ]] \
        || die "the draft's $dmg_name does not match the recorded SHA-256"
    gh release edit "$tag" --repo "$REPO" --draft=false --verify-tag
    ok "release $tag published: https://github.com/$REPO/releases/tag/$tag"
}

# Reason 3: the hash must describe what people actually download. The cask is changed and committed in the
# tap clone; pushing the tap is a separate, explicit step.
stage_cask() {
    require_go "update Casks/$CASK_NAME.rb in the tap clone given with --tap and commit it there (nothing is pushed)"
    command -v brew >/dev/null || die "brew is required"
    [[ -n "$tap_directory" && -f "$tap_directory/Casks/$CASK_NAME.rb" ]] \
        || die "--tap must name the local clone of the tap (it has Casks/$CASK_NAME.rb)"
    [[ -z "$(git -C "$tap_directory" status --porcelain)" ]] || die "the tap clone has uncommitted changes"
    [[ "$(release_is_draft)" == "false" ]] || die "$tag is not published: the cask must point at a public download"
    ( cd "$scratch" && gh release download "$tag" --repo "$REPO" --pattern "$dmg_name" ) || die "could not download the published image"
    local published="$scratch/$dmg_name" sha
    sha="$(shasum -a 256 "$published" | awk '{print $1}')"
    [[ "$sha" == "$(dmg_sha256)" ]] || die "the published image does not match the local one"
    spctl --assess --type open --context context:primary-signature "$published" >/dev/null 2>&1 \
        || die "the PUBLISHED image is rejected by Gatekeeper; not updating the cask"
    ok "$sha matches, and Gatekeeper accepts the download"
    local cask="$tap_directory/Casks/$CASK_NAME.rb"
    # The cask must already download from this repository's releases, or the bump would point every install at a 404.
    grep -qF "url \"https://github.com/$REPO/releases/download/v#{version}/$APP_NAME-#{version}.dmg\"" "$cask" \
        || die "$cask does not download from $REPO releases (want https://github.com/$REPO/releases/download/v#{version}/$APP_NAME-#{version}.dmg)"
    # shellcheck disable=SC2016  # the perl program is meant to be unexpanded
    VERSION="$version" SHA="$sha" perl -0pi -e 's/^(\s*version )"[^"]*"/$1"$ENV{VERSION}"/m; s/^(\s*sha256 )"[^"]*"/$1"$ENV{SHA}"/m' "$cask"
    if ! { grep -q "version \"$version\"" "$cask" && grep -q "sha256 \"$sha\"" "$cask"; }; then
        git -C "$tap_directory" checkout -- "Casks/$CASK_NAME.rb"
        die "the cask was not updated as expected; the tap clone is unchanged"
    fi
    # Audit a copy in a throwaway tap before anything is committed.
    local temporary_tap="inquinity-local/belvedere-test" local_tap audit_status=0
    brew untap --force "$temporary_tap" >/dev/null 2>&1 || true
    brew tap-new --no-git "$temporary_tap" >/dev/null
    if brew help trust >/dev/null 2>&1; then brew trust --tap "$temporary_tap" >/dev/null; fi
    local_tap="$(brew --repository "$temporary_tap")"
    mkdir -p "$local_tap/Casks"
    cp "$cask" "$local_tap/Casks/$CASK_NAME.rb"
    brew audit --cask --strict --online "$temporary_tap/$CASK_NAME" || audit_status=$?
    brew untap --force "$temporary_tap" >/dev/null 2>&1 || true
    if brew help trust >/dev/null 2>&1; then brew untrust --tap "$temporary_tap" >/dev/null 2>&1 || true; fi
    if (( audit_status != 0 )); then
        git -C "$tap_directory" checkout -- "Casks/$CASK_NAME.rb"
        die "brew audit failed; the tap clone is unchanged"
    fi
    ok "brew audit --cask --strict --online passes"
    git -C "$tap_directory" add "Casks/$CASK_NAME.rb"
    git -C "$tap_directory" commit -q -m "$CASK_NAME $version"
    ok "committed $CASK_NAME $version in the tap clone (not pushed)"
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
