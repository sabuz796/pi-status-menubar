import AppKit
import XCTest
@testable import PiStatusBarKit

// The Now view across ticks: StatusController.panelRows orders the rows, and
// MenuPanelViewController.refreshSessions updates them in place until the
// order changes.
final class MenuPanelTests: XCTestCase {
    private let now: Double = 1_700_000_000
    private var base = ""

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "pistatusbar-menupanel-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: base + "/sessions", withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: base)
    }

    private func session(_ id: String, _ state: String, ts: Double, started: Bool = true) -> Session {
        Session(json: ["state": state, "ts": ts, "sessionName": id, "startedAt": ts, "pid": 4242,
                       "started": started], id: id)
    }

    private func row(_ id: String, _ bot: BotState, _ activity: String, _ elapsed: String,
                     name: String? = nil, focusHint: String = "",
                     badge: BotBadge? = nil) -> MenuPanelViewController.SessionRow {
        (bot, name ?? id, activity, elapsed, id, focusHint, badge)
    }

    // MARK: panelRows

    func testWaitingFirstThenWorkThenIdleAcrossTwoTicks() {
        let sessions = [
            session("alpha", "thinking", ts: now - 10),
            session("beta", "idle", ts: now),
            session("gamma", "permission", ts: now - 100),
            session("hidden", "permission", ts: now, started: false),
        ]

        let first = StatusController.panelRows(sessions, now: now)
        XCTAssertEqual(first.map(\.id), ["gamma", "alpha", "beta"], "an unstarted session has no row")
        XCTAssertEqual(first.map(\.bot), [.waiting, .working, .idle])
        XCTAssertEqual(first.map(\.activity), ["Awaiting input", "Discombobulating…", "Idle"])
        XCTAssertEqual(first.map(\.elapsed), ["", "10s", ""])

        // Second tick, same files: alpha's heartbeat is past the 3 minute cap,
        // so it rests and sorts behind the more recent idle session.
        let second = StatusController.panelRows(sessions, now: now + 200)
        XCTAssertEqual(second.map(\.id), ["gamma", "beta", "alpha"])
        XCTAssertEqual(second.map(\.bot), [.waiting, .idle, .idle])
        XCTAssertEqual(second.map(\.elapsed), ["", "", ""])
    }

    func testRowsCarryTheBadgeAcrossTicks() {
        let sessions = [session("ask", "permission", ts: now), session("fin", "done", ts: now),
                        session("old", "idle", ts: now - 50)]
        let finishedAt = ["fin": now - 1]
        let first = StatusController.panelRows(sessions, finishedAt: finishedAt, now: now)
        XCTAssertEqual(first.map(\.id), ["ask", "fin", "old"])
        XCTAssertEqual(first.map(\.badge), [.attention, .done, nil])

        // Second tick, four seconds after the finish: the tick is gone.
        let second = StatusController.panelRows(sessions, finishedAt: finishedAt, now: now + 3)
        XCTAssertEqual(second.map(\.badge), [.attention, nil, nil])
    }

    func testFocusHintFollowsTheTerminalTarget() {
        let pane = Session(json: ["state": "idle", "ts": now, "terminalApp": "tmux",
                                  "terminalWindowId": "%3", "term_program": "iTerm.app"], id: "pane")
        let app = Session(json: ["state": "idle", "ts": now, "term_program": "iTerm.app"], id: "app")
        let none = Session(json: ["state": "idle", "ts": now, "term_program": "Calculator"], id: "none")
        XCTAssertEqual(StatusController.focusHint(pane), "Focus this session in tmux", "a pane id wins")
        XCTAssertEqual(StatusController.focusHint(app), "Bring iTerm to the front")
        XCTAssertEqual(StatusController.focusHint(none), "", "no known target, no hint")
        XCTAssertEqual(StatusController.panelRows([pane], now: now).map(\.focusHint),
                       ["Focus this session in tmux"])
    }

    // MARK: refreshSessions

    func testRefreshUpdatesRowsInPlaceUntilTheOrderChanges() throws {
        let vc = MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json",
                                                               sessionRoot: base + "/sessions"))
        var current = [row("a", .working, "Running bash", "5s"), row("b", .idle, "Idle", "")]
        vc.rows = { current }
        _ = vc.view
        XCTAssertEqual(vc.sessionOrder, ["a", "b"])
        let firstRow = try XCTUnwrap(vc.sessionViews["a"]?.row)
        XCTAssertNil(firstRow.toolTip, "no target, no tooltip")

        // Second tick, same order: the same views, new text and a new target.
        current = [row("a", .working, "Reading file", "6s", name: "renamed",
                       focusHint: "Focus this session in tmux"),
                   row("b", .waiting, "Awaiting input", "", badge: .attention)]
        vc.refreshSessions(current)
        XCTAssertEqual(vc.sessionViews["b"]?.mark.badge, .attention, "the badge updates in place")
        XCTAssertNil(vc.sessionViews["a"]?.mark.badge)
        let a = try XCTUnwrap(vc.sessionViews["a"])
        XCTAssertTrue(a.row === firstRow, "an unchanged order keeps the row")
        XCTAssertEqual(a.name.stringValue, "renamed")
        XCTAssertEqual(a.row.toolTip, "Focus this session in tmux")
        XCTAssertEqual(a.row.accessibilityLabel(), "renamed")
        XCTAssertEqual(a.row.accessibilityHelp(), "Focus this session in tmux")
        XCTAssertEqual(a.activity.stringValue, "Reading file")
        XCTAssertEqual(a.elapsed.stringValue, "6s")
        XCTAssertEqual(a.row.accessibilityValue() as? String, "Reading file, 6s")
        XCTAssertEqual(vc.sessionViews["b"]?.activity.stringValue, "Awaiting input")
        XCTAssertEqual(vc.sessionViews["b"]?.row.accessibilityValue() as? String, "Awaiting input")

        // Third tick, the waiting session moves up: the rows are rebuilt.
        current = [current[1], current[0]]
        vc.refreshSessions(current)
        XCTAssertEqual(vc.sessionOrder, ["b", "a"])
        XCTAssertFalse(vc.sessionViews["a"]?.row === firstRow, "a new order rebuilds the rows")
        XCTAssertEqual(vc.sessionViews["a"]?.activity.stringValue, "Reading file")
    }

    // The click hands over only the id; StatusController reads the session's
    // current terminal target at that moment.
    func testClickingARowRequestsFocusById() throws {
        let vc = MenuPanelViewController(store: DashboardStore(cachePath: base + "/cache.json",
                                                               sessionRoot: base + "/sessions"))
        vc.rows = { [self.row("a", .idle, "Idle", "")] }
        var requested: [String] = []
        vc.focusSessionRequested = { requested.append($0) }
        _ = vc.view
        try XCTUnwrap(vc.sessionViews["a"]?.row.activate)()
        XCTAssertEqual(requested, ["a"])
    }
}
