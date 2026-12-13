# Fork-owned build and release tasks (docs/RELEASING.md).
#
# Upstream has no justfile, so this file is unambiguously ours and never
# conflicts on merge. The heavy lifting stays in scripts/ -- these recipes are
# just the one place those scripts are named and strung together. Our scripts
# have names upstream's tooling does not use; a sync that ever collides with one
# shows up as a cherry-pick conflict.
#
# Requires `just` (brew install just). Every recipe also works by calling the
# underlying scripts/ script directly.

set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

name := "Belvedere"

# List the available tasks.
default:
    @just --list

# Local dev build into build.noindex/, counted on the build-number odometer and stamped with the commit; signed and notarized if credentials exist.
build *args:
    scripts/build.sh {{ args }}

# Run the Swift package tests (tests/swift-tests). SwiftPM's output goes to build.noindex/.
test *args:
    cd tests/swift-tests && swift test --disable-automatic-resolution --scratch-path ../../build.noindex/swift-tests {{ args }}

# shellcheck the fork's scripts (not upstream's tooling in scripts/), and check the shared files are current.
lint:
    shellcheck scripts/{build,bundle,bump-version,check-upstream,clean-app-registrations,compose-release-notes,install,make-acknowledgements,make-test-kit,outskirts,release,show-private-changes,test-markdown-handler}.sh \
        scripts/test-kit/*.sh scripts/ver scripts/build-num scripts/build-id scripts/local-secret scripts/conventions-check
    scripts/conventions-check

# Unused-code scan with outskirts (brew install tiny-earth-moon/tap/outskirts); new findings fail. See docs/dead-code-notes.md.
dead-code *args:
    scripts/outskirts.sh {{ args }}

# Print "<version> build <build number>".
version:
    @printf '%s build %s\n' "$(scripts/ver)" "$(scripts/build-num)"

# Remove local build scratch: ./build, build.noindex and this project's Xcode DerivedData. Keeps ./dist.
clean:
    rm -rf build build.noindex
    rm -rf "$HOME/Library/Developer/Xcode/DerivedData/belvedere-"*

# Preview the release notes `just release` would compose.
notes:
    scripts/compose-release-notes.sh --version "$(scripts/ver)" --name "{{ name }}"

# Raise the target version above the latest release (minor|major). Never lowers it.
bump segment:
    scripts/bump-version.sh {{ segment }}

# Prepare a release: next build number, composed notes, commit "Release <v> build <n>", signed tag v<v>. --dev: only the signed tag dev-<v>-<n>. Builds and pushes nothing.
release *args: _require-clean _require-notes
    #!/usr/bin/env bash
    set -euo pipefail
    dev=false
    for arg in {{ args }}; do
        case "$arg" in
            --dev) dev=true ;;
            *) echo "unknown argument: $arg (the only one is --dev)" >&2; exit 2 ;;
        esac
    done
    v="$(scripts/ver)"
    latest="$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | sed 's/^v//' | sort -V | tail -n 1)"
    if [[ -n "$latest" ]]; then
        top="$(printf '%s\n%s\n' "$latest" "$v" | sort -V | tail -n 1)"
        if [[ "$latest" == "$v" || "$top" != "$v" ]]; then
            echo "target $v is not above the latest release v$latest: raise it with just bump <minor|major>" >&2; exit 1
        fi
    fi
    if [[ "$dev" == true ]]; then
        # A dev build changes nothing in the tree: the tag alone records its version and build number.
        existing="$(git tag --points-at HEAD --list "dev-$v-*")"
        if [[ -n "$existing" ]]; then
            echo "HEAD already carries the dev tag $existing: publish that, or commit something new" >&2; exit 1
        fi
        n="$(scripts/build-id --bump --number)"
        git tag -s "dev-$v-$n" -m "{{ name }} $v build $n (dev build)"
        printf '\nTagged dev-%s-%s (signed). Next: just publish check --dev, build, notarize, verify; then push, draft, publish, cask with --dev --go\n\n' "$v" "$n"
        scripts/release.sh check --dev
        exit 0
    fi
    n="$(scripts/bump-version.sh build)"
    notes="docs/release-notes/$v.md"
    scripts/compose-release-notes.sh --version "$v" --name "{{ name }}" > "$notes.tmp"
    mv "$notes.tmp" "$notes"
    scripts/compose-release-notes.sh --stub > docs/release-notes/UNRELEASED.md
    git add Version.xcconfig "$notes" docs/release-notes/UNRELEASED.md
    git commit -m "Release $v build $n"
    git tag -s "v$v" -m "{{ name }} $v"
    printf '\nTagged v%s (signed). Next: just publish check, build, notarize, verify; then push, draft, publish, cask with --go\n\n' "$v"
    scripts/release.sh check

# Run one release stage for the version in Version.xcconfig (see scripts/release.sh --help).
publish stage="check" *args:
    scripts/release.sh {{ stage }} {{ args }}

# Install the built app so the Quick Look extension registers.
install *args:
    scripts/install.sh {{ args }}

# Unregister stray Belvedere builds from Launch Services. Dry run unless you pass --apply.
clean-apps *args:
    scripts/clean-app-registrations.sh {{ args }}

# Make an app the default for every Markdown type it declares. e.g. just default-app /Applications/Belvedere.app (--check to look, --dry-run to preview).
default-app *args:
    swift scripts/set-default-app.swift {{ args }}

# Zip the built app into ./dist.
bundle *args:
    scripts/bundle.sh {{ args }}

# Has upstream moved? (read-only)
check-upstream:
    scripts/check-upstream.sh

# Everything this fork changes vs upstream. Pass --stat / --commits.
private-changes *args:
    scripts/show-private-changes.sh {{ args }}

# Regenerate the app icon. Pass --install-mdview and friends.
icon *args:
    swift scripts/make-icon.swift {{ args }}

# (internal) fail before anything changes if the notes cannot be composed
_require-notes:
    @scripts/compose-release-notes.sh --check

# (internal) fail unless the working tree is clean
_require-clean:
    @[[ -z "$(git status --porcelain)" ]] || { echo "working tree is dirty -- commit or stash first" >&2; exit 1; }
