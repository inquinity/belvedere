import XCTest
@testable import MarkdownHelpers

final class QuickLookExtensionStatusTests: XCTestCase {
    private let id = "com.altmansoftwaredesign.belvedere.quick-look"

    func testEnabledExtension() {
        let out = "+    \(id)(2.2.0)\t1234\t2026-11-19 10:00:00 +0000\t/Applications/Belvedere.app/Contents/PlugIns/belvedere-quick-look.appex\n"
        XCTAssertEqual(QuickLookExtensionStatus.parse(out, identifier: id), .enabled)
    }

    func testDisabledExtension() {
        let out = "-    \(id)(2.2.0)\t1234\t2026-11-19\t/x.appex\n"
        XCTAssertEqual(QuickLookExtensionStatus.parse(out, identifier: id), .disabled)
    }

    func testNoLineMeansNotRegistered() {
        XCTAssertEqual(QuickLookExtensionStatus.parse("", identifier: id), .notRegistered)
        XCTAssertEqual(QuickLookExtensionStatus.parse("+    other.ext(1.0)\n", identifier: id), .notRegistered)
    }

    func testUnrecognisedStateIsUnknown() {
        XCTAssertEqual(QuickLookExtensionStatus.parse("     \(id)(2.2.0)\t1\n", identifier: id), .unknown)
    }

    func testRepairCommandsQuoteThePathAndNameTheExtension() {
        let text = QuickLookExtensionStatus.repairCommands(appPath: "/Applications/Belvedere.app", identifier: id)
        XCTAssertTrue(text.contains("pluginkit -a '/Applications/Belvedere.app/Contents/PlugIns/belvedere-quick-look.appex'"))
        XCTAssertTrue(text.contains("pluginkit -e use -i \(id)"))
        XCTAssertTrue(text.contains("qlmanage -r cache"))
    }

    func testRepairCommandsEscapeASingleQuoteInThePath() {
        let text = QuickLookExtensionStatus.repairCommands(appPath: "/Users/o'brien/Belvedere.app", identifier: id)
        XCTAssertTrue(text.contains("'/Users/o'\\''brien/Belvedere.app/Contents/PlugIns/belvedere-quick-look.appex'"))
    }
}
