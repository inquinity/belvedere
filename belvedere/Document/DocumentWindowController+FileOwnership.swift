//
//  DocumentWindowController+FileOwnership.swift
//  belvedere
//
//  One window or tab shows a file at a time. A request to show a file that
//  another window already shows brings that window forward instead, so two
//  windows can never hold the same file with edits that disagree. Nothing here
//  writes, discards or closes work: see `FileOwnership.swift` for the rules.
//

import Cocoa

extension DocumentWindowController {
    /// The window that already shows the file at `url`, other than `excluded`
    /// (pass nil to consider every window). Matches by file identity, so a
    /// symlink or a differently spelled path to the same file finds it.
    static func controller(showing url: URL, excluding excluded: DocumentWindowController?) -> DocumentWindowController? {
        NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? DocumentWindowController }
            .first { candidate in
                guard candidate !== excluded, let shown = candidate.currentFileURL else { return false }
                return FileIdentity.isSameFile(shown, url)
            }
    }

    /// Shows this window: out of the Dock if it was minimized, as the selected
    /// tab if it is in a tab group, in front, and scrolled to `fragment`.
    func bringForward(scrollingTo fragment: String?) {
        if documentWindow.isMiniaturized {
            documentWindow.deminiaturize(nil)
        }
        documentWindow.tabGroup?.selectedWindow = documentWindow
        documentWindow.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if let fragment {
            mainSplit?.scrollToAnchor(fragment)
        }
    }

    /// If another window already shows the file at `url`, brings that window
    /// forward and returns true; the caller then does nothing else, and this
    /// window, its history and its edit state stay as they were. A folder is
    /// never claimed by a window.
    func focusOtherWindowShowing(_ url: URL, fragment: String?) -> Bool {
        guard !url.isExistingDirectory else { return false }
        // A file this window already shows is this window's to scroll, even if
        // a duplicate elsewhere is left over from a rename where both had work.
        if let own = currentFileURL, FileIdentity.isSameFile(own, url) { return false }
        guard let other = Self.controller(showing: url, excluding: self) else { return false }
        other.bringForward(scrollingTo: fragment)
        return true
    }

    /// Work that closing the window would lose. Generous on purpose: a window in
    /// edit mode counts even when its unsaved flag says otherwise, because that
    /// flag can lag a keystroke.
    var hasWorkInWindow: Bool {
        isEditing || hasPendingEditorChanges
    }

    /// After a rename, this window can end up on a path another window shows
    /// (a rename onto an existing file, confirmed in Finder). Closes one of the
    /// two, by `DuplicateOwnerPolicy`: never a window with work in it, and when
    /// both have work, neither. Closing goes through `performClose`, so a
    /// window that picked up work in the meantime asks instead of closing.
    func resolveDuplicateAfterRename() {
        guard currentFileURL != nil else { return }
        // Not inside the file watcher's callback that got us here, and not at
        // once: the other window may be mid-move itself (its watcher waits out
        // a short settling delay before it follows its file), so its path can be
        // stale for a moment and look like a duplicate that is about to end.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duplicateSettlingDelay) { [weak self] in
            self?.closeDuplicateIfStillShared()
        }
    }

    /// Longer than `FileWatcher`'s move-settling delay (0.2 s).
    private static let duplicateSettlingDelay: TimeInterval = 0.6

    private func closeDuplicateIfStillShared() {
        guard let renamedURL = currentFileURL,
              let existing = Self.controller(showing: renamedURL, excluding: self) else { return }
        switch DuplicateOwnerPolicy.windowToClose(renamedHasWork: hasWorkInWindow,
                                                  existingHasWork: existing.hasWorkInWindow) {
        case .renamed:
            existing.bringForward(scrollingTo: nil)
            documentWindow.performClose(nil)
        case .existing:
            bringForward(scrollingTo: nil)
            existing.documentWindow.performClose(nil)
        case .neither:
            break
        }
    }
}
