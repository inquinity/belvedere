//
//  MarkdownDocument.swift
//  belvedere
//

import Cocoa
import Synchronization

final class MarkdownDocument: NSDocument {

    private nonisolated let markdownStorage = Mutex("")
    private nonisolated let folderStorage = Mutex<URL?>(nil)

    var markdown: String {
        markdownStorage.withLock { $0 }
    }

    private var folderURL: URL? {
        folderStorage.withLock { $0 }
    }

    override init() {
        super.init()
        hasUndoManager = false
    }

    override nonisolated class var autosavesInPlace: Bool {
        false
    }

    override var isDocumentEdited: Bool {
        false
    }

    override var allowsDocumentSharing: Bool {
        guard let fileURL else { return false }
        return !fileURL.isExistingDirectory
    }

    override func makeWindowControllers() {
        let controller = DocumentWindowController()
        addWindowController(controller)
        if let folderURL {
            controller.display(markdown: "", fileURL: nil)
            controller.openFolder(folderURL)
            return
        }
        if fileURL == nil {
            controller.prepareSidebarForUntitledDocument()
        }
        controller.display(markdown: markdown, fileURL: fileURL)
    }

    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        if url.isExistingDirectory {
            folderStorage.withLock { $0 = url.standardizedFileURL }
            markdownStorage.withLock { $0 = "" }
            return
        }

        let data = try Data(contentsOf: url)
        try read(from: data, ofType: typeName)
    }

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        folderStorage.withLock { $0 = nil }
        markdownStorage.withLock { $0 = text }
    }

    override nonisolated func data(ofType typeName: String) throws -> Data {
        throw CocoaError(.fileWriteNoPermission)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(save(_:)),
             #selector(saveAs(_:)),
             #selector(saveTo(_:)),
             #selector(revertToSaved(_:)):
            return false
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// Finder ▸ Print, `open -p`, and a scripted print reach the document
    /// here, not through the Print menu item. AppKit's version asks for a
    /// synchronous print operation, which a web view cannot give (its
    /// pagination is asynchronous), and throws without one. The print panel
    /// shows even when the sender asked for none: a job should not go to a
    /// printer with a font size and paper the user never saw. For the same
    /// reason the sender's print settings are not applied.
    override func print(
        withSettings printSettings: [NSPrintInfo.AttributeKey: Any],
        showPrintPanel: Bool,
        delegate: Any?,
        didPrint didPrintSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        let finish: (Bool) -> Void = { didPrint in
            // `method(for:)` returns a forwarding stub for a selector the
            // delegate lacks, which would raise; ask first.
            guard let delegate = delegate as? NSObject, let didPrintSelector,
                  delegate.responds(to: didPrintSelector),
                  let implementation = delegate.method(for: didPrintSelector) else { return }
            typealias DidPrint = @convention(c) (NSObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
            unsafeBitCast(implementation, to: DidPrint.self)(delegate, didPrintSelector, self, didPrint, contextInfo)
        }
        // A file opened only to print has no window yet.
        if windowControllers.isEmpty {
            makeWindowControllers()
            showWindows()
        }
        guard let split = (windowControllers.first as? DocumentWindowController)?.mainSplit else {
            finish(false)
            return
        }
        split.printDocumentWhenPainted(completion: finish)
    }

    func replaceContents(markdown: String, fileURL: URL) {
        markdownStorage.withLock { $0 = markdown }
        replaceFileURL(fileURL)
    }

    func replaceContents(markdown: String) {
        markdownStorage.withLock { $0 = markdown }
        updateChangeCount(.changeCleared)
    }

    func replaceFileURL(_ fileURL: URL) {
        self.fileURL = fileURL
        updateChangeCount(.changeCleared)
    }

    /// AppKit follows a move of the file by setting `fileURL` and, when another
    /// open document already has the destination, closing that other document
    /// without asking, whether or not its window holds unsaved edits. A
    /// document also keeps presenting the file it was opened with after its
    /// window has navigated elsewhere, so a rename of that first file moved a
    /// window that no longer shows it and could close a third. Belvedere
    /// follows moves itself: `FileWatcher` reports them and
    /// `DocumentWindowController.handleRename(to:)` updates this document with
    /// `replaceFileURL`, and `resolveDuplicateAfterRename()` decides which of
    /// two windows on one path closes, never one with work in it.
    override nonisolated func presentedItemDidMove(to newURL: URL) {}
}
