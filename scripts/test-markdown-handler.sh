#!/usr/bin/env bash
set -euo pipefail

# (Empty arrays are expanded as ${a[@]+"${a[@]}"}: bash 3.2, which macOS
# ships, treats "${a[@]}" of an empty array as unbound under set -u.)
#
# Hand over Markdown files to another app, or give them back to Belvedere, to
# test Settings ▸ Defaults (docs/MANUAL-TEST-CHECKLIST.md, "Defaults pane").
#
# Takeover (the default): the other app becomes the default app for every
# Markdown extension, its Quick Look preview is turned on and Belvedere's off.
# --restore: Belvedere becomes the default again, its preview on and the other
# app's off. Either way Quick Look is reset so the next preview uses the
# change. macOS asks the user to confirm a change of default app.
#
# Nothing changes unless you pass --apply.

# Define color codes for terminal output
COLOR_GREEN="\e[32m"         # Used for success messages and instructions
COLOR_RED="\e[31m"           # Used for error messages and warnings
COLOR_YELLOW="\e[33m"        # Used for help text, lists, and informational content
COLOR_BRIGHTYELLOW="\e[93m"  # Used for highlighting important actions and status
COLOR_RESET="\e[0m"          # Used to reset color formatting

# Function to print colored output
print_colored() {
    local color=$1
    local message=$2
    printf "%b%s%b\n" "$color" "$message" "$COLOR_RESET"
}

QUICK_LOOK_POINT="com.apple.quicklook.preview"
# Every filename extension Belvedere claims; keep in step with
# markdownFilenameExtensions in belvedere/Features/Settings/MarkdownHandlers.swift.
MARKDOWN_EXTENSIONS=(md markdown mdown mkd mkdn mdwn mdtxt mdtext mdx)

apply=false
restore=false
other_app="/Applications/Markdown Preview.app"
belvedere_app="/Applications/Belvedere.app"
work_dir=""

usage() {
    print_colored "$COLOR_YELLOW" "Usage: test-markdown-handler.sh [options]"
    printf '\n'
    printf '%s\n' 'Make another app the default and the Quick Look handler for Markdown, to'
    printf '%s\n' 'test Settings > Defaults; or, with --restore, give both back to Belvedere.'
    printf '\n'
    print_colored "$COLOR_YELLOW" "Options:"
    printf '%s\n' '  -h, --help          Show this help text.'
    printf '%s\n' '  -n, --dry-run       Show what would change. This is the default.'
    printf '%s\n' '      --apply         Do it. macOS asks you to confirm the default-app change.'
    printf '%s\n' '      --restore       Give Markdown back to Belvedere instead.'
    printf '%s\n' '      --app PATH      The other app (default: /Applications/Markdown Preview.app).'
    printf '%s\n' '                      Any app works for the default; Quick Look needs one with'
    printf '%s\n' '                      a preview extension, such as Markdown Preview.'
    printf '%s\n' '      --belvedere PATH  The Belvedere to restore to (default: /Applications/Belvedere.app).'
    printf '%s\n' '                      macOS keeps one default per app, not per copy.'
}

die() {
    print_colored "$COLOR_RED" "error: $*" >&2
    exit 1
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) usage; exit 0 ;;
            -n|--dry-run) apply=false ;;
            --apply) apply=true ;;
            --restore) restore=true ;;
            --app)
                [[ $# -ge 2 ]] || die "--app needs a path"
                other_app="$2"; shift ;;
            --belvedere)
                [[ $# -ge 2 ]] || die "--belvedere needs a path"
                belvedere_app="$2"; shift ;;
            *) die "unknown option: $1 (try --help)" ;;
        esac
        shift
    done
}

bundle_identifier() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null
}

# Identifiers of the Quick Look preview extensions inside an app bundle, one
# per line. pluginkit prints "<election> <id>(<version>)<tab>...<tab><path>".
quick_look_extensions_in() {
    local app_path=$1
    pluginkit -mAv -p "$QUICK_LOOK_POINT" 2>/dev/null \
        | awk -F'\t' -v app="$app_path/" 'index($NF, app) == 1 { print $1 }' \
        | sed -E 's/^[-+!=? ]*//; s/\(.*$//' \
        | sort -u
}

# Sets the default app for each Markdown extension through NSWorkspace, the
# call Belvedere's own button makes. Waits up to two minutes for the user to
# answer macOS's confirmation dialog.
set_default_app() {
    local app_path=$1
    local swift_source="$work_dir/set-default.swift"
    cat > "$swift_source" <<'SWIFT'
import AppKit
import UniformTypeIdentifiers
let app = URL(fileURLWithPath: CommandLine.arguments[1])
var seen = Set<String>()
let types = CommandLine.arguments.dropFirst(2)
    .compactMap { UTType(filenameExtension: $0) }
    .filter { seen.insert($0.identifier).inserted }
Task {
    var failed = false
    for type in types {
        do { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type) }
        catch { print("  \(type.identifier): \(error.localizedDescription)"); failed = true }
    }
    exit(failed ? 1 : 0)
}
RunLoop.main.run(until: Date().addingTimeInterval(120))
print("  timed out waiting for the confirmation dialog")
exit(1)
SWIFT
    xcrun swift "$swift_source" "$app_path" "${MARKDOWN_EXTENSIONS[@]}"
}

show_state() {
    local belvedere_extension=$1
    shift
    print_colored "$COLOR_YELLOW" "Default app for .md:"
    printf '  %s\n' "$(default_app_for_md)"
    print_colored "$COLOR_YELLOW" "Quick Look extensions (+ on, - off, blank automatic):"
    pluginkit -mAv -p "$QUICK_LOOK_POINT" 2>/dev/null \
        | grep -F -e "$belvedere_extension" ${@+"${@/#/-e}"} \
        | awk -F'\t' '{ print "  " $1 }' || true
}

default_app_for_md() {
    local swift_source="$work_dir/default-app.swift"
    cat > "$swift_source" <<'SWIFT'
import AppKit
import UniformTypeIdentifiers
print(UTType(filenameExtension: "md").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0)?.path } ?? "none")
SWIFT
    xcrun swift "$swift_source" 2>/dev/null || printf 'unknown\n'
}

main() {
    parse_arguments "$@"

    [[ -d "$other_app" ]] || die "no app at $other_app (use --app)"
    [[ -d "$belvedere_app" ]] || die "no Belvedere at $belvedere_app (use --belvedere)"
    local belvedere_id
    belvedere_id=$(bundle_identifier "$belvedere_app") || die "cannot read the bundle id of $belvedere_app"
    local belvedere_extension="$belvedere_id.quick-look"

    local other_extensions=()
    while IFS= read -r extension; do
        [[ -n "$extension" ]] && other_extensions+=("$extension")
    done < <(quick_look_extensions_in "$other_app")

    work_dir=$(mktemp -d -t test-markdown-handler)
    trap 'rm -rf "$work_dir"' EXIT

    local default_target use_extensions ignore_extensions
    if [[ "$restore" == "true" ]]; then
        default_target=$belvedere_app
        use_extensions=("$belvedere_extension")
        ignore_extensions=(${other_extensions[@]+"${other_extensions[@]}"})
    else
        default_target=$other_app
        use_extensions=(${other_extensions[@]+"${other_extensions[@]}"})
        ignore_extensions=("$belvedere_extension")
    fi

    print_colored "$COLOR_BRIGHTYELLOW" "$([[ "$apply" == "true" ]] && printf 'Changing' || printf 'Would change (dry run; pass --apply)'):"
    printf '  default app for %s: %s\n' "${MARKDOWN_EXTENSIONS[*]}" "$default_target"
    printf '  Quick Look on:  %s\n' "${use_extensions[*]:-(none)}"
    printf '  Quick Look off: %s\n' "${ignore_extensions[*]:-(none)}"
    if [[ ${#other_extensions[@]} -eq 0 ]]; then
        if [[ "$restore" == "true" ]]; then
            print_colored "$COLOR_YELLOW" "  $other_app has no Quick Look preview to turn off."
        else
            print_colored "$COLOR_YELLOW" "  $other_app has no Quick Look preview: Belvedere's is turned off and none takes its place."
        fi
    fi

    if [[ "$apply" == "true" ]]; then
        print_colored "$COLOR_BRIGHTYELLOW" "Setting the default app (answer the macOS dialog)…"
        set_default_app "$default_target" || print_colored "$COLOR_RED" "The default app may not have changed."
        local extension
        for extension in ${use_extensions[@]+"${use_extensions[@]}"}; do pluginkit -e use -i "$extension"; done
        for extension in ${ignore_extensions[@]+"${ignore_extensions[@]}"}; do pluginkit -e ignore -i "$extension"; done
        qlmanage -r > /dev/null
        qlmanage -r cache > /dev/null
    fi

    show_state "$belvedere_extension" ${other_extensions[@]+"${other_extensions[@]}"}
    if [[ "$apply" == "true" ]]; then
        print_colored "$COLOR_GREEN" "Done. Open Belvedere > Settings > Defaults to check."
    fi
}

main "$@"
