//
//  QuickLookExtensionStatus.swift
//  belvedere
//

import Foundation

/// What the system says about Belvedere's Quick Look extension, read from
/// `pluginkit`. Reading is all Belvedere does: it never registers, elects or
/// resets anything itself, because a sandboxed app has no business changing
/// what the system uses to preview files. Repair is the user's, through System
/// Settings or the Terminal commands the pane offers to copy.
enum QuickLookExtensionStatus: Equatable {
    case enabled
    case disabled
    case notRegistered
    /// `pluginkit` could not be run or its answer was not understood. The
    /// sandbox may forbid it; the pane then says it cannot tell.
    case unknown

    /// `pluginkit -m -v` prints one line per matching extension, led by its
    /// election state: `+` enabled, `-` disabled, `!` or space otherwise. No
    /// line at all means the extension is not registered.
    nonisolated static func parse(_ output: String, identifier: String) -> QuickLookExtensionStatus {
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.contains(identifier) else { continue }
            switch line.first {
            case "+": return .enabled
            case "-": return .disabled
            default: return .unknown
            }
        }
        return .notRegistered
    }

    /// The extension's identifier, derived from the running app's so a dev
    /// build asks about its own extension and not the release one.
    nonisolated static var extensionIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "com.altmansoftwaredesign.belvedere") + ".quick-look"
    }

    /// Terminal commands that re-register Belvedere's extension, elect it, and
    /// reset Quick Look's caches. Shown for the user to run; never run here.
    static func repairCommands(appPath: String, identifier: String) -> String {
        let appex = (appPath as NSString).appendingPathComponent(
            "Contents/PlugIns/belvedere-quick-look.appex")
        let quoted = "'" + appex.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        pluginkit -a \(quoted)
        pluginkit -e use -i \(identifier)
        qlmanage -r
        qlmanage -r cache
        """
    }

    /// Runs `pluginkit` and parses it. Blocking; call off the main thread.
    nonisolated static func current() -> QuickLookExtensionStatus {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-m", "-v", "-p", "com.apple.quicklook.preview",
                             "-i", extensionIdentifier]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return .unknown
        }
        // A hung pluginkit must not leave the pane on "Checking…" forever.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else { return .unknown }
        return parse(text, identifier: extensionIdentifier)
    }
}
