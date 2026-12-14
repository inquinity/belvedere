//
//  FileSearchReturnCommand.swift
//  belvedere
//
//  Which way Go to File opens the chosen file, from the command the search
//  field's editor sends for Return. Kept free of AppKit so the SPM helper
//  tests can pin the key mapping down.
//

import Foundation

/// Where Go to File opens the chosen file.
nonisolated enum FileSearchOpenTarget: Equatable, Sendable {
    case currentTab
    case newTab
    case newWindow
}

nonisolated enum FileSearchReturnCommand {

    /// The field editor's commands that mean "open the chosen row". AppKit
    /// sends Return as `insertNewline:`, Option-Return as
    /// `insertNewlineIgnoringFieldEditor:` and Control-Return as
    /// `insertLineBreak:`. A command missing here is not ignored: the field
    /// performs it, and Option-Return typed a line break into the search
    /// field instead of opening a new window.
    static let openCommands: Set<String> = [
        "insertNewline:",
        "insertNewlineIgnoringFieldEditor:",
        "insertLineBreak:",
    ]

    /// The target for a field-editor command, or nil when the command is not
    /// a Return. Command wins over Option, as it does for the raw key path.
    static func target(forCommand name: String, command: Bool, option: Bool) -> FileSearchOpenTarget? {
        guard openCommands.contains(name) else { return nil }
        if command { return .newTab }
        if option { return .newWindow }
        return .currentTab
    }
}
