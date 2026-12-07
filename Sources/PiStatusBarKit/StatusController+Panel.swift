import Cocoa

// Shared serial queue for focusing a multiplexer pane. Module-level because an
// extension cannot add stored static properties.
private let focusQueueShared = DispatchQueue(label: "io.github.sabuz796.pistatusbar.focus", qos: .userInitiated)

// The panel: everything that opens, closes, feeds, and quits through the
// popover under the menu bar bot (Now and Dashboard). Key paths live here too,
// because the panel is not an NSMenu, so AppKit dispatches no keyboard
// equivalents for it.
extension StatusController {
    @objc func togglePanel() {
        guard let button = statusItem.button else { return }
        if let shown = panelPopover, shown.isShown {
            closePanel()
            return
        }
        // The panel does not take the keyboard: activating the app here would
        // swallow the keystrokes of whatever the user was typing in. The
        // popover shows and stays shown without being key (measured), and a
        // click inside it activates the app, which is when the key monitor
        // below starts working.
        menuPanel.willShow()
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = menuPanel
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panelPopover = p
        startOutsideClickMonitor()
    }

    var panelIsOpen: Bool { panelPopover?.isShown == true }

    func closePanel() {
        stopOutsideClickMonitor()
        panelPopover?.performClose(nil)
    }

    // The status item's frame in screen coordinates, so a click on the bot reads
    // as a toggle and not as an outside click.
    private var statusButtonFrame: NSRect {
        guard let b = statusItem.button, let w = b.window else { return .zero }
        return w.convertToScreen(b.convert(b.bounds, to: nil))
    }

    // A transient popover normally closes on an outside click, but this panel is
    // never key and the app is never active, so AppKit does not see those clicks
    // and the panel stayed up. A global monitor does see them.
    func startOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            guard let p = self.panelPopover, p.isShown else { self.stopOutsideClickMonitor(); return }
            let click = NSEvent.mouseLocation
            if p.contentViewController?.view.window?.frame.contains(click) != true,
               !self.statusButtonFrame.contains(click) {
                self.closePanel()
            }
        }
    }

    func stopOutsideClickMonitor() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
    }

    func panelSessions() -> [MenuPanelViewController.SessionRow] {
        Self.panelRows(Array(sessions.values), finishedAt: finishedAt, now: Date().timeIntervalSince1970)
    }

    // Sessions that need the user come first, then work, then idle; ties by
    // recency. The bot state is the menu bar's, so a row shows the same bot.
    static func panelRows(_ sessions: [Session], finishedAt: [String: Double] = [:],
                          now: Double) -> [MenuPanelViewController.SessionRow] {
        sessions.filter { $0.started }.map { s in
            // Display only: the reading's cue is not used here.
            (s, SessionReading.read(s, previous: nil, now: now))
        }.sorted { a, b in
            let pa = SessionReading.priority(of: a.1.effective), pb = SessionReading.priority(of: b.1.effective)
            return pa == pb ? a.0.ts > b.0.ts : pa > pb
        }.map { s, r in
            let bot = SessionReading.botState(of: r.effective)
            return (bot, r.name, r.sub, r.elapsed, s.id, focusHint(s),
                    SessionReading.badge(bot, finishedAt: finishedAt[s.id], now: now))
        }
    }

    // A pane id is an exact target; without one the terminal app is raised.
    static func focusHint(_ s: Session) -> String {
        if !s.terminalWindowId.isEmpty { return "Focus this session in \(s.terminalApp)" }
        return terminalAppName(s.termProgram).map { "Bring \($0) to the front" } ?? ""
    }

    // ⌘D: the Dashboard view of the same popover.
    func showDashboard() {
        if !panelIsOpen { togglePanel() }
        menuPanel.select(.dashboard)
    }

    func toggleByKey(_ key: String) {
        let on: Bool
        switch key {
        case "showTimer":
            showTimer.toggle()
            on = showTimer
        case "showLabel":
            showLabel.toggle()
            on = showLabel
        case "hideWhenIdle":
            hideWhenIdle.toggle()
            on = hideWhenIdle
        case "permissionSound":
            cues.permissionEnabled.toggle()
            on = cues.permissionEnabled
        case "doneSound":
            cues.doneEnabled.toggle()
            on = cues.doneEnabled
        case "touchBar":
            touchBar.setOn(!touchBar.isOn)
            on = touchBar.isOn
            iconView.mirrorsChanged()
        case "touchBarText":
            touchBarShowText.toggle()
            on = touchBarShowText
        case "touchBarTimer":
            touchBarShowTimer.toggle()
            on = touchBarShowTimer
        default:
            return
        }
        UserDefaults.standard.set(on, forKey: key)
        // Sound choices play back so they are audible without waiting for a
        // turn; turning a cue off is silent, matching the native-menu days.
        switch key {
        case "permissionSound": if on { cues.play(.permission) }
        case "doneSound": if on { cues.play(.done) }
        default: break
        }
        evaluate()
    }

    // App-level keyboard paths, usable once the app is active (after a click
    // inside the panel). A local monitor only hears events the app receives,
    // so these do not fire while another app has the keyboard.
    func startKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53, self.panelIsOpen {
                self.closePanel()
                return nil
            }
            if event.modifierFlags.contains(.command),
               let ch = event.charactersIgnoringModifiers?.lowercased() {
                switch ch {
                case "d":
                    self.showDashboard()
                    return nil
                case "q":
                    self.quit()
                    return nil
                default:
                    break
                }
            }
            return event
        }
    }

    private func stopKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    func teardown() {
        // Take the bot off the Touch Bar on the way out, not just with the process.
        touchBar.setOn(false)
        stopKeyMonitor()
        stopOutsideClickMonitor()
    }
    // Focus the session's terminal. A pane id (cmux, tmux) is exact: it runs
    // the multiplexer's own focus command for that pane. Without one the only
    // reachable target is the terminal app itself, raised to the front —
    // best effort, still far better than a dead row.
    func focusSession(id: String, app: String, pane: String, workspace: String, termProgram: String) {
        focusQueue.async {
            if pane.isEmpty || app.isEmpty {
                if let name = terminalAppName(termProgram) { _ = Self.runCLI(["open", "-a", name]) }
                return
            }
            var failed = false
            switch app {
            case "cmux":
                var args = ["cmux", "focus-pane", "--pane", pane]
                if !workspace.isEmpty { args += ["--workspace", workspace] }
                failed = Self.runCLILogged(args) != 0
            case "tmux":
                failed = Self.runCLILogged(["tmux", "select-window", "-t", pane]) != 0
                if !failed { _ = Self.runCLI(["tmux", "select-pane", "-t", pane]) }
            default:
                return
            }
            if failed {
                // A nonzero exit means the pane id is probably stale (pane
                // closed or moved). The marker names the session, so the Pi
                // process that owns it re-detects immediately.
                let marker: [String: Any] = ["sessionId": id,
                                             "ts": Int(Date().timeIntervalSince1970)]
                try? JSONSerialization.data(withJSONObject: marker)
                    .write(to: URL(fileURLWithPath: refreshPanePath), options: .atomic)
            }
        }
    }

    // Runs a CLI and logs command + exit, so a silent focus failure in the
    // field (a GUI PATH, a stale pane id) leaves evidence in log.jsonl.
    private static func runCLILogged(_ args: [String]) -> Int32 {
        let (status, stderr) = runCLI(args)
        logEvent(level: "info", source: "app", event: "focus-cli",
                 ["cmd": args.joined(separator: " "), "exit": String(status), "stderr": stderr])
        return status
    }

    // Runs the CLI and waits, with the shared 2 s timeout. Returns the exit
    // status and stderr, or (-1, "") when the tool could not be launched or
    // ran too long.
    private static func runCLI(_ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        // A GUI-launched app inherits launchd's minimal PATH (/usr/bin, /bin, …),
        // so `env cmux` never finds /opt/homebrew/bin/cmux and focus fails
        // silently. Front-load the standard CLI homes; tools elsewhere on the
        // user's PATH stay out of reach (rare, self-built binaries).
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        let errPipe = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errPipe
        // Set before run(): a fast command can exit before a later assignment.
        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do {
            try p.run()
        } catch {
            return (-1, "")
        }
        if sem.wait(timeout: .now() + 2) == .timedOut {
            p.terminate()
            p.waitUntilExit()
            return (-1, "")
        }
        p.waitUntilExit()
        let data = errPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (p.terminationStatus, stderr)
    }

    // Serializes focus calls so rapid clicks do not interleave.
    private var focusQueue: DispatchQueue { focusQueueShared }
}

// The popover can close on its own (transient behavior) as well as through
// closePanel, so the cleanup hangs off the close itself.
extension StatusController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
        menuPanel.didClose()
    }
}
