//
//  FileDrop.swift
//  belvedere
//
//  Takes a file or folder dropped from Finder on a window, before WebKit can
//  treat it as a navigation (see `WebViewNavigationPolicy`). `DropClassifier`
//  decides what the drop means; this reads the pasteboard, describes each item
//  and carries the answer out. The views that accept drops call these.
//

import Cocoa

enum FileDrop {
    /// What the drop would do, or nil when it carries no file URLs at all (a
    /// text selection dragged inside the editor, say), which is not ours.
    ///
    /// A drag that starts inside Belvedere is never ours (`draggingSource` is
    /// nil for Finder and other apps): a link in a document that points at a
    /// folder, dragged back onto the window, must not widen what the window may
    /// read to a path the document chose. WebKit refuses such drags itself.
    ///
    /// Asked on every mouse move of a drag, and each answer touches the file
    /// system, so it is worked out once per drag.
    static func outcome(for info: NSDraggingInfo) -> DropOutcome? {
        guard info.draggingSource == nil else { return nil }
        if let cached, cached.sequence == info.draggingSequenceNumber { return cached.outcome }
        guard let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else { return nil }
        let outcome = DropClassifier.outcome(for: urls.map(item(for:)))
        cached = (info.draggingSequenceNumber, outcome)
        return outcome
    }

    private static var cached: (sequence: Int, outcome: DropOutcome)?

    /// The drag cursor: a copy when the drop will do something, none when it
    /// will not. nil leaves a drag that is not ours to the view's own handling.
    static func operation(for info: NSDraggingInfo) -> NSDragOperation? {
        guard let outcome = outcome(for: info) else { return nil }
        return outcome == .refuse ? [] : .copy
    }

    /// Carries the drop out for the window `view` is in. Returns whether it
    /// did anything. Refused drops, and every kind of drop this does not know,
    /// do nothing: no navigation, no edit, no write.
    @discardableResult
    static func perform(_ info: NSDraggingInfo, in view: NSView) -> Bool {
        switch outcome(for: info) {
        case .openFolder(let folder):
            guard let controller = view.window?.windowController as? DocumentWindowController else { return false }
            controller.openFolder(folder)
            return true
        case .openFiles(let files):
            // The same route as Open and the Dock, so a file already open
            // anywhere just comes forward (one window per file).
            for file in files {
                NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { _, _, _ in }
            }
            return true
        case .refuse, nil:
            return false
        }
    }

    private static func item(for url: URL) -> DroppedItem {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let values = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let kind: DroppedItem.Kind
        if values?.isPackage == true {
            kind = .package
        } else if values?.isDirectory == true {
            kind = .folder
        } else if DocumentWindowController.markdownFileExtensions.contains(resolved.pathExtension.lowercased()) {
            kind = .markdownFile
        } else {
            kind = .otherFile
        }
        return DroppedItem(url: resolved, kind: kind)
    }
}

/// A plain view that takes file drops. The sidebar and the reader's background
/// use it, so a drop on either (or on whatever sits over them) opens the folder.
class FileDropView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.operation(for: sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.operation(for: sender) ?? []
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        (FileDrop.operation(for: sender) ?? []) != []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.perform(sender, in: self)
    }
}
