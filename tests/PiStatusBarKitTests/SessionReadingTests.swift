import XCTest
@testable import PiStatusBarKit

// Exact-value checks for one session's meaning: what its effective state is,
// what glyph, name and sub a row shows, which session leads when several are
// live, and which cue a transition owes.
//
// Every case names a specific expected value, so none of these tests can pass
// if the reading collapses to "always idle", "never a cue", or "always first".
// Fixtures are inline JSON: one row of the table, no disk.
final class SessionReadingTests: XCTestCase {
    private let now: Double = 1_700_000_000

    private func session(_ state: String, ts: Double,
                         name: String = "", project: String = "",
                         label: String = "", startedAt: Double = 0,
                         pid: Int32 = 4242, eff: String = "") -> Session {
        let o: [String: Any] = ["state": state, "ts": ts, "sessionName": name,
                                "project": project, "label": label,
                                "startedAt": startedAt, "pid": pid]
        var s = Session(json: o, id: "s1")
        s.eff = eff
        return s
    }

    // MARK: priority

    func testPermissionOutranksWorkAndWorkOutranksIdle() {
        XCTAssertEqual(SessionReading.priority(of: "permission"), 2, "a waiting session leads")
        XCTAssertEqual(SessionReading.priority(of: "thinking"), 1, "work comes next")
        XCTAssertEqual(SessionReading.priority(of: "tool"), 1, "a running tool is work")
        XCTAssertEqual(SessionReading.priority(of: "idle"), 0, "idle sessions never lead")
    }

    // MARK: bot state

    func testEachEffectiveStateHasOneBot() {
        XCTAssertEqual(SessionReading.botState(of: "permission"), .waiting, "asking the user")
        XCTAssertEqual(SessionReading.botState(of: "thinking"), .working)
        XCTAssertEqual(SessionReading.botState(of: "tool"), .working, "a running tool is work")
        XCTAssertEqual(SessionReading.botState(of: "idle"), .idle)
        XCTAssertEqual(SessionReading.botState(of: "done"), .idle,
                       "the happy hop belongs to the done cue, not to the state")
        XCTAssertEqual(SessionReading.botState(of: "garbage"), .idle, "an unknown state rests")
    }

    // MARK: joined

    func testJoinedLeavesOutEmptyPartsAndTheirSeparator() {
        XCTAssertEqual(SessionReading.joined(["Running bash", "1m 2s"], separator: " · "), "Running bash · 1m 2s")
        XCTAssertEqual(SessionReading.joined(["Idle", ""], separator: ", "), "Idle", "no clock, no comma")
        XCTAssertEqual(SessionReading.joined(["", "24s"], separator: "  "), "24s", "no text, no leading gap")
        XCTAssertEqual(SessionReading.joined(["", ""], separator: "   "), "")
    }

    // MARK: effective state

    func testWorkingStateStopsBeingFreshAtTheCap() {
        XCTAssertEqual(SessionReading.effectiveState(state: "permission", ts: now - 7300, now: now), "idle",
                       "permission past the 2 hour cap")
        XCTAssertEqual(SessionReading.effectiveState(state: "permission", ts: now - 60, now: now), "permission",
                       "waiting on the user is not stale")
        XCTAssertEqual(SessionReading.effectiveState(state: "thinking", ts: now - 200, now: now), "idle",
                       "thinking past the 3 minute cap")
        XCTAssertEqual(SessionReading.effectiveState(state: "thinking", ts: now - 30, now: now), "thinking",
                       "a heartbeat keeps work alive")
        XCTAssertEqual(SessionReading.effectiveState(state: "done", ts: now, now: now), "idle",
                       "a settled turn shows as idle")
    }

    // MARK: lead selection

    func testPermissionSessionLeadsWorkAndIdle() {
        let lead = SessionReading.lead([
            session("idle", ts: now),
            session("tool", ts: now + 60),
            session("permission", ts: now - 30),
        ], now: now)
        XCTAssertEqual(lead?.state, "permission", "the waiting session leads")
    }

    func testWorkLeadsIdleEvenWhenIdleIsNewer() {
        let lead = SessionReading.lead([
            session("idle", ts: now + 90),
            session("thinking", ts: now),
        ], now: now)
        XCTAssertEqual(lead?.state, "thinking", "work outranks idle despite the older timestamp")
    }

    func testTiesBreakByRecency() {
        let older = session("tool", ts: now)
        let newer = session("thinking", ts: now + 45)
        let lead = SessionReading.lead([older, newer], now: now)
        XCTAssertEqual(lead?.state, "thinking", "same priority: the more recent session leads")
    }

    func testDoneCountsAsIdlePriority() {
        // "done" normalizes to idle inside the reading, so a done session and
        // an idle session tie at priority 0 and the newer one leads.
        let done = SessionReading.lead([
            session("done", ts: now),
            session("idle", ts: now + 5),
        ], now: now)
        XCTAssertEqual(done?.state, "idle", "done normalizes to idle, so the newer idle wins the tie")
    }

    func testNoSessionsLeadsNothing() {
        XCTAssertNil(SessionReading.lead([], now: now), "nothing live, nothing to show")
    }

    // MARK: glyphs, name, sub

    func testPermissionReadingNamesItsParts() throws {
        let r = try XCTUnwrap(SessionReading.read(
            session("permission", ts: now, name: "fix search", label: ""),
            previous: "thinking", now: now))
        XCTAssertEqual(r.effective, "permission")
        XCTAssertEqual(r.glyph, "●")
        XCTAssertEqual(r.name, "fix search")
        XCTAssertEqual(r.sub, "Awaiting input")
        XCTAssertEqual(r.elapsed, "", "waiting on the user shows no clock")
    }

    func testWorkingReadingShowsElapsedTime() throws {
        let r = try XCTUnwrap(SessionReading.read(
            session("tool", ts: now, name: "", project: "my-app", label: "Editing", startedAt: now - 95),
            previous: "thinking", now: now))
        XCTAssertEqual(r.effective, "tool")
        XCTAssertEqual(r.glyph, "◐")
        XCTAssertEqual(r.name, "my-app", "no session name: the project folder stands in")
        XCTAssertEqual(r.sub, "Editing", "the clock is a separate part")
        XCTAssertEqual(r.elapsed, "1m 35s")
    }

    func testWorkingWithoutALabelShowsWorking() throws {
        let r = try XCTUnwrap(SessionReading.read(
            session("tool", ts: now, label: "", startedAt: now - 24),
            previous: nil, now: now))
        XCTAssertEqual(r.sub, "Working")
        XCTAssertEqual(r.elapsed, "24s")
    }

    // MARK: spinner words

    func testSpinnerWordListIsTheEditedFile() {
        XCTAssertEqual(SpinnerWords.all.count, 185)
        XCTAssertEqual(SpinnerWords.all.first, "Accomplishing")
        XCTAssertEqual(SpinnerWords.all.last, "Zigzagging")
        XCTAssertEqual(Set(SpinnerWords.all).count, 185, "no duplicates")
    }

    func testThinkingShowsOneSpinnerWordPerRun() {
        let run = session("thinking", ts: now, label: "Thinking…", startedAt: now - 24)
        XCTAssertEqual(SessionReading.read(run, previous: nil, now: now).sub, "Combobulating…")
        XCTAssertEqual(SessionReading.workingText(run), "Combobulating…", "the menu bar reads the same word")
        // Second tick of the same run: same word, the clock moves on.
        let later = SessionReading.read(run, previous: "thinking", now: now + 40)
        XCTAssertEqual(later.sub, "Combobulating…")
        XCTAssertEqual(later.elapsed, "1m 4s")
        // A new run has a new start clock and a new word.
        let next = session("thinking", ts: now + 100, label: "Thinking…", startedAt: now + 100)
        XCTAssertEqual(SessionReading.read(next, previous: "idle", now: now + 100).sub, "Kneading…")
    }

    func testOnlyThinkingGetsASpinnerWord() {
        XCTAssertEqual(SessionReading.workingText(session("tool", ts: now, label: "Editing")), "Editing")
        XCTAssertEqual(SessionReading.workingText(session("permission", ts: now, label: "Awaiting input")),
                       "Awaiting input")
    }

    func testAbsurdClockDoesNotCrashTheReading() {
        // Session parsing clamps an impossible startedAt to 0; the reading must
        // then show the plain label instead of converting a huge Double to Int.
        let r = SessionReading.read(
            session("thinking", ts: now, label: "", startedAt: 1e30),
            previous: nil, now: now)
        XCTAssertEqual(r.sub, "Philosophising…", "a clockless run still gets a word")
        XCTAssertEqual(r.elapsed, "", "a corrupt clock is ignored, not converted")
    }

    func testIdleReading() throws {
        let r = try XCTUnwrap(SessionReading.read(
            session("idle", ts: now, project: "", label: "Done"),
            previous: "thinking", now: now))
        XCTAssertEqual(r.effective, "idle")
        XCTAssertEqual(r.glyph, "○")
        XCTAssertEqual(r.name, "session", "no name and no project: the generic name")
        XCTAssertEqual(r.sub, "Idle", "the label is not shown when idle")
        XCTAssertEqual(r.elapsed, "", "an idle session shows no clock")
    }

    func testNoNameAndNoProjectFallsBackToSession() throws {
        let r = try XCTUnwrap(SessionReading.read(
            session("idle", ts: now, name: "", project: ""),
            previous: nil, now: now))
        XCTAssertEqual(r.name, "session")
    }

    func testLiveIdleSessionReadsIdle() {
        let r = SessionReading.read(session("idle", ts: now - 1200), previous: "idle", now: now)
        XCTAssertEqual(r.effective, "idle", "a live idle session shows as idle")
    }

    // MARK: cues

    func testFirstSightingNeverSounds() {
        // Otherwise opening the app replays whatever the current state happens to be.
        XCTAssertNil(SessionReading.cue(from: nil, to: "permission"), "first sighting of a waiting session")
        XCTAssertNil(SessionReading.cue(from: nil, to: "idle"), "first sighting of an idle session")
        XCTAssertNil(SessionReading.cue(from: nil, to: "thinking"), "first sighting of a working session")
        XCTAssertNil(SessionReading.cue(from: nil, to: "tool"), "first sighting of a running tool")
    }

    func testPermissionRequestSoundsOnce() {
        XCTAssertEqual(SessionReading.cue(from: "thinking", to: "permission"), .permission, "agent stops to ask")
        XCTAssertEqual(SessionReading.cue(from: "tool", to: "permission"), .permission, "tool wants approval")
        // Permission heartbeats are absent, but a rewrite must still not
        // re-announce the same state.
        XCTAssertNil(SessionReading.cue(from: "permission", to: "permission"), "still waiting, no repeat")
    }

    func testFinishedTurnSounds() {
        // The extension reports a finished run as "done".
        XCTAssertEqual(SessionReading.cue(from: "thinking", to: "done"), .done, "turn finished and reported done")
        XCTAssertEqual(SessionReading.cue(from: "tool", to: "done"), .done, "tool finished and reported done")
        XCTAssertEqual(SessionReading.cue(from: "permission", to: "done"), .done, "answered, then finished and reported done")
        XCTAssertNil(SessionReading.cue(from: "done", to: "done"), "a rewrite of done does not repeat")
        XCTAssertNil(SessionReading.cue(from: "done", to: "idle"), "done settling to idle is not a second finish")
    }

    func testAbortedTurnStaysSilent() {
        // The extension writes "idle" when the user aborts a run with Esc.
        XCTAssertNil(SessionReading.cue(from: "thinking", to: "idle"), "aborted while thinking")
        XCTAssertNil(SessionReading.cue(from: "tool", to: "idle"), "aborted while a tool ran")
        XCTAssertNil(SessionReading.cue(from: "permission", to: "idle"), "aborted at the prompt")
    }

    func testEverythingElseStaysSilent() {
        XCTAssertNil(SessionReading.cue(from: "idle", to: "thinking"), "new turn starting is not a cue")
        XCTAssertNil(SessionReading.cue(from: "idle", to: "idle"), "no change")
        XCTAssertNil(SessionReading.cue(from: "thinking", to: "tool"), "tool to tool is not a cue")
        XCTAssertNil(SessionReading.cue(from: "permission", to: "thinking"), "user answered, work resumed")
        XCTAssertNil(SessionReading.cue(from: "permission", to: "tool"), "user answered, tool resumed")
    }

    func testStalenessTimeoutKeepsTheReadingSilent() {
        // A staleness timeout does not move the reported state: previous and
        // current are the same reported value, so there is nothing to announce.
        // The cue gate for reaped sessions lives at the caller (evaluate).
        let stalePermission = SessionReading.read(
            session("permission", ts: now - 7300), previous: "permission", now: now)
        XCTAssertEqual(stalePermission.effective, "idle", "permission past the 2 hour cap shows idle")
        XCTAssertNil(stalePermission.cue, "a staleness timeout must not sound")

        let staleWorking = SessionReading.read(
            session("thinking", ts: now - 200), previous: "thinking", now: now)
        XCTAssertEqual(staleWorking.effective, "idle", "thinking past the 3 minute cap shows idle")
        XCTAssertNil(staleWorking.cue, "a staleness timeout must not sound")
    }

    func testStalenessKeepsAdvancingAfterAPreviousReading() {
        // The file is unchanged while a session waits, so the session object
        // still carries the previous reading's effective state. The reading
        // must follow the clock anyway, or neither cap ever fires again.
        var permission = session("permission", ts: now)
        permission.eff = SessionReading.read(permission, previous: nil, now: now).effective
        XCTAssertEqual(SessionReading.read(permission, previous: "permission", now: now + 7300).effective,
                       "idle", "the 2 hour permission cap still fires after a previous reading")

        var working = session("thinking", ts: now, startedAt: now)
        working.eff = SessionReading.read(working, previous: nil, now: now).effective
        XCTAssertEqual(SessionReading.read(working, previous: "thinking", now: now + 200).effective,
                       "idle", "the 3 minute working cap still fires after a previous reading")
    }

    func testFinishedTurnReadingSounds() throws {
        let finished = try XCTUnwrap(SessionReading.read(
            session("done", ts: now), previous: "thinking", now: now))
        XCTAssertEqual(finished.cue, .done, "a turn that really finished sounds")
    }

    func testPermissionRequestReadingSounds() throws {
        let asked = try XCTUnwrap(SessionReading.read(
            session("permission", ts: now), previous: "thinking", now: now))
        XCTAssertEqual(asked.cue, .permission, "an agent asking for permission sounds")
    }

    func testReapedSessionIsSilentFromTheReadingAlone() {
        // decide() used to force nil on reaped sessions; the caller gate does
        // that now. The reading itself is silent here because previous equals
        // the reported state, which is the common case in the field.
        let r = SessionReading.read(
            session("thinking", ts: now - 900), previous: "thinking", now: now)
        XCTAssertNil(r.cue, "no state change, no cue")
    }

    // MARK: badge

    func testWaitingShowsTheAttentionBadge() {
        XCTAssertEqual(SessionReading.badge(.waiting, finishedAt: nil, now: now), .attention)
        XCTAssertEqual(SessionReading.badge(.waiting, finishedAt: now - 1, now: now), .attention,
                       "needing you outranks a finished turn")
        XCTAssertNil(SessionReading.badge(.working, finishedAt: nil, now: now))
        XCTAssertNil(SessionReading.badge(.idle, finishedAt: nil, now: now))
    }

    func testDoneBadgeLastsFourSecondsAcrossTicks() {
        let finished = now
        XCTAssertEqual(SessionReading.badge(.done, finishedAt: finished, now: now), .done)
        // Later ticks: the same finish time, the clock moves on.
        XCTAssertEqual(SessionReading.badge(.idle, finishedAt: finished, now: now + 3.9), .done)
        XCTAssertEqual(SessionReading.badge(.working, finishedAt: finished, now: now + 3.9), .done,
                       "another session working still shows the tick")
        XCTAssertNil(SessionReading.badge(.idle, finishedAt: finished, now: now + 4), "gone after 4 s")
        XCTAssertNil(SessionReading.badge(.idle, finishedAt: finished, now: now - 10),
                     "a clock stepped back does not pin the tick")
    }
}
