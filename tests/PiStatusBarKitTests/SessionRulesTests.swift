import XCTest
@testable import PiStatusBarKit

// Exact-value checks for the session mechanics: what is alive, what gets
// reaped, what the state files parse as. The meaning of a session (state,
// glyphs, cues, lead selection) is tested in SessionReadingTests.
//
// Every case names a specific expected value, so this test cannot pass if a
// rule collapses to "always alive" or "always reaped".
final class SessionRulesTests: XCTestCase {
    private let now: Double = 1_700_000_000

    // MARK: liveness

    func testLiveIdleSessionSurvivesAge() {
        // The extension only heartbeats while a turn works, so a live session
        // that idles for 20 minutes has a file whose timestamp stopped
        // advancing. The file must survive: its Pi process is still running.
        let liveIdle = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                               processStart: nil, now: now)
        XCTAssertFalse(liveIdle, "age alone must not retire a live session (its meaning: SessionReadingTests)")
    }

    func testDeadProcessIsReaped() {
        let dead = SessionRules.shouldReap(state: "thinking", ts: now - 10, pid: 4242, processAlive: false,
                                           processStart: nil, now: now)
        XCTAssertTrue(dead, "the file of a dead Pi process goes away")
    }

    // macOS reuses pids. A running process that started after the file was
    // written cannot be the Pi that wrote it, so the file must not pin the
    // app forever just because its number is live again.
    func testReusedPidIsReapedEvenThoughItIsAlive() {
        let reused = SessionRules.shouldReap(state: "thinking", ts: now - 900, pid: 4242, processAlive: true,
                                             processStart: now - 60, now: now)
        XCTAssertTrue(reused, "a pid that started after the write is a different process")
    }

    // A reaped file must not sound: removing it is the event, not a finished
    // turn. This is the gate evaluate calls before it deletes the file.
    func testReapedSessionAnnouncesNothing() {
        let reading = Reading(effective: "idle", glyph: "○", name: "s", sub: "Idle", elapsed: "", cue: .done)
        XCTAssertNil(SessionRules.cueToPlay(reading, reaped: true), "a reaped file must not sound")
        XCTAssertEqual(SessionRules.cueToPlay(reading, reaped: false), .done, "a live file keeps its cue")
    }

    func testLiveProcessStartedBeforeTheFileIsKept() {
        let live = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                           processStart: now - 4000, now: now)
        XCTAssertFalse(live, "the Pi that wrote the file started before it, so it is the owner")
    }

    // The start time is a whole second from the kernel and the timestamp is a
    // whole second from the extension, so a small gap is not evidence of reuse.
    func testStartJustAfterTheWriteStaysWithinTolerance() {
        let close = SessionRules.shouldReap(state: "tool", ts: now - 100, pid: 4242, processAlive: true,
                                            processStart: now - 97, now: now)
        XCTAssertFalse(close, "3s is inside the clock tolerance, so the file stays")
    }

    // If the wall clock steps backwards, the kernel start time is later than
    // the file timestamps. A process cannot start in the future, so that is a
    // clock skew, not evidence of a reused pid.
    func testFutureProcessStartDoesNotReapALiveSession() {
        let skewed = SessionRules.shouldReap(state: "thinking", ts: now - 10, pid: 4242, processAlive: true,
                                             processStart: now + 60, now: now)
        XCTAssertFalse(skewed, "a start time ahead of the clock is not reuse evidence")
    }

    func testUnknownStartTimeKeepsALivePid() {
        let unknown = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 4242, processAlive: true,
                                              processStart: nil, now: now)
        XCTAssertFalse(unknown, "no start time means no evidence, so the file stays")
    }

    // A file written without a timestamp is corrupt, not proof that its pid was
    // reused, so it keeps the old behaviour and stays.
    func testMissingTimestampKeepsALivePid() {
        let noTs = SessionRules.shouldReap(state: "idle", ts: 0, pid: 4242, processAlive: true,
                                           processStart: now, now: now)
        XCTAssertFalse(noTs, "a missing timestamp is not evidence of reuse")
    }

    func testPidlessFileFallsBackToAge() {
        let noPid = SessionRules.shouldReap(state: "idle", ts: now - 1200, pid: 0, processAlive: false,
                                            processStart: nil, now: now)
        XCTAssertTrue(noPid, "a file with no pid falls back to age")
        let noPidFresh = SessionRules.shouldReap(state: "idle", ts: now - 60, pid: 0, processAlive: false,
                                                 processStart: nil, now: now)
        XCTAssertFalse(noPidFresh, "a fresh file without a pid is kept")
    }

    // MARK: untrusted numbers

    // State files are user-writable, so a number in them must never trap a
    // later conversion or wrap onto a live process.
    func testOutOfRangePidIsNotTruncatedOntoARealProcess() {
        XCTAssertEqual(Session(json: ["pid": 4_294_967_297], id: "x").pid, 0,
                       "a pid past Int32 is unusable, not wrapped onto pid 1")
        XCTAssertEqual(Session(json: ["pid": -7], id: "x").pid, 0)
        XCTAssertEqual(Session(json: ["pid": true], id: "x").pid, 0, "a boolean is not a pid")
        XCTAssertEqual(Session(json: ["pid": 4242], id: "x").pid, 4242)
    }

    func testAbsurdClocksAreTreatedAsUnknown() {
        let bad = Session(json: ["startedAt": 1e30, "ts": -5], id: "x")
        XCTAssertEqual(bad.startedAt, 0, "an out-of-range clock is unknown, not a trap")
        XCTAssertEqual(bad.ts, 0)
        XCTAssertEqual(Session(json: ["ts": 1_700_000_000], id: "x").ts, 1_700_000_000)
    }

    // MARK: loading

    func testLoadSessionsParsesOnlyChangedFilesAndReportsRemovedOnes() {
        let dir = NSTemporaryDirectory() + "pi-statusbar-load-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        func write(_ name: String, label: String) {
            let json = "{\"state\":\"idle\",\"label\":\"\(label)\",\"pid\":0}"
            try? json.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
        }
        write("a.json", label: "first")
        write("b.json", label: "second")

        var mtimes = [String: Date]()
        let first = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(first.sessions.keys.sorted(), ["a", "b"], "both files load on the first pass")
        XCTAssertEqual(first.removed, [], "nothing has vanished yet")
        XCTAssertEqual(first.sessions["a"]?.label, "first")

        // Rewrite one file and stamp a new mtime, so the change is visible to
        // the second pass regardless of the filesystem's timestamp resolution.
        write("a.json", label: "changed")
        try? FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: dir + "/a.json")
        let second = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(second.sessions.keys.sorted(), ["a"], "only the changed file is parsed again")
        XCTAssertEqual(second.sessions["a"]?.label, "changed", "the new label is visible")
        XCTAssertEqual(second.removed, [])

        try? FileManager.default.removeItem(atPath: dir + "/b.json")
        let third = SessionRules.loadSessions(stateDir: dir, mtimes: &mtimes)
        XCTAssertEqual(third.removed, ["b"], "the deleted file is reported as removed")
        XCTAssertNil(third.sessions["b"], "the deleted session is gone")
    }

    // MARK: terminal app

    func testKnownTerminalsMapToTheirApp() {
        XCTAssertEqual(terminalAppName("Apple_Terminal"), "Terminal")
        XCTAssertEqual(terminalAppName("iTerm.app"), "iTerm")
        XCTAssertEqual(terminalAppName("WarpTerminal"), "Warp")
        XCTAssertEqual(terminalAppName("vscode"), "Visual Studio Code")
        XCTAssertEqual(terminalAppName("ghostty"), "Ghostty")
        XCTAssertEqual(terminalAppName("alacritty"), "Alacritty")
        XCTAssertEqual(terminalAppName("WezTerm"), "WezTerm")
        XCTAssertEqual(terminalAppName("Hyper"), "Hyper")
    }

    func testUnknownTermProgramNamesNoApp() {
        // term_program is read from a state file and handed to `open -a`,
        // which launches any app it names, full paths included.
        XCTAssertNil(terminalAppName(""), "no terminal, no target")
        XCTAssertNil(terminalAppName("/tmp/evil.app"), "a path must never reach open -a")
        XCTAssertNil(terminalAppName("Calculator"), "an unknown name must not launch an app")
        XCTAssertNil(terminalAppName("tmux"), "tmux is not an app open -a can raise")
    }

    // MARK: idle quit

    private func file(_ state: String, ts: Double) -> Session {
        Session(json: ["state": state, "ts": ts, "pid": 4242], id: state + String(Int(ts)))
    }

    func testIdleForFiveMinutesAcrossTicks() {
        let sessions = [file("done", ts: now - 299)]
        XCTAssertFalse(SessionRules.idleLongEnough(sessions, now: now), "4 min 59 s: still on")
        // Second tick, same file, the clock moves on.
        XCTAssertTrue(SessionRules.idleLongEnough(sessions, now: now + 1), "5 min: off")
    }

    func testWorkingOrWaitingKeepsTheAppOn() {
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now - 900), file("thinking", ts: now - 10)],
                                                   now: now), "one working session keeps it on")
        XCTAssertFalse(SessionRules.idleLongEnough([file("permission", ts: now - 900)], now: now),
                       "a session waiting for you keeps it on, however long it waits")
        XCTAssertTrue(SessionRules.idleLongEnough([file("thinking", ts: now - 900)], now: now),
                      "a working file with no heartbeat for 15 min is idle")
    }

    func testTheNewestActivityCounts() {
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now - 900), file("done", ts: now - 30)],
                                                   now: now), "a turn that just finished resets the wait")
        XCTAssertFalse(SessionRules.idleLongEnough([], now: now), "no files: the no-Pi rule decides")
        XCTAssertFalse(SessionRules.idleLongEnough([file("idle", ts: now + 600)], now: now),
                       "a clock stepped back does not quit early")
    }

    func testAFreshLaunchGetsItsOwnFiveMinutes() {
        // Pi idle for 15 minutes, then the user opens the app by hand.
        let sessions = [file("idle", ts: now - 900)]
        XCTAssertFalse(SessionRules.idleLongEnough(sessions, now: now + 10, since: now),
                       "10 s after launch: still on")
        // Second tick, 5 minutes after launch.
        XCTAssertTrue(SessionRules.idleLongEnough(sessions, now: now + 300, since: now),
                      "5 min after launch: off")
    }
}
