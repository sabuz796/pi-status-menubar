import Cocoa
import Security

final class StatusController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    lazy var iconView: BotView = {
        let v = BotView()
        guard let button = statusItem.button else { return v }
        // Transparent placeholder reserves the 22px image slot in the
        // button layout; the live layers draw over it. Title flows right.
        button.image = NSImage(size: NSSize(width: 22, height: 22))
        button.imagePosition = .imageLeading
        button.addSubview(v)
        return v
    }()
    // Pin the overlay onto the image slot the button actually reserves.
    // Pinning at x:0 left the icon sitting a few px left of the text, because
    // NSButton insets its content and centers image + title as a group.
    func layoutIcon() {
        guard let button = statusItem.button else { return }
        let size = BotShape.canvas
        var slot = NSRect(x: 0, y: round((button.bounds.height - size) / 2), width: size, height: size)
        if let cell = button.cell as? NSButtonCell {
            let rect = cell.imageRect(forBounds: button.bounds)
            if rect.width > 0.5 && rect.width < button.bounds.width {
                slot.origin.x = round(rect.midX - size / 2)
            }
        }
        iconView.frame = slot
    }

    var pollTimer: Timer?
    let touchBar = TouchBarController()
    // The session the Touch Bar shows, so a tap there can focus it.
    var touchBarLead: Session?
    // The Touch Bar's own text settings, apart from the menu bar's.
    var touchBarShowText = true
    var touchBarShowTimer = true

    let launchedAt = Date()
    var notNeededSince: Date?
    let launchGrace: TimeInterval = 5
    let idleQuitDelay: TimeInterval = 3

    var sessions: [String: Session] = [:]
    var fileMTimes: [String: Date] = [:]
    var panelPopover: NSPopover?
    var keyMonitor: Any?
    // Global mouse monitor that dismisses the panel on an outside click.
    var outsideClickMonitor: Any?
    private(set) lazy var menuPanel: MenuPanelViewController = {
        let vc = MenuPanelViewController(store: dashboard)
        vc.rows = { [weak self] in self?.panelSessions() ?? [] }
        vc.settings = { [weak self] in
            guard let self else { return .off }
            return .init(showTimer: self.showTimer, showText: self.showLabel,
                         permission: self.cues.permissionEnabled, finish: self.cues.doneEnabled,
                         touchBar: TouchBarHardware.present
                             ? .init(on: self.touchBar.isOn, showText: self.touchBarShowText,
                                     showTimer: self.touchBarShowTimer)
                             : nil)
        }
        vc.toggled = { [weak self] key in self?.toggleByKey(key) }
        // Read the session at click time: a failed focus makes the extension
        // write a new pane id while the panel stays open.
        vc.focusSessionRequested = { [weak self] id in
            guard let self, let s = self.sessions[id] else { return }
            self.focusSession(id: s.id, app: s.terminalApp, pane: s.terminalWindowId,
                              workspace: s.terminalWorkspaceId, termProgram: s.termProgram)
        }
        vc.reportRequested = {
            guard let url = URL(string: issuesURL) else { return }
            NSWorkspace.shared.open(url)
        }
        // The About panel is a window: it needs the app active to come forward.
        vc.aboutRequested = { [weak self] in
            self?.closePanel()
            if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        vc.quitRequested = { [weak self] in self?.quit() }
        return vc
    }()


    var activeBase = ""
    var startedAt: Double = 0
    var lastTitleText: String? = nil
    let dashboard: DashboardStore

    var showTimer = true
    var showLabel = true
    let cues = CuePlayer()
    // Last reported state per session, tracked outside Session because a state
    // file rewrite replaces the Session struct and would reset its stored state.
    // The sound follows the reported state: a staleness timeout leaves it alone.
    var lastReported: [String: String] = [:]
    // When each session last finished a turn (its done cue), for the green tick.
    var finishedAt: [String: Double] = [:]

    override init() {
        dashboard = DashboardStore(cachePath: dashboardCachePath, sessionRoot: sessionRootDir)
        super.init()
        let d = UserDefaults.standard
        if d.object(forKey: "showTimer") != nil { showTimer = d.bool(forKey: "showTimer") }
        if d.object(forKey: "showLabel") != nil { showLabel = d.bool(forKey: "showLabel") }
        if d.object(forKey: "permissionSound") != nil { cues.permissionEnabled = d.bool(forKey: "permissionSound") }
        if d.object(forKey: "doneSound") != nil { cues.doneEnabled = d.bool(forKey: "doneSound") }
        if d.object(forKey: "touchBarText") != nil { touchBarShowText = d.bool(forKey: "touchBarText") }
        if d.object(forKey: "touchBarTimer") != nil { touchBarShowTimer = d.bool(forKey: "touchBarTimer") }
        // On by default where there is a Touch Bar; never touched where there is none.
        if TouchBarHardware.present, d.object(forKey: "touchBar") == nil || d.bool(forKey: "touchBar") {
            touchBar.setOn(true)
        }
        // Write PID file for extension's appRunning() check
        makePrivateDirectory(stateRootDir)
        // The extension creates state.d on its first write, but the poll reads
        // it before that. Without the directory every read fails and logs a
        // warning on each 0.4s tick.
        makePrivateDirectory(stateDir)
        try? String(ProcessInfo.processInfo.processIdentifier).write(toFile: appPidPath, atomically: true, encoding: .utf8)
        statusItem.button?.action = #selector(togglePanel)
        statusItem.button?.target = self
        _ = iconView
        iconView.mirrors = { [weak self] in self?.touchBar.mirrors ?? [] }
        touchBar.tapped = { [weak self] in
            guard let self, let s = self.touchBarLead else { return }
            self.focusSession(id: s.id, app: s.terminalApp, pane: s.terminalWindowId,
                              workspace: s.terminalWorkspaceId, termProgram: s.termProgram)
        }
        iconView.mirrorsChanged()
        render(label: "", bot: .idle, startedAt: 0)
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
        tick()
        startKeyMonitor()
        // A new launch voids a prior explicit Quit.
        try? FileManager.default.removeItem(atPath: quitIntentPath)
        ensureExtensionInstalled()
        // Warm the dashboard cache in the background so the first open renders
        // real numbers instead of the empty snapshot.
        dashboard.refresh()
    }

    // MARK: extension install

    // First launch (and every version change): copy the bundled extension into
    // ~/.pi/agent/extensions/ so Pi loads it. Never touches other config.
    // The content is what decides, not the version: a rebuilt bundle with the
    // same version string still ships its fixes. An edited copy on disk is
    // replaced, but kept next to it as .bak so the edit is recoverable.
    func ensureExtensionInstalled() {
        guard let src = Bundle.main.path(forResource: "pi-statusbar", ofType: "ts") else { return }
        let dest = (NSHomeDirectory() as NSString).appendingPathComponent(".pi/agent/extensions/pi-statusbar.ts")
        Self.installExtension(src: src, dest: dest, sealIntact: bundleSealIntact)
    }

    static func installExtension(src: String, dest: String, sealIntact: () -> Bool,
                                 logPath: String = logFilePath) {
        let destDir = (dest as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
            let srcData = try Data(contentsOf: URL(fileURLWithPath: src))
            if FileManager.default.fileExists(atPath: dest),
               let destData = try? Data(contentsOf: URL(fileURLWithPath: dest)),
               destData == srcData {
                return
            }
            // Pi runs this file inside its own process, and the bundle is
            // usually owned by the user, so an edited copy in Resources would
            // be reinstalled into every Pi session on every launch. The
            // signature seals Resources: a mismatch means the file changed
            // after signing, and then nothing is copied.
            guard sealIntact() else {
                logEvent(level: "error", source: "app", event: "extension-install-refused",
                         ["detail": "app bundle no longer matches its code signature"], to: logPath)
                return
            }
            if FileManager.default.fileExists(atPath: dest) {
                let backup = dest + ".bak"
                try? FileManager.default.removeItem(atPath: backup)
                // Throwing here keeps the edited file rather than replacing it
                // without a copy (the catch logs extension-install-failed).
                try FileManager.default.copyItem(atPath: dest, toPath: backup)
            }
            try? FileManager.default.removeItem(atPath: dest)
            try FileManager.default.copyItem(atPath: src, toPath: dest)
        } catch {
            logEvent(level: "error", source: "app", event: "extension-install-failed",
                     ["detail": String(describing: error)], to: logPath)
        }
    }

    // Does the running bundle still match its signature, Resources included?
    // An unsigned bundle (or one that cannot be checked) fails, so a broken
    // build never installs anything.
    func bundleSealIntact() -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    // MARK: polling

    func tick() {
        reloadSessions()
        evaluate()
        checkLifecycle()
        if panelPopover?.isShown == true { menuPanel.refreshSessions(panelSessions()) }
    }

    func reloadSessions() {
        let (loaded, removed) = SessionRules.loadSessions(stateDir: stateDir, mtimes: &fileMTimes)
        for id in removed {
            sessions[id] = nil
            lastReported[id] = nil
            finishedAt[id] = nil
        }
        for (id, s) in loaded { sessions[id] = s }
    }

    func evaluate() {
        let now = Date().timeIntervalSince1970
        // A real finished turn (the done cue), not a staleness timeout or an
        // abort: only that earns the happy hop.
        var finished = false
        for id in Array(sessions.keys) {
            guard var s = sessions[id] else { continue }
            // What a session file means lives in SessionReading; the mechanics
            // of which file to delete stay in SessionRules. A reaped session is
            // silent: SessionRules.cueToPlay drops its cue, so a staleness
            // timeout does not sound like a finished turn.
            let alive = SessionRules.processAlive(s.pid)
            let reading = SessionReading.read(s, previous: lastReported[id], now: now)
            let reaped = SessionRules.shouldReap(state: s.state, ts: s.ts, pid: s.pid,
                                                 processAlive: alive,
                                                 processStart: alive ? SessionRules.processStartTime(s.pid) : nil,
                                                 now: now)
            if let cue = SessionRules.cueToPlay(reading, reaped: reaped) {
                cues.play(cue)
                if cue == .done {
                    finished = true
                    finishedAt[id] = now
                }
            }
            if reaped {
                try? FileManager.default.removeItem(atPath: (stateDir as NSString).appendingPathComponent(id + ".json"))
                sessions[id] = nil
                fileMTimes[id + ".json"] = nil
                lastReported[id] = nil
                finishedAt[id] = nil
                continue
            }
            s.eff = reading.effective
            lastReported[id] = s.state
            sessions[id] = s
        }
        let lead = SessionReading.lead(Array(sessions.values), now: now)
        // The menu bar (and the Touch Bar, which mirrors it): red while the lead
        // needs you, else a green tick for any session that just finished.
        iconView.badge = SessionReading.badge(lead.map { SessionReading.botState(of: $0.eff) } ?? .idle,
                                              finishedAt: finishedAt.values.max(), now: now)
        statusItem.button?.toolTip = lead.map { s in
            // Display only: the reading's cue is not used here.
            let r = SessionReading.read(s, previous: nil, now: now)
            return "\(r.glyph) \(r.name) — " + SessionReading.joined([r.sub, r.elapsed], separator: " · ")
        }
        if touchBar.isOn {
            // The lead is the newest session when all are idle.
            touchBarLead = lead
            let r = touchBarLead.map { SessionReading.read($0, previous: nil, now: now) }
            touchBar.update(text: TouchBarController.text(activity: r?.sub, elapsed: r?.elapsed ?? "",
                                                          showText: touchBarShowText, showTimer: touchBarShowTimer))
        }
        guard let lead = lead else { renderResting(finished: finished); return }
        switch SessionReading.botState(of: lead.eff) {
        case .waiting:
            render(label: showLabel ? lead.label : "", bot: .waiting, startedAt: 0)
        case .working:
            let working = SessionReading.workingText(lead)
            let text = showLabel ? (working.isEmpty ? "Working…" : working) : ""
            render(label: text, bot: .working, startedAt: lead.startedAt)
        case .idle, .done:
            renderResting(finished: finished)
        }
    }

    func renderResting(finished: Bool = false) { render(label: "", bot: finished ? .done : .idle, startedAt: 0) }

    func checkLifecycle() {
        let now = Date()
        if now.timeIntervalSince(launchedAt) < launchGrace { return }
        // An open panel pins the app: never quit out from under it.
        if panelPopover?.isShown == true {
            notNeededSince = nil
            return
        }
        // A live Pi process keeps the app alive. A session that idles stops
        // refreshing its file, so the file's age says nothing about the
        // process behind it.
        if !sessions.isEmpty || SessionRules.hasLiveProcess(stateDir: stateDir) {
            notNeededSince = nil
            return
        }
        if let since = notNeededSince {
            if now.timeIntervalSince(since) >= idleQuitDelay { NSApp.terminate(nil) }
        } else {
            notNeededSince = now
        }
    }

    // MARK: render

    // The bot animates itself; this only says which state to play and keeps
    // the title and the icon's slot in step with it.
    func render(label: String, bot: BotState, startedAt: Double) {
        activeBase = label
        self.startedAt = startedAt
        iconView.show(bot)
        applyTitle()
        layoutIcon()
    }

    func applyTitle() {
        guard let button = statusItem.button else { return }
        var text = activeBase
        if showTimer, startedAt > 0 {
            let clock = SessionReading.elapsed(max(0, Int(Date().timeIntervalSince1970 - startedAt)))
            text = SessionReading.joined([text, clock], separator: "  ")
        }
        guard text != lastTitleText else { return }
        lastTitleText = text
        if text.isEmpty {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            return
        }
        button.imagePosition = .imageLeading
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 0, weight: .regular),
        ]
        button.attributedTitle = NSAttributedString(string: " \(text)", attributes: attrs)
    }

    @objc func quit() {
        if !writeQuitIntent() {
            logEvent(level: "error", source: "app", event: "quit-marker-failed")
        }
        NSApp.terminate(nil)
    }
}

