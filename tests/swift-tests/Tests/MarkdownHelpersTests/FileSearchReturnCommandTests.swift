import AppKit
import XCTest
@testable import MarkdownHelpers

/// Go to File opens the chosen file in this tab (Return), a new tab
/// (Command-Return) or a new window (Option-Return). The field editor reports
/// each as a command; these tests pin which commands count as Return.
final class FileSearchReturnCommandTests: XCTestCase {

    private func name(_ selector: Selector) -> String { NSStringFromSelector(selector) }

    func testReturnOpensInThisTab() {
        XCTAssertEqual(
            FileSearchReturnCommand.target(forCommand: name(#selector(NSResponder.insertNewline(_:))),
                                           command: false, option: false),
            .currentTab)
    }

    func testCommandReturnOpensInANewTab() {
        XCTAssertEqual(
            FileSearchReturnCommand.target(forCommand: name(#selector(NSResponder.insertNewline(_:))),
                                           command: true, option: false),
            .newTab)
    }

    /// The bug: Option-Return arrives as insertNewlineIgnoringFieldEditor:,
    /// which the palette did not treat as Return, so the field typed a line
    /// break and nothing opened.
    func testOptionReturnOpensInANewWindow() {
        XCTAssertEqual(
            FileSearchReturnCommand.target(
                forCommand: name(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))),
                command: false, option: true),
            .newWindow)
    }

    func testControlReturnStillOpensInThisTab() {
        XCTAssertEqual(
            FileSearchReturnCommand.target(forCommand: name(#selector(NSResponder.insertLineBreak(_:))),
                                           command: false, option: false),
            .currentTab)
    }

    func testCommandWinsOverOption() {
        XCTAssertEqual(
            FileSearchReturnCommand.target(
                forCommand: name(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))),
                command: true, option: true),
            .newTab)
    }

    func testOtherCommandsAreNotReturn() {
        for selector in [#selector(NSResponder.moveUp(_:)),
                         #selector(NSResponder.cancelOperation(_:)),
                         #selector(NSResponder.insertTab(_:))] {
            XCTAssertNil(FileSearchReturnCommand.target(forCommand: name(selector),
                                                        command: false, option: true))
        }
    }

    /// Every listed name is a command the field editor (an NSTextView)
    /// implements, so a typo cannot silently drop a key.
    func testListedCommandsAreRealSelectors() {
        for command in FileSearchReturnCommand.openCommands {
            XCTAssertTrue(NSTextView.instancesRespond(to: NSSelectorFromString(command)), command)
        }
    }
}
