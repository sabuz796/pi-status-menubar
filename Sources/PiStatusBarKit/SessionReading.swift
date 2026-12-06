import Foundation

// One session's meaning in a single reading: state, glyphs, labels, and the
// cue a transition owes, produced by SessionReading per session. The module
// holds no state and imports no AppKit: callers feed it a session, the
// reported previous state, and the clock; they keep their own transitions and
// their own side effects (playing sounds, deleting reaped files, drawing).

// Two moments are worth interrupting for: the agent asking permission, and a
// turn finishing: the decision table lives here with the rest of the meaning.
// The player that makes noise stays in Sounds.swift.
enum Cue {
    case permission
    case done
}

struct Reading {
    let effective: String // the state to show, after staleness and "done"
    let glyph: String // the state mark shown on rows and in the tooltip
    let name: String // what distinguishes this session from others
    let sub: String // the one-line status text
    let elapsed: String // "3m 24s" while working with a start time, else ""
    let cue: Cue? // nil on first sighting and when nothing changed
}

enum SessionReading {
    // Which cue, if any, a state change owes. A first sighting stays silent;
    // waiting for permission does not repeat; only real work finishing counts.
    // The states are the ones the extension reports: it writes "done" when a
    // run finishes and "idle" when the user aborts it (Esc), so only "done"
    // after work earns the done cue; an abort stays silent.
    static func cue(from previous: String?, to current: String) -> Cue? {
        guard let previous = previous.map({ normalized($0) }), previous != normalized(current) else { return nil }
        if current == "permission" { return .permission }
        if current == "done", previous == "thinking" || previous == "tool" || previous == "permission" {
            return .done
        }
        return nil
    }

    // "done" is the reported form of a finished turn; once announced it means
    // idle. Normalized in one place here, and nowhere else.
    private static func normalized(_ state: String) -> String {
        state == "done" ? "idle" : state
    }

    // Staleness caps, aligned with the extension's heartbeat refresh.
    static let workingStaleCap: TimeInterval = 180 // 3 missed heartbeats (30s each)
    static let permissionStaleCap: TimeInterval = 7200 // 2 hours

    // The state to show. A working state that stopped being refreshed shows as
    // idle; permission has no heartbeat (waiting on the user can legitimately
    // last hours), so it has its own, longer cap.
    static func effectiveState(state: String, ts: Double, now: Double) -> String {
        if state == "thinking" || state == "tool" || state == "permission" {
            let cap: Double = state == "permission" ? permissionStaleCap : workingStaleCap
            if now - ts > cap { return "idle" }
            return state
        }
        return state == "done" ? "idle" : state
    }

    // Which session outranks which: a waiting session leads, work comes next,
    // idle comes last (it leads only when every session is idle).
    static func priority(of eff: String) -> Int {
        switch eff {
        case "permission": return 2
        case "thinking", "tool": return 1
        default: return 0
        }
    }

    // The bot that shows an effective state, in the menu bar, on the Touch Bar
    // and on a panel row alike. "done" is not mapped here: the happy hop is
    // owed to a finished turn (the done cue), not to a state.
    static func botState(of eff: String) -> BotState {
        switch eff {
        case "permission": return .waiting
        case "thinking", "tool": return .working
        default: return .idle
        }
    }

    // What a working session is doing: the tool's own label, or while Pi
    // thinks, a spinner word from SpinnerWords.swift. The run's start clock is
    // in the seed, so one run keeps its word and the next run gets a new one.
    static func workingText(_ s: Session) -> String {
        guard s.state == "thinking" else { return s.label }
        return SpinnerWords.pick(seed: "\(s.id)|\(Int(s.startedAt))") + "…"
    }

    // How long the green tick stays after a turn finishes.
    static let doneBadgeFor: TimeInterval = 4

    // The badge a bot carries: waiting for you outranks a recent finish, which
    // shows for doneBadgeFor seconds from the done cue.
    static func badge(_ bot: BotState, finishedAt: Double?, now: Double) -> BotBadge? {
        if bot == .waiting { return .attention }
        if let finishedAt, now >= finishedAt, now - finishedAt < doneBadgeFor { return .done }
        return nil
    }

    // A line of text parts with the empty ones left out, so a session without
    // a clock, or a part its setting hides, leaves no stray separator. Each
    // surface keeps its own separator: " · " in the tooltip, ", " for
    // VoiceOver, a wide gap in the menu bar title and on the Touch Bar.
    static func joined(_ parts: [String], separator: String) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: separator)
    }

    // Everything one session means right now: the reading a caller can lay on
    // the icon, a panel row, or a tooltip without touching the rules again.
    // The effective state is always recomputed from the file: `s.eff` still
    // holds the previous tick's value while the file is unchanged, and
    // staleness must keep advancing with the clock.
    static func read(_ s: Session, previous: String?, now: Double) -> Reading {
        let effective = effectiveState(state: s.state, ts: s.ts, now: now)
        let p = parts(s, effective: effective, now: now)
        return Reading(effective: effective, glyph: p.glyph, name: p.name, sub: p.sub,
                       elapsed: p.elapsed, cue: cue(from: previous, to: s.state))
    }

    // The session the menu bar item shows when several are live: permission
    // outranks work, work outranks idle, ties break by recency. Every session
    // is read fresh with the given clock.
    static func lead(_ sessions: [Session], now: Double) -> Session? {
        func rank(_ s: Session) -> Int {
            priority(of: effectiveState(state: s.state, ts: s.ts, now: now))
        }
        return sessions.max { a, b in
            let pa = rank(a), pb = rank(b)
            return pa == pb ? a.ts < b.ts : pa < pb
        }
    }

    // Sonoma-style state parts: glyph + name + one-line status text, with the
    // working clock kept apart so the panel can align it on its own. Color is
    // the one reading kept out of here: it is AppKit, not meaning, so the
    // caller applies it to the effective state.
    private static func parts(_ s: Session, effective: String,
                              now: Double) -> (glyph: String, name: String, sub: String, elapsed: String) {
        // Pi's own session name is what distinguishes two sessions in the
        // same project; fall back to the project folder when it is empty.
        let name = !s.sessionName.isEmpty ? s.sessionName
                   : (s.project.isEmpty ? "session" : s.project)
        switch effective {
        case "permission":
            return ("●", name, "Awaiting input", "")
        case "thinking", "tool":
            let clock = s.startedAt > 0 ? elapsed(max(0, Int(now - s.startedAt))) : ""
            let text = workingText(s)
            return ("◐", name, text.isEmpty ? "Working" : text, clock)
        default:
            return ("○", name, "Idle", "")
        }
    }

    // "3m 24s" (or just "24s"): the shared clock format for the status bar
    // timer, the tooltip, and the panel's session rows.
    static func elapsed(_ secs: Int) -> String {
        let m = secs / 60, s = secs % 60
        return m > 0 ? "\(m)m \(s)s" : "\(s)s"
    }
}
