//
//  DropClassifier.swift
//  belvedere
//
//  What a drop on a window means, decided apart from AppKit so the SPM helper
//  tests can exercise it. The views that take a drop describe each dropped
//  item's kind; this says what to do. The rule that holds throughout: one drop
//  does at most one kind of thing, and anything not recognised does nothing,
//  so a drop can never become a navigation, an edit or a write.
//

import Foundation

struct DroppedItem: Equatable {
    enum Kind: Equatable {
        case folder
        /// A directory macOS treats as one file (.app, .rtfd, ...). Opening one
        /// as a folder would put an application's insides in the sidebar.
        case package
        case markdownFile
        case otherFile
    }

    let url: URL
    let kind: Kind
}

enum DropOutcome: Equatable {
    /// Show this folder in the window the drop landed on, as File ▸ Open
    /// Folder… does.
    case openFolder(URL)
    /// Open each Markdown file as Open and the Dock do: a window or tab of its
    /// own, or the window that already has it. Never replaces the shown file.
    case openFiles([URL])
    case refuse
}

enum DropClassifier {
    /// More files than this in one drop is more likely a mistake than a wish,
    /// and each would be a window.
    static let maxFiles = 10

    /// A single folder wins over everything else in the drop; two folders are
    /// refused, since the window can show only one. With no folder, the
    /// Markdown files are opened and anything else in the drop is ignored.
    static func outcome(for items: [DroppedItem]) -> DropOutcome {
        let folders = items.filter { $0.kind == .folder }
        if folders.count > 1 { return .refuse }
        if let folder = folders.first { return .openFolder(folder.url) }

        let files = items.filter { $0.kind == .markdownFile }.map(\.url)
        guard !files.isEmpty, files.count <= maxFiles else { return .refuse }
        return .openFiles(files)
    }
}
