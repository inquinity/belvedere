#!/usr/bin/env bash
#
# Scan the app for unused code with outskirts and fail on any finding that is not in the reviewed
# baseline (docs/dead-code-baseline.txt, written by outskirts itself). Read-only: it builds into
# build.noindex/ and prints a report; it changes no tracked file unless --write-baseline is passed.
#
# Usage: scripts/outskirts.sh [--write-baseline | --prune-baseline] [--help]
#   --write-baseline  accept every current finding as known (review them first: docs/dead-code-notes.md)
#   --prune-baseline  drop baseline entries whose finding has gone away

set -euo pipefail

# The full colour palette is declared in every script by convention; not every script uses every colour.
# shellcheck disable=SC2034
COLOR_GREEN="\e[32m"         # Used for success messages and instructions
COLOR_RED="\e[31m"           # Used for error messages and warnings
COLOR_YELLOW="\e[33m"        # Used for help text, lists, and informational content
COLOR_BRIGHTYELLOW="\e[93m"  # Used for highlighting important actions and status
COLOR_RESET="\e[0m"          # Used to reset color formatting

print_colored() {
    local color=$1
    local message=$2
    printf "%b%s%b\n" "$color" "$message" "$COLOR_RESET"
}

usage() {
    print_colored "$COLOR_YELLOW" "Usage: scripts/outskirts.sh [--write-baseline | --prune-baseline] [--help]"
    print_colored "$COLOR_YELLOW" "Scans the Xcode project and its package for unused code; exits non-zero on any finding outside docs/dead-code-baseline.txt."
    print_colored "$COLOR_YELLOW" "Configuration: .outskirts.yml. Requires the 'outskirts' command (brew install tiny-earth-moon/tap/outskirts)."
}

mode="scan"
while (($# > 0)); do
    case "$1" in
        --write-baseline) mode="write"; shift ;;
        --prune-baseline) mode="prune"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
    esac
done

if ! command -v outskirts >/dev/null 2>&1; then
    print_colored "$COLOR_RED" "outskirts is not installed. Install it with: brew install tiny-earth-moon/tap/outskirts"
    exit 1
fi

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repository_root"
baseline="docs/dead-code-baseline.txt"

flags=(--disable-update-check)
case "$mode" in
    scan)  flags+=(--strict); [[ -f "$baseline" ]] && flags+=(--baseline "$baseline") ;;
    write) flags+=(--write-baseline "$baseline") ;;
    prune) flags+=(--strict --baseline "$baseline" --prune-baseline) ;;
esac

print_colored "$COLOR_BRIGHTYELLOW" "Building the app to index it..."
mkdir -p build.noindex
derived_data="${repository_root}/build.noindex/DerivedData-scan"
xcodebuild -project belvedere.xcodeproj -scheme belvedere -configuration Debug -derivedDataPath "$derived_data" \
    DEVELOPMENT_TEAM=45GJWJVQN2 CODE_SIGNING_ALLOWED=NO build >"${repository_root}/build.noindex/outskirts-build.log" 2>&1 \
    || { tail -n 20 "${repository_root}/build.noindex/outskirts-build.log" >&2; print_colored "$COLOR_RED" "The build failed."; exit 1; }
print_colored "$COLOR_BRIGHTYELLOW" "Scanning for unused code (outskirts $(outskirts --version))..."
scan_status=0
outskirts scan --project belvedere.xcodeproj --schemes belvedere --skip-build \
    --index-store-path "${derived_data}/Index.noindex/DataStore" "${flags[@]}" || scan_status=$?

if ((scan_status == 0)); then
    print_colored "$COLOR_GREEN" "No new unused code found."
else
    print_colored "$COLOR_RED" "outskirts failed or reported unused code (see above)."
    exit 1
fi
