//
//  MarkdownHandlers.swift
//  belvedere
//
//  Which app opens Markdown files and which Quick Look extension previews
//  them: the decisions only, with no AppKit and no system calls, so they are
//  unit-tested (symlinked into tests/swift-tests). The Defaults pane reads the
//  system through `QuickLookExtensionRegistry` and `MarkdownDefaultApp`.
//

import Foundation

/// The filename extensions Belvedere sets itself as the default app for.
/// Every one is declared in `Info.plist` (`UTExportedTypeDeclarations` and
/// `UTImportedTypeDeclarations`); a test checks the two agree. `txt` is not
/// here: Belvedere opens plain text, but never asks to own it.
nonisolated let markdownFilenameExtensions = [
    "md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtxt", "mdtext", "mdx",
]

/// A Quick Look preview extension as the system lists it.
nonisolated struct QuickLookPreviewExtension: Equatable, Sendable {
    /// The user's choice for an extension, as PlugInKit stores it (the
    /// `pluginkit -e` values: blank, `+`, `-`).
    enum Election: Int, Sendable {
        case automatic = 0
        case use = 1
        case ignore = 2
    }

    let identifier: String
    /// The app the extension belongs to, as Finder names it.
    let appName: String
    let election: Election
    /// `QLSupportedContentTypes`: the types it offers to preview.
    let contentTypes: Set<String>

    /// An extension the user has not turned off is on: Quick Look uses
    /// installed apps' extensions until told otherwise.
    var isOn: Bool { election != .ignore }
}

/// Who previews Markdown in Quick Look, from Belvedere's point of view.
nonisolated enum QuickLookHandlerState: Equatable, Sendable {
    /// Belvedere's extension is on, and no other extension that is on offers
    /// a Markdown type Belvedere previews.
    case belvedere
    /// Belvedere's is on, and so are these apps' Markdown previews; Quick Look
    /// may use either.
    case shared(with: [String])
    /// Belvedere's is off; these apps' previews (possibly none) are used.
    case off(others: [String])
    /// The system does not list Belvedere's extension at all.
    case notRegistered
}

nonisolated enum QuickLookHandlerPlan {

    static func state(of extensions: [QuickLookPreviewExtension],
                      ownIdentifier: String) -> QuickLookHandlerState {
        let own = extensions.filter { $0.identifier == ownIdentifier }
        guard !own.isEmpty else { return .notRegistered }
        let others = appNames(of: competitors(in: extensions, ownIdentifier: ownIdentifier))
        // An election belongs to the identifier, so every copy shares it.
        guard own.contains(where: \.isOn) else { return .off(others: others) }
        return others.isEmpty ? .belvedere : .shared(with: others)
    }

    /// Extensions that are on and offer a Markdown type Belvedere's own
    /// extension previews. An extension that offers only broader types, such
    /// as plain text, is not one: Belvedere names the exact Markdown types, so
    /// Quick Look prefers it, and turning such an extension off would take its
    /// previews of every other kind of file away too.
    static func competitors(in extensions: [QuickLookPreviewExtension],
                            ownIdentifier: String) -> [QuickLookPreviewExtension] {
        let ownTypes = extensions
            .filter { $0.identifier == ownIdentifier }
            .reduce(into: Set<String>()) { $0.formUnion($1.contentTypes) }
        return extensions.filter {
            $0.identifier != ownIdentifier && $0.isOn && !$0.contentTypes.isDisjoint(with: ownTypes)
        }
    }

    /// What "Use Belvedere for Quick Look" changes: Belvedere's extension on,
    /// every competitor off, each identifier once. Nil when Belvedere's
    /// extension is not listed, since there is then nothing to turn on.
    static func changes(for extensions: [QuickLookPreviewExtension],
                        ownIdentifier: String) -> [String: QuickLookPreviewExtension.Election]? {
        guard extensions.contains(where: { $0.identifier == ownIdentifier }) else { return nil }
        var changes: [String: QuickLookPreviewExtension.Election] = [:]
        if extensions.contains(where: { $0.identifier == ownIdentifier && $0.election != .use }) {
            changes[ownIdentifier] = .use
        }
        for other in competitors(in: extensions, ownIdentifier: ownIdentifier) {
            changes[other.identifier] = .ignore
        }
        return changes
    }

    /// Sorted, each name once (two copies of one app list one name).
    static func appNames(of extensions: [QuickLookPreviewExtension]) -> [String] {
        Array(Set(extensions.map(\.appName))).sorted()
    }
}
