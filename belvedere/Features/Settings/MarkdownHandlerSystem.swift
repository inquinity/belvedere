//
//  MarkdownHandlerSystem.swift
//  belvedere
//
//  The system calls behind the Defaults pane: which app opens Markdown files
//  (Launch Services, public API) and which Quick Look extensions are on
//  (PlugInKit, private API). Each runs only when the user presses a button in
//  that pane, never on its own. What to change is decided in
//  `MarkdownHandlers.swift`.
//

import AppKit
import UniformTypeIdentifiers

// MARK: - Default app

enum MarkdownDefaultApp {

    /// The types Finder gives Markdown files, from their filename extensions:
    /// what a double-click actually looks up. Usually a handful.
    static var contentTypes: [UTType] {
        var seen = Set<String>()
        return markdownFilenameExtensions.compactMap { UTType(filenameExtension: $0) }
            .filter { seen.insert($0.identifier).inserted }
    }

    /// The app that opens a `.md` file now.
    static var current: URL? {
        UTType(filenameExtension: "md").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// Whether `url` is Belvedere. Launch Services records the default app by
    /// bundle identifier, not by path, so any copy of Belvedere counts: after
    /// a test build asks to be the default, macOS may name the installed copy.
    static func isBelvedere(_ url: URL?) -> Bool {
        guard let url, let id = Bundle.main.bundleIdentifier else { return false }
        return Bundle(url: url)?.bundleIdentifier == id
    }

    /// Whether `url` is a copy of Belvedere other than the one running.
    static func isOtherCopy(_ url: URL?) -> Bool {
        guard let url, isBelvedere(url) else { return false }
        return url.resolvingSymlinksInPath().standardizedFileURL
            != Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
    }

    /// Makes Belvedere open every Markdown type. Returns the
    /// first error, after trying every type.
    static func makeThisAppDefault() async -> Error? {
        var firstError: Error?
        for type in contentTypes {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
            } catch {
                firstError = firstError ?? error
            }
        }
        return firstError
    }
}

// MARK: - Quick Look extensions

/// Reads and changes which Quick Look preview extensions are on.
///
/// A sandboxed app cannot run `pluginkit` (PlugInKit refuses its discovery
/// flags, checked 2026-12-10), so this calls PlugInKit's `PKHost` directly,
/// as `pluginkit` itself does, without those flags. That is private API: every
/// class and selector is looked up at run time and checked before use, so if a
/// macOS update removes or changes one, the pane says it cannot tell and the
/// Quick Look button is unavailable, rather than the app crashing. It needs no
/// entitlement and no helper outside the sandbox.
enum QuickLookExtensionRegistry {

    /// The extension's identifier, from the running app's, so a dev build asks
    /// about its own extension and not the release one.
    nonisolated static var ownIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "com.altmansoftwaredesign.belvedere") + ".quick-look"
    }

    /// Every Quick Look preview extension the system lists. Nil when PlugInKit
    /// cannot be reached or does not answer.
    nonisolated static func previewExtensions() async -> [QuickLookPreviewExtension]? {
        await discover { plugIns in plugIns.compactMap(previewExtension(from:)) }
    }

    /// Sets each extension's election, resets Quick Look so the change shows
    /// on the next preview, and returns the list as it stands afterwards.
    nonisolated static func apply(_ changes: [String: QuickLookPreviewExtension.Election]) async
        -> [QuickLookPreviewExtension]? {
        guard !changes.isEmpty else { return await previewExtensions() }
        let applied: Bool? = await discover { plugIns in
            guard let host = defaultHost(), let setElection = setElectionFunction(host) else { return false }
            for plugIn in plugIns {
                guard let identifier = string(plugIn, "identifier"),
                      let election = changes[identifier] else { continue }
                setElection(host, NSSelectorFromString("setElection:forPlugIn:"),
                            Int64(election.rawValue), plugIn)
            }
            return true
        }
        guard applied == true else { return nil }
        await resetQuickLook()
        return await previewExtensions()
    }

    // MARK: PlugInKit, looked up at run time

    /// The first argument is a collection of plug-ins: a set, as of macOS 26.
    /// It is typed loosely and read through `plugIns(in:)`, since casting it
    /// to the wrong collection raises an exception Swift cannot catch.
    private typealias FoundBlock = @convention(block) (AnyObject?, NSError?) -> Void
    // `@escaping`: PlugInKit keeps the block and calls it later. Without it
    // Swift checks that the block did not outlive the call, and traps.
    private typealias DiscoverFunction = @convention(c)
        (NSObject, Selector, NSDictionary, UInt64, @escaping FoundBlock) -> Void
    private typealias SetElectionFunction = @convention(c) (NSObject, Selector, Int64, NSObject) -> Void

    nonisolated private static func defaultHost() -> NSObject? {
        _ = Bundle(path: "/System/Library/PrivateFrameworks/PlugInKit.framework")?.load()
        guard let hostClass = NSClassFromString("PKHost") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("defaultHost")
        guard hostClass.responds(to: selector) else { return nil }
        return hostClass.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    nonisolated private static func setElectionFunction(_ host: NSObject) -> SetElectionFunction? {
        let selector = NSSelectorFromString("setElection:forPlugIn:")
        guard host.responds(to: selector) else { return nil }
        return unsafeBitCast(host.method(for: selector), to: SetElectionFunction.self)
    }

    /// Lists the Quick Look preview extensions and hands them to `body`, on
    /// whatever queue PlugInKit answers on. Nil if PlugInKit is unavailable,
    /// reports an error, or does not answer within five seconds.
    nonisolated private static func discover<T: Sendable>(_ body: @escaping @Sendable ([NSObject]) -> T) async -> T? {
        guard let host = defaultHost() else { return nil }
        let selector = NSSelectorFromString("discoverPlugInsForAttributes:flags:found:")
        guard host.responds(to: selector) else { return nil }
        let discover = unsafeBitCast(host.method(for: selector), to: DiscoverFunction.self)
        let attributes: NSDictionary = ["NSExtensionPointName": "com.apple.quicklook.preview"]
        let once = ResumeOnce<T?>()
        return await withCheckedContinuation { continuation in
            once.set(continuation)
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.resume(nil) }
            // Flags 0: no PKDiscoverAll, which a sandboxed caller is refused.
            discover(host, selector, attributes, 0) { collection, error in
                guard error == nil, let plugIns = plugIns(in: collection) else {
                    once.resume(nil)
                    return
                }
                once.resume(body(plugIns))
            }
        }
    }

    /// The plug-ins in PlugInKit's answer, whichever collection it is.
    nonisolated private static func plugIns(in collection: AnyObject?) -> [NSObject]? {
        if let set = collection as? NSSet { return set.allObjects.compactMap { $0 as? NSObject } }
        if let array = collection as? NSArray { return array.compactMap { $0 as? NSObject } }
        return nil
    }

    nonisolated private static func previewExtension(from plugIn: NSObject) -> QuickLookPreviewExtension? {
        guard let identifier = string(plugIn, "identifier") else { return nil }
        let raw = (value(plugIn, "userElection") as? NSNumber)?.intValue ?? 0
        let attributes = value(plugIn, "attributes") as? [String: Any]
        let types = attributes?["QLSupportedContentTypes"] as? [String] ?? []
        return QuickLookPreviewExtension(
            identifier: identifier,
            appName: string(plugIn, "localizedContainingName") ?? identifier,
            election: QuickLookPreviewExtension.Election(rawValue: raw) ?? .automatic,
            contentTypes: Set(types)
        )
    }

    /// Key-value lookup that never throws: an unknown key would raise an
    /// Objective-C exception Swift cannot catch.
    nonisolated private static func value(_ object: NSObject, _ key: String) -> Any? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key)
    }

    nonisolated private static func string(_ object: NSObject, _ key: String) -> String? {
        value(object, key) as? String
    }

    /// `qlmanage -r` and `qlmanage -r cache`, which a sandboxed app may run,
    /// so the next space-bar preview uses the new choice.
    nonisolated private static func resetQuickLook() async {
        await Task.detached {
            for arguments in [["-r"], ["-r", "cache"]] {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return }
                let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
                process.waitUntilExit()
                watchdog.cancel()
            }
        }.value
    }
}

/// Resumes a continuation exactly once, whichever of the answer and the
/// timeout comes first.
private nonisolated final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    func set(_ continuation: CheckedContinuation<T, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(_ value: T) {
        let pending: CheckedContinuation<T, Never>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
