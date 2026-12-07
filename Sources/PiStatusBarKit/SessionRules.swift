import Foundation
import Darwin

// The state files the Pi extension writes, and the rules for what they mean
// mechanically: which file wins, when a file went stale, whether the Pi process
// behind it is still alive, and who may delete what. The meaning of a session
// (state, glyphs, cues, lead selection) lives in SessionReading.swift; both are
// AppKit-free on purpose and checkable on their own (swift test).

// State files are untrusted: they live in a user-writable directory and the
// app turns their numbers into Ints and pids. Reject a value that would trap
// (an absurd clock) or wrap onto a live pid (a truncated 32-bit pid) rather
// than trusting the writer.
private let maxSaneClock: Double = 4_102_444_800 // 2100-01-01

private func saneSeconds(_ value: Any?) -> Double {
    // JSON booleans bridge to NSNumber too; a boolean is not a timestamp.
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c" else { return 0 }
    let d = n.doubleValue
    guard d.isFinite, d >= 0, d < maxSaneClock else { return 0 }
    return d
}

private func sanePid(_ value: Any?) -> Int32? {
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c" else { return nil }
    let d = n.doubleValue
    guard d.isFinite, d.rounded() == d, d >= 1, d <= Double(Int32.max) else { return nil }
    return Int32(d)
}

// One session's state file, as the extension wrote it.
struct Session {
    var id: String
    var state: String
    var label: String
    var project: String
    var cwd: String
    var sessionName: String
    var termProgram: String
    var terminalApp: String
    var terminalWindowId: String
    var terminalWorkspaceId: String
    var pid: Int32
    var started: Bool
    var startedAt: Double
    var ts: Double
    var eff: String = "" // the derived state, set by the app

    init(json o: [String: Any], id: String) {
        self.id = id
        self.state = o["state"] as? String ?? "idle"
        self.label = o["label"] as? String ?? ""
        self.project = o["project"] as? String ?? ""
        self.cwd = o["cwd"] as? String ?? ""
        self.sessionName = o["sessionName"] as? String ?? ""
        self.termProgram = o["term_program"] as? String ?? ""
        self.terminalApp = o["terminalApp"] as? String ?? ""
        self.terminalWindowId = o["terminalWindowId"] as? String ?? ""
        self.terminalWorkspaceId = o["terminalWorkspaceId"] as? String ?? ""
        self.pid = sanePid(o["pid"]) ?? 0
        self.started = o["started"] as? Bool ?? true
        self.startedAt = saneSeconds(o["startedAt"])
        self.ts = saneSeconds(o["ts"])
    }
}

// TERM_PROGRAM values do not match the .app names `open -a` resolves, so they
// are translated here, shared by the panel tooltip and the click fallback.
// The value comes from a state file anyone running as the user can write, and
// `open -a` launches whatever it names, full paths included. Only known
// terminals map to an app; anything else is nil, so the row has no target.
func terminalAppName(_ termProgram: String) -> String? {
    switch termProgram {
    case "Apple_Terminal": return "Terminal"
    case "iTerm.app": return "iTerm"
    case "WarpTerminal": return "Warp"
    case "vscode": return "Visual Studio Code"
    case "ghostty": return "Ghostty"
    case "alacritty": return "Alacritty"
    case "WezTerm": return "WezTerm"
    case "Hyper": return "Hyper"
    default: return nil
    }
}

enum SessionRules {
    // How long a pidless file must sit idle before it is retired. The caps
    // that turn a state idle live with the reading, which owns that meaning.
    static let idleReapAfter: TimeInterval = 900 // 15 minutes for files without a pid

    // How long every session must sit idle before the app quits to get out of
    // the way. The extension relaunches it on the next run or prompt.
    static let idleQuitAfter: TimeInterval = 300 // 5 minutes

    // Has Pi been open but doing nothing for idleQuitAfter? Nothing working or
    // waiting, and no file written since then. No files at all is not this
    // rule's call: the no-Pi rule in checkLifecycle handles it. `since` is
    // when the app launched: opening it by hand must give a full wait, not
    // quit at once over idle time that passed before it was running.
    static func idleLongEnough(_ sessions: [Session], now: Double, since: Double = 0) -> Bool {
        guard let newest = sessions.map(\.ts).max() else { return false }
        for s in sessions where SessionReading.priority(of: SessionReading.effectiveState(state: s.state, ts: s.ts, now: now)) > 0 {
            return false
        }
        return now - max(newest, since) >= idleQuitAfter
    }

    // Kernel start times and the extension's whole-second timestamp can differ
    // by a fraction of a second, so a reused pid has to start clearly after the
    // write before the file is retired on that evidence alone.
    static let pidStartTolerance: Double = 5

    // Does the file still belong to a live Pi process? A live session stops
    // refreshing its file while it idles, so age alone must never retire a
    // file with a usable pid; without a pid, age is the only signal left.
    // A live pid is not enough by itself: macOS reuses pids, and a reused one
    // would pin a dead session forever. A process that started after the file
    // was written cannot be the Pi that wrote it.
    static func shouldReap(state: String, ts: Double, pid: Int32, processAlive: Bool,
                           processStart: Double?, now: Double) -> Bool {
        if pid > 0 {
            guard processAlive else { return true }
            // A file with no timestamp is corrupt, not evidence of reuse.
            // A process cannot start in the future: after a backward clock
            // step the kernel start time is ahead of the file, and that is not
            // evidence that the pid was reused.
            if let start = processStart, ts > 0, start <= now, start > ts + pidStartTolerance { return true }
            return false
        }
        return SessionReading.effectiveState(state: state, ts: ts, now: now) == "idle" && now - ts > idleReapAfter
    }

    // A file about to be retired announces nothing: the deletion is the event,
    // not a state change. This gate keeps a staleness timeout or a reused pid
    // from sounding like a finished turn.
    static func cueToPlay(_ reading: Reading, reaped: Bool) -> Cue? {
        reaped ? nil : reading.cue
    }

    // Is that process still running?
    static func processAlive(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    // When the process behind a pid started, in unix seconds, or nil when the
    // pid is gone or the kernel will not answer. Paired with the file's own
    // timestamp, this is what tells a live Pi from a reused pid.
    static func processStartTime(_ pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Double(info.pbi_start_tvsec)
    }

    // MARK: files

    // The state files the extension wrote.
    static func stateFileNames(stateDir: String) -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: stateDir) else {
            logEvent(level: "warn", source: "app", event: "state-dir-unreadable")
            return []
        }
        return files.filter { $0.hasSuffix(".json") }
    }

    // Reads the state directory. Only files whose mtime changed are parsed
    // again; ids whose file vanished come back in `removed`.
    static func loadSessions(stateDir: String, mtimes: inout [String: Date]) -> (sessions: [String: Session], removed: [String]) {
        let fm = FileManager.default
        let files = stateFileNames(stateDir: stateDir)
        let present = Set(files)
        var removed: [String] = []
        for key in Array(mtimes.keys) where !present.contains(key) {
            mtimes[key] = nil
            removed.append((key as NSString).deletingPathExtension)
        }
        var loaded: [String: Session] = [:]
        for f in files {
            let full = (stateDir as NSString).appendingPathComponent(f)
            guard let attrs = try? fm.attributesOfItem(atPath: full),
                  let m = attrs[.modificationDate] as? Date else { continue }
            if mtimes[f] == m { continue }
            mtimes[f] = m
            guard let data = fm.contents(atPath: full) else {
                logEvent(level: "warn", source: "app", event: "state-file-unreadable", ["file": f])
                continue
            }
            guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                logEvent(level: "warn", source: "app", event: "state-file-unparsed", ["file": f])
                continue
            }
            let id = (f as NSString).deletingPathExtension
            loaded[id] = Session(json: o, id: id)
        }
        return (loaded, removed)
    }
}
