import XCTest
@testable import PiStatusBarKit

// The per-pass cap rations full reads only. Resumes read just the appended
// bytes, so many growing transcripts must all advance in one pass instead of
// starving the paths that sort last.
final class DashboardPassCapTests: XCTestCase {
    private var base = ""
    private var root = ""
    private let line = "{\"type\":\"message\",\"timestamp\":\"2026-01-02T03:04:05.000Z\",\"message\":{\"role\":\"assistant\",\"usage\":{\"totalTokens\":10},\"content\":[]}}\n"

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-passcap-\(UUID().uuidString)"
        root = base + "/sessions"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    private func file(_ i: Int) -> String { root + String(format: "/s%02d.jsonl", i) }

    private func append(_ path: String) {
        let handle = FileHandle(forWritingAtPath: path)!
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        handle.closeFile()
    }

    func testGrowingFilesBeyondTheCapAllResumeInOnePass() {
        for i in 0..<10 { try? line.write(toFile: file(i), atomically: true, encoding: .utf8) }
        let store = DashboardStore(cachePath: base + "/cache.json", sessionRoot: root)
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 100, "a cold pass reads all ten files")

        for i in 0..<10 { append(file(i)) }
        store.runPassNow()
        XCTAssertEqual(store.maxFilesPerPass, 8)
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 200, "all ten resumes land in one pass")
        XCTAssertEqual(store.bytesReadLastPass, Int64(10 * line.utf8.count), "only the appended bytes are read")

        store.runPassNow()
        XCTAssertEqual(store.bytesReadLastPass, 0, "a second pass reads nothing")
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 200)
    }

    func testNewFilesBeyondTheCapWaitForTheNextPass() {
        try? line.write(toFile: file(0), atomically: true, encoding: .utf8)
        let store = DashboardStore(cachePath: base + "/cache.json", sessionRoot: root)
        store.runPassNow()

        for i in 1...10 { try? line.write(toFile: file(i), atomically: true, encoding: .utf8) }
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 90, "eight full reads, then the cap")
        store.runPassNow()
        XCTAssertEqual(store.lastPassSnapshot.tokens.total, 110, "the last two arrive on the next pass")
    }
}
