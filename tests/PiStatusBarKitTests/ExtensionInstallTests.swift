import XCTest
@testable import PiStatusBarKit

// StatusController.installExtension copies the bundled extension over the
// installed one, keeping an edited copy as .bak, and refuses when the bundle
// seal is broken. All paths live in a temp dir; the log goes there too.
final class ExtensionInstallTests: XCTestCase {
    private var base = ""
    private var src = ""
    private var dest = ""
    private var log = ""

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-install-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        src = base + "/bundle.ts"
        dest = base + "/extensions/pi-statusbar.ts"
        log = base + "/log.jsonl"
        try "bundled".write(toFile: src, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    private func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    private func install(sealIntact: Bool = true) {
        StatusController.installExtension(src: src, dest: dest, sealIntact: { sealIntact }, logPath: log)
    }

    func testMissingDirectoryIsCreatedAndFileInstalled() {
        install()
        XCTAssertEqual(read(dest), "bundled")
        XCTAssertNil(read(dest + ".bak"), "nothing to back up")
    }

    func testIdenticalCopyIsLeftAlone() throws {
        try FileManager.default.createDirectory(atPath: base + "/extensions", withIntermediateDirectories: true)
        try "bundled".write(toFile: dest, atomically: true, encoding: .utf8)
        let before = try FileManager.default.attributesOfItem(atPath: dest)[.modificationDate] as? Date
        install(sealIntact: false)
        XCTAssertEqual(read(dest), "bundled")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dest)[.modificationDate] as? Date, before)
        XCTAssertNil(read(dest + ".bak"), "an identical copy needs no backup")
        XCTAssertNil(read(log), "an identical copy never reaches the seal check")
    }

    func testEditedCopyIsBackedUpAndReplaced() throws {
        try FileManager.default.createDirectory(atPath: base + "/extensions", withIntermediateDirectories: true)
        try "edited".write(toFile: dest, atomically: true, encoding: .utf8)
        install()
        XCTAssertEqual(read(dest + ".bak"), "edited")
        XCTAssertEqual(read(dest), "bundled")
    }

    func testBrokenSealLeavesTheInstalledCopy() throws {
        try FileManager.default.createDirectory(atPath: base + "/extensions", withIntermediateDirectories: true)
        try "edited".write(toFile: dest, atomically: true, encoding: .utf8)
        install(sealIntact: false)
        XCTAssertEqual(read(dest), "edited")
        XCTAssertNil(read(dest + ".bak"))
        XCTAssertTrue(read(log)?.contains("\"event\":\"extension-install-refused\"") == true,
                      "the refusal is logged")
    }
}
