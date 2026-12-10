//
//  FileOwnership.swift
//  belvedere
//
//  One window shows a file at a time. These are the two decisions behind that,
//  kept free of AppKit so the SPM helper tests can exercise them: whether two
//  URLs are the same file, and which of two windows gives way when a rename
//  leaves both on one path. Both lean toward doing no harm: when unsure, a file
//  counts as a different one (so opening is never refused), and a window with
//  work in it is never the one that closes.
//

import Foundation

enum FileIdentity {
    /// Whether `first` and `second` are the same file on disk: the same volume
    /// and file ID, which sees through symlinks, `/var` against `/private/var`,
    /// a different letter case on a case-insensitive volume, and hard links.
    /// When that cannot be read (a file that is not there, a volume that gives
    /// no ID) it falls back to comparing the paths with symlinks resolved.
    /// Anything it cannot establish is "not the same", never "the same": the
    /// cost of a wrong "same" is a file that will not open. For that reason the
    /// file ID is trusted only on a local volume; network and other volumes can
    /// report IDs that repeat or change, so there the paths decide.
    static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        if let firstKey = identity(of: first), let secondKey = identity(of: second) {
            return firstKey.volume.isEqual(secondKey.volume) && firstKey.file.isEqual(secondKey.file)
        }
        return first.resolvingSymlinksInPath().standardizedFileURL.path
            == second.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func identity(of url: URL) -> (volume: NSObjectProtocol, file: NSObjectProtocol)? {
        // A symlink's own resource values describe the link, not its target.
        guard let values = try? url.resolvingSymlinksInPath()
                .resourceValues(forKeys: [.volumeIdentifierKey, .fileResourceIdentifierKey, .volumeIsLocalKey]),
              values.volumeIsLocal == true,
              let volume = values.volumeIdentifier,
              let file = values.fileResourceIdentifier else { return nil }
        return (volume, file)
    }
}

enum DuplicateOwnerPolicy {
    /// Which window to close when a rename leaves two windows on the same path.
    enum Closing: Equatable {
        /// The window that was renamed onto the path.
        case renamed
        /// The window that was already showing the path.
        case existing
        /// Neither: both have work in them, so both stay.
        case neither
    }

    /// Never closes a window that has work in it. With one clean window, that
    /// one closes: nothing is lost, because the file on disk is what both show.
    /// With two clean windows the one that arrived by the rename closes, so the
    /// window that already owned the path keeps it. With work in both, nothing
    /// closes: the editors' own disk-change handling stops either from silently
    /// overwriting the other on save.
    ///
    /// "Has work" is meant to be read generously by the caller: a window in
    /// edit mode counts as having work even if its unsaved flag says otherwise,
    /// because that flag can lag a keystroke.
    static func windowToClose(renamedHasWork: Bool, existingHasWork: Bool) -> Closing {
        switch (renamedHasWork, existingHasWork) {
        case (false, _): .renamed
        case (true, false): .existing
        case (true, true): .neither
        }
    }
}
