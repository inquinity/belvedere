import XCTest
@testable import MarkdownHelpers

final class DropClassifierTests: XCTestCase {
    private func item(_ name: String, _ kind: DroppedItem.Kind) -> DroppedItem {
        DroppedItem(url: URL(fileURLWithPath: "/tmp/\(name)"), kind: kind)
    }

    func testNothingDroppedIsRefused() {
        XCTAssertEqual(DropClassifier.outcome(for: []), .refuse)
    }

    func testOneFolderOpensAsAFolder() {
        let folder = item("notes", .folder)
        XCTAssertEqual(DropClassifier.outcome(for: [folder]), .openFolder(folder.url))
    }

    func testAPackageIsRefused() {
        XCTAssertEqual(DropClassifier.outcome(for: [item("Some.app", .package)]), .refuse)
    }

    func testOtherFilesAreRefused() {
        XCTAssertEqual(DropClassifier.outcome(for: [item("a.png", .otherFile)]), .refuse)
    }

    func testTwoFoldersAreRefusedNotGuessed() {
        XCTAssertEqual(DropClassifier.outcome(for: [item("a", .folder), item("b", .folder)]), .refuse)
    }

    func testAFolderWinsOverFilesInTheSameDrop() {
        let folder = item("notes", .folder)
        let outcome = DropClassifier.outcome(for: [item("a.md", .markdownFile), folder, item("b.md", .markdownFile)])
        XCTAssertEqual(outcome, .openFolder(folder.url), "one drop does one thing")
    }

    func testMarkdownFilesOpenInTheOrderDropped() {
        let first = item("a.md", .markdownFile)
        let second = item("b.md", .markdownFile)
        XCTAssertEqual(DropClassifier.outcome(for: [first, second]), .openFiles([first.url, second.url]))
    }

    func testUnrecognisedItemsAreIgnoredAlongsideMarkdownFiles() {
        let note = item("a.md", .markdownFile)
        let outcome = DropClassifier.outcome(for: [item("a.png", .otherFile), note, item("X.app", .package)])
        XCTAssertEqual(outcome, .openFiles([note.url]))
    }

    func testAFolderPlusAPackageStillOpensTheFolder() {
        let folder = item("notes", .folder)
        XCTAssertEqual(DropClassifier.outcome(for: [item("X.app", .package), folder]), .openFolder(folder.url))
    }

    func testTooManyFilesAreRefusedButTheLimitItselfOpens() {
        let atLimit = (0..<DropClassifier.maxFiles).map { item("f\($0).md", .markdownFile) }
        XCTAssertEqual(DropClassifier.outcome(for: atLimit), .openFiles(atLimit.map(\.url)))
        let over = atLimit + [item("extra.md", .markdownFile)]
        XCTAssertEqual(DropClassifier.outcome(for: over), .refuse)
    }
}
