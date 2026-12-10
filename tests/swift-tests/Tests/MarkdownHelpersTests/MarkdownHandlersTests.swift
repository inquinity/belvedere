import XCTest
@testable import MarkdownHelpers

final class MarkdownHandlersTests: XCTestCase {
    private let own = "com.altmansoftwaredesign.belvedere.quick-look"
    private let markdown: Set<String> = ["net.daringfireball.markdown", "public.markdown"]

    private func ext(_ id: String, _ app: String, _ election: QuickLookPreviewExtension.Election,
                     _ types: Set<String>) -> QuickLookPreviewExtension {
        QuickLookPreviewExtension(identifier: id, appName: app, election: election, contentTypes: types)
    }

    private var belvedereOn: QuickLookPreviewExtension { ext(own, "Belvedere", .use, markdown) }
    private var preview: QuickLookPreviewExtension {
        ext("sh.pluk.md-preview.quick-look", "Markdown Preview", .automatic, ["net.daringfireball.markdown"])
    }
    private var plainText: QuickLookPreviewExtension {
        ext("com.qltextview.app.QLTextViewExtension", "QLTextView", .use, ["public.plain-text", "public.data"])
    }

    func testBelvedereAloneIsTheHandler() {
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [belvedereOn, plainText], ownIdentifier: own), .belvedere)
    }

    func testAnotherMarkdownPreviewThatIsOnShares() {
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [belvedereOn, preview], ownIdentifier: own),
                       .shared(with: ["Markdown Preview"]))
    }

    func testAnotherMarkdownPreviewThatIsOffDoesNotShare() {
        let off = ext(preview.identifier, preview.appName, .ignore, preview.contentTypes)
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [belvedereOn, off], ownIdentifier: own), .belvedere)
    }

    func testBelvedereOffNamesWhoPreviewsInstead() {
        let off = ext(own, "Belvedere", .ignore, markdown)
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [off, preview, plainText], ownIdentifier: own),
                       .off(others: ["Markdown Preview"]))
    }

    func testAutomaticElectionCountsAsOn() {
        let auto = ext(own, "Belvedere", .automatic, markdown)
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [auto], ownIdentifier: own), .belvedere)
    }

    func testMissingExtensionIsNotRegistered() {
        XCTAssertEqual(QuickLookHandlerPlan.state(of: [preview], ownIdentifier: own), .notRegistered)
        XCTAssertNil(QuickLookHandlerPlan.changes(for: [preview], ownIdentifier: own))
    }

    func testChangesTurnBelvedereOnAndMarkdownCompetitorsOff() {
        let off = ext(own, "Belvedere", .ignore, markdown)
        let changes = QuickLookHandlerPlan.changes(for: [off, preview, plainText], ownIdentifier: own)
        XCTAssertEqual(changes, [own: .use, preview.identifier: .ignore])
    }

    func testPlainTextPreviewIsNeverTurnedOff() {
        let changes = QuickLookHandlerPlan.changes(for: [belvedereOn, plainText], ownIdentifier: own)
        XCTAssertEqual(changes, [:])
    }

    func testAutomaticBelvedereIsElectedExplicitly() {
        let auto = ext(own, "Belvedere", .automatic, markdown)
        XCTAssertEqual(QuickLookHandlerPlan.changes(for: [auto], ownIdentifier: own), [own: .use])
    }

    func testTwoCopiesOfOneAppAreOneNameAndOneChange() {
        let copy = ext(preview.identifier, preview.appName, .use, preview.contentTypes)
        let list = [belvedereOn, preview, copy]
        XCTAssertEqual(QuickLookHandlerPlan.state(of: list, ownIdentifier: own), .shared(with: ["Markdown Preview"]))
        XCTAssertEqual(QuickLookHandlerPlan.changes(for: list, ownIdentifier: own), [preview.identifier: .ignore])
    }

    /// The default-app list must cover every Markdown extension Info.plist
    /// declares, and nothing else.
    func testFilenameExtensionsMatchInfoPlist() throws {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        var declared = Set<String>()
        for key in ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"] {
            for decl in plist[key] as? [[String: Any]] ?? [] {
                let tags = decl["UTTypeTagSpecification"] as? [String: Any]
                declared.formUnion(tags?["public.filename-extension"] as? [String] ?? [])
            }
        }
        XCTAssertEqual(Set(markdownFilenameExtensions), declared)
    }
}
