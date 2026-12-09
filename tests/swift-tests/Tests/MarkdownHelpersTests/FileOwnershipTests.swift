import XCTest
@testable import MarkdownHelpers

final class FileOwnershipTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileOwnershipTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func makeFile(_ name: String, _ text: String = "text") throws -> URL {
        let url = workspace.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - FileIdentity

    func testTheSameURLIsTheSameFile() throws {
        let file = try makeFile("a.md")
        XCTAssertTrue(FileIdentity.isSameFile(file, file))
    }

    func testTwoDifferentFilesAreNotTheSame() throws {
        let first = try makeFile("a.md", "same text")
        let second = try makeFile("b.md", "same text")
        XCTAssertFalse(FileIdentity.isSameFile(first, second),
                       "equal contents must not make two files one")
    }

    func testASymlinkIsTheFileItPointsAt() throws {
        let file = try makeFile("a.md")
        let link = workspace.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertTrue(FileIdentity.isSameFile(file, link))
        XCTAssertTrue(FileIdentity.isSameFile(link, file))
    }

    func testAHardLinkIsTheSameFile() throws {
        let file = try makeFile("a.md")
        let link = workspace.appendingPathComponent("hard.md")
        try FileManager.default.linkItem(at: file, to: link)
        XCTAssertTrue(FileIdentity.isSameFile(file, link))
    }

    func testPrivateVarIsTheSameFileAsVar() throws {
        let file = try makeFile("a.md")
        guard file.path.hasPrefix("/var/") else { throw XCTSkip("the temporary folder is not under /var here") }
        let spelledOut = URL(fileURLWithPath: "/private" + file.path)
        XCTAssertTrue(FileIdentity.isSameFile(file, spelledOut))
    }

    func testACaseVariantIsTheSameFileOnACaseInsensitiveVolume() throws {
        let file = try makeFile("Readme.md")
        let variant = workspace.appendingPathComponent("README.MD")
        guard FileManager.default.fileExists(atPath: variant.path) else {
            throw XCTSkip("this volume is case-sensitive, so the variant names no file")
        }
        XCTAssertTrue(FileIdentity.isSameFile(file, variant))
    }

    func testAFileThatIsNotThereIsNeverTheSameAsAnother() throws {
        let file = try makeFile("a.md")
        let missing = workspace.appendingPathComponent("missing.md")
        XCTAssertFalse(FileIdentity.isSameFile(file, missing))
        XCTAssertFalse(FileIdentity.isSameFile(missing, file))
    }

    func testTheSameMissingPathFallsBackToComparingPaths() {
        let missing = workspace.appendingPathComponent("missing.md")
        XCTAssertTrue(FileIdentity.isSameFile(missing, missing),
                      "with no file ID to read, an identical path is the best evidence there is")
        XCTAssertFalse(FileIdentity.isSameFile(missing, workspace.appendingPathComponent("other.md")))
    }

    // MARK: - DuplicateOwnerPolicy

    func testAWindowWithWorkIsNeverTheOneThatCloses() {
        for renamedHasWork in [true, false] {
            for existingHasWork in [true, false] {
                let closing = DuplicateOwnerPolicy.windowToClose(renamedHasWork: renamedHasWork,
                                                                  existingHasWork: existingHasWork)
                if closing == .renamed { XCTAssertFalse(renamedHasWork) }
                if closing == .existing { XCTAssertFalse(existingHasWork) }
            }
        }
    }

    func testTwoCleanWindowsLetTheExistingOneKeepThePath() {
        XCTAssertEqual(DuplicateOwnerPolicy.windowToClose(renamedHasWork: false, existingHasWork: false), .renamed)
    }

    func testTheCleanWindowClosesWhenTheOtherHasWork() {
        XCTAssertEqual(DuplicateOwnerPolicy.windowToClose(renamedHasWork: true, existingHasWork: false), .existing)
        XCTAssertEqual(DuplicateOwnerPolicy.windowToClose(renamedHasWork: false, existingHasWork: true), .renamed)
    }

    func testNeitherClosesWhenBothHaveWork() {
        XCTAssertEqual(DuplicateOwnerPolicy.windowToClose(renamedHasWork: true, existingHasWork: true), .neither)
    }
}
