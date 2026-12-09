//
//  AppBundleWriteGuard.swift
//  belvedere
//
//  Fork-only. Belvedere may save any file it is asked to open, because it
//  holds `files.user-selected.read-write`. That includes a file inside its own
//  app bundle, and writing there breaks the app's code seal. macOS's App
//  Management protection stops other developers' apps from changing the
//  bundle, but not the app itself, so the app has to refuse for itself.
//

import AppKit

/// Decides whether a path is inside an application bundle: the running app's,
/// or any folder named `*.app`. The second half matters as much as the first:
/// an installed Belvedere is the same developer as a dev build run from
/// somewhere else, so macOS lets one modify the other, and a build in
/// `build/` can open and save a file in `/Applications/Belvedere.app`.
///
/// Symlinks are followed and the comparison ignores case, because the default
/// volume format does: `/applications/belvedere.app/...` is the same place. A
/// file that does not exist yet (Save As, an export) is judged by the nearest
/// folder that does. Hard links are not followed; a second name for a bundled
/// file outside the bundle is not detected.
nonisolated enum AppBundleWriteGuard {

    struct WriteRefused: LocalizedError {
        var errorDescription: String? {
            NSLocalizedString("Belvedere will not write inside an application.",
                              comment: "Refusal to write into the app bundle")
        }
        var recoverySuggestion: String? {
            NSLocalizedString("Choose a location outside the application, such as your Documents folder.",
                              comment: "Refusal to write into the app bundle, what to do")
        }
    }

    static func isInside(_ url: URL, bundle: URL) -> Bool {
        let target = resolved(url)
        let root = resolved(bundle)
        guard target.count >= root.count else { return false }
        return zip(root, target).allSatisfy {
            $0.compare($1, options: .caseInsensitive) == .orderedSame
        }
    }

    /// True when any folder on the way to `url` is an application bundle,
    /// judged by its `.app` name after symlinks are resolved.
    static func isInsideAnyAppBundle(_ url: URL) -> Bool {
        resolved(url).contains { $0.lowercased().hasSuffix(".app") }
    }

    static func isInsideAppBundle(_ url: URL) -> Bool {
        isInside(url, bundle: Bundle.main.bundleURL) || isInsideAnyAppBundle(url)
    }

    /// Throws `WriteRefused` for a destination inside the app bundle.
    static func requireOutsideAppBundle(_ url: URL) throws {
        if isInsideAppBundle(url) { throw WriteRefused() }
    }

    /// Path components with every symlink followed, for a path that may not
    /// exist: the nearest existing ancestor is resolved, then the rest added.
    ///
    /// The ancestor is found and resolved by the kernel (`realpath`), on the
    /// path exactly as written. Collapsing `..` as text first would be wrong:
    /// in `/x/link/../y` the `..` means the parent of whatever `link` points
    /// at, not `/x`, so a link into an app bundle could make a write inside
    /// the bundle look as if it landed outside. Only components that do not
    /// exist yet are collapsed as text, since nothing can be linked there.
    private static func resolved(_ url: URL) -> [String] {
        var parts = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var rest: [String] = []
        while true {
            let candidate = "/" + parts.joined(separator: "/")
            if let real = realPath(candidate) {
                let tail = URL(fileURLWithPath: "/" + rest.joined(separator: "/")).standardizedFileURL
                    .pathComponents.dropFirst()
                return URL(fileURLWithPath: real).pathComponents + (rest.isEmpty ? [] : Array(tail))
            }
            guard let last = parts.popLast() else {
                return URL(fileURLWithPath: "/" + rest.joined(separator: "/")).standardizedFileURL.pathComponents
            }
            rest.insert(last, at: 0)
        }
    }

    private static func realPath(_ path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(path, &buffer) != nil else { return nil }
        let terminator = buffer.firstIndex(of: 0) ?? buffer.endIndex
        return String(decoding: buffer[..<terminator].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
