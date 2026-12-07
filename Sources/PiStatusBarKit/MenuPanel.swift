import Cocoa

// The one popover under the menu bar bot. A segmented control switches between Now
// (the live sessions) and Dashboard (usage). Settings, Report, About and Quit sit in a
// standard menu behind the ⋯ button, so the popover itself shows only what
// changes. The panel never takes the keyboard (see togglePanel), so every
// control in it accepts the first click.

// Full-row hover highlight and click target for a session row.
final class PanelHoverRow: NSView {
    var isHovered = false { didSet { needsDisplay = true } }

    // VoiceOver reaches the row through its accessibility action. For the
    // mouse, the whole highlighted row is the target.
    var activate: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Labels and stack views would swallow the click; route all of it to the row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    // Act on release inside the row, like a menu item.
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { activate?() }
    }

    override func accessibilityPerformPress() -> Bool {
        activate?()
        return activate != nil
    }

    // Our own tracking area: a row.toolTip makes AppKit add an internal one,
    // so "trackingAreas is empty" cannot tell whether ours exists.
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverArea {
            if area.rect == bounds { return }
            removeTrackingArea(area)
        }
        // activeAlways: the panel is not key until clicked, so key-window
        // tracking would leave the first hover unhighlighted.
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    // A quiet neutral fill, resolved at draw time so light and dark both work.
    override func draw(_ dirtyRect: NSRect) {
        guard isHovered else { return }
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
}

// The panel is not key until something inside it is clicked, so AppKit would
// spend the first click on activating the app. These controls take it directly.
final class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// The system segmented control, so it takes the current platform look (Liquid
// Glass on macOS 26 and later). Before macOS 26 its selection draws grey until
// the panel is clicked, because the panel is not key.
final class PanelSegments: NSSegmentedControl {
    convenience init(labels: [String], small: Bool = false) {
        self.init(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        controlSize = small ? .small : .regular
        translatesAutoresizingMaskIntoConstraints = false
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Painted rather than a layer color: a CGColor freezes the appearance it was
// made in, so a light/dark switch would leave the hairline the wrong shade.
final class SeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }
}

func panelLabel(_ text: String, font: NSFont = .systemFont(ofSize: 13),
                color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = font
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

// The menu bar's own bot, at row size: the session's state in the same shape
// and motion the menu bar shows it.
final class SessionMarkView: NSView {
    private let bot: BotView

    init(state: BotState, badge: BotBadge? = nil) {
        // Each row gets its own seed, so two working rows do not move in step.
        bot = BotView(state: state, seed: UInt64.random(in: 1...9999))
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(bot)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22),
        ])
        setAccessibilityElement(false)
        show(state, badge: badge)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    var badge: BotBadge? { bot.badge }

    // A resting session is quieter than one that needs attention, unless its
    // badge (a turn that just finished) is showing.
    func show(_ state: BotState, badge: BotBadge? = nil) {
        bot.show(state)
        bot.badge = badge
        bot.alphaValue = state == .idle && badge == nil ? 0.5 : 1
    }
}

enum PanelTab: Int {
    case now, dashboard
}

final class MenuPanelViewController: NSViewController {
    // bot is SessionReading.botState of the session's effective state; activity
    // is the reading's one-line text; focusHint is the row's tooltip, empty
    // when the session has no terminal to focus; badge is the red ! or green tick.
    typealias SessionRow = (bot: BotState, name: String, activity: String, elapsed: String, id: String,
                            focusHint: String, badge: BotBadge?)

    struct TouchBarSettings {
        var on: Bool
        var showText: Bool
        var showTimer: Bool
    }

    struct Settings {
        var showTimer: Bool
        var showText: Bool
        var hideWhenIdle: Bool
        var permission: Bool
        var finish: Bool
        // nil on a Mac without a Touch Bar, and then its section is not offered.
        var touchBar: TouchBarSettings?

        static let off = Settings(showTimer: false, showText: false, hideWhenIdle: false, permission: false, finish: false,
                                  touchBar: nil)
    }

    // Data and actions come from StatusController; the panel owns no state,
    // so every rebuild reads current truth.
    var rows: () -> [SessionRow] = { [] }
    var settings: () -> Settings = { .off }
    var toggled: (String) -> Void = { _ in }
    var focusSessionRequested: (String) -> Void = { _ in }
    var reportRequested: () -> Void = {}
    var aboutRequested: () -> Void = {}
    var quitRequested: () -> Void = {}

    private let store: DashboardStore
    private let stack = NSStackView()
    private let tabs = PanelSegments(labels: ["Now", "Dashboard"])
    private let nowView = NSStackView()
    private let stats: StatsView
    private var statsTimer: Timer?
    // Session row views that tick() keeps current while the panel is open.
    private(set) var sessionViews: [String: (mark: SessionMarkView, name: NSTextField, activity: NSTextField,
                                             elapsed: NSTextField, row: PanelHoverRow)] = [:]

    init(store: DashboardStore) {
        self.store = store
        self.stats = StatsView(store: store)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func loadView() {
        let container = NSView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.widthAnchor.constraint(equalToConstant: 340),
        ])

        nowView.orientation = .vertical
        nowView.alignment = .leading
        nowView.spacing = 0
        for part in [topBar(), nowView, stats] as [NSView] {
            stack.addArrangedSubview(part)
            part.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        view = container
        select(.now)
    }

    // MARK: showing

    func willShow() {
        _ = view
        select(.now)
        // The footer reads today's numbers from the store; refresh them on open.
        store.refresh { [weak self] _ in self?.rebuildNow() }
    }

    func didClose() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    func select(_ tab: PanelTab) {
        tabs.selectedSegment = tab.rawValue
        nowView.isHidden = tab != .now
        stats.isHidden = tab != .dashboard
        statsTimer?.invalidate()
        statsTimer = nil
        if tab == .dashboard {
            stats.apply(store.snapshot)
            store.refresh { [weak self] snapshot in self?.stats.apply(snapshot) }
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.store.refresh { [weak self] snapshot in self?.stats.apply(snapshot) }
            }
            RunLoop.main.add(t, forMode: .common)
            statsTimer = t
        } else {
            rebuildNow()
        }
        fitSize()
    }

    // NSPopover follows preferredContentSize and animates the change.
    private func fitSize() {
        stack.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 340, height: stack.fittingSize.height)
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        select(PanelTab(rawValue: sender.selectedSegment) ?? .now)
    }

    // MARK: top bar

    private func topBar() -> NSView {
        let bar = NSView()
        tabs.target = self
        tabs.action = #selector(tabChanged(_:))
        tabs.setAccessibilityLabel("View")
        let more = PanelButton()
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More")
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "Settings and more"
        more.target = self
        more.action = #selector(showMenu(_:))
        for v in [tabs, more] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: 44),
            tabs.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14),
            tabs.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            more.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            more.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: 24),
            more.heightAnchor.constraint(equalToConstant: 24),
        ])
        return bar
    }

    // A real NSMenu: checkmarks, separators and ⌘Q come from the system.
    @objc private func showMenu(_ sender: NSButton) {
        let s = settings()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ action: Selector, key: String = "", on: Bool? = nil, tag: String = "",
                  enabled: Bool = true) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.representedObject = tag
            i.isEnabled = enabled
            if let on { i.state = on ? .on : .off }
            menu.addItem(i)
        }
        // A heading in full-strength bold text. A view, not a plain item: AppKit
        // greys out disabled items, and an enabled one would highlight on hover.
        func header(_ title: String) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .bold)
            label.textColor = .labelColor
            label.setAccessibilityRole(.staticText)
            let holder = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
            label.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
                label.centerYAnchor.constraint(equalTo: holder.centerYAnchor, constant: 1),
            ])
            let i = NSMenuItem()
            i.view = holder
            menu.addItem(i)
        }
        header("Menu Bar")
        item("Show Activity Text", #selector(toggleItem(_:)), on: s.showText, tag: "showLabel")
        item("Show Timer", #selector(toggleItem(_:)), on: s.showTimer, tag: "showTimer")
        item("Hide When Idle", #selector(toggleItem(_:)), on: s.hideWhenIdle, tag: "hideWhenIdle")
        // The Touch Bar has its own text and timer settings; they only apply while it is on.
        if let tb = s.touchBar {
            menu.addItem(.separator())
            header("Touch Bar")
            item("Show in Touch Bar", #selector(toggleItem(_:)), on: tb.on, tag: "touchBar")
            item("Show Activity Text", #selector(toggleItem(_:)), on: tb.showText, tag: "touchBarText", enabled: tb.on)
            item("Show Timer", #selector(toggleItem(_:)), on: tb.showTimer, tag: "touchBarTimer", enabled: tb.on)
        }
        menu.addItem(.separator())
        header("Sounds")
        item("Sound When Waiting", #selector(toggleItem(_:)), on: s.permission, tag: "permissionSound")
        item("Sound When Done", #selector(toggleItem(_:)), on: s.finish, tag: "doneSound")
        menu.addItem(.separator())
        item("Report a Bug…", #selector(reportItem(_:)))
        item("About Pi Status Bar", #selector(aboutItem(_:)))
        menu.addItem(.separator())
        item("Quit Pi Status Bar", #selector(quitItem(_:)), key: "q")
        let below = sender.isFlipped ? sender.bounds.maxY + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: sender)
    }

    @objc private func toggleItem(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        toggled(key)
    }
    @objc private func reportItem(_ sender: NSMenuItem) { reportRequested() }
    @objc private func aboutItem(_ sender: NSMenuItem) { aboutRequested() }
    @objc private func quitItem(_ sender: NSMenuItem) { quitRequested() }

    // MARK: now

    func rebuildNow() {
        guard isViewLoaded else { return }
        nowView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        sessionViews.removeAll()
        let sessions = rows()
        sessionOrder = sessions.map { $0.id }
        if sessions.isEmpty {
            addToNow(emptyState())
        } else {
            for s in sessions { addToNow(sessionRow(s)) }
        }
        addToNow(footer())
        if !nowView.isHidden { fitSize() }
    }

    private func addToNow(_ v: NSView) {
        nowView.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: nowView.widthAnchor).isActive = true
    }

    // Name, activity text, mark, clock and focus hint move together, in place,
    // on every tick.
    func refreshSessions(_ sessions: [SessionRow]) {
        guard isViewLoaded, !nowView.isHidden else { return }
        // A session that starts or ends, or a new order, needs a rebuild.
        if sessions.map({ $0.id }) != sessionOrder { rebuildNow(); return }
        for s in sessions {
            guard let v = sessionViews[s.id] else { continue }
            v.mark.show(s.bot, badge: s.badge)
            v.name.stringValue = s.name
            v.activity.stringValue = s.activity
            v.activity.textColor = s.bot == .waiting ? .labelColor : .secondaryLabelColor
            v.elapsed.stringValue = s.elapsed
            describe(v.row, s)
        }
    }

    private(set) var sessionOrder: [String] = []

    private func spoken(_ s: SessionRow) -> String {
        SessionReading.joined([s.activity, s.elapsed], separator: ", ")
    }

    private func describe(_ row: PanelHoverRow, _ s: SessionRow) {
        row.toolTip = s.focusHint.isEmpty ? nil : s.focusHint
        row.setAccessibilityLabel(s.name)
        row.setAccessibilityValue(spoken(s))
        row.setAccessibilityHelp(row.toolTip)
    }

    private func sessionRow(_ s: SessionRow) -> NSView {
        let row = PanelHoverRow()
        row.translatesAutoresizingMaskIntoConstraints = false
        let id = s.id
        row.activate = { [weak self] in self?.focusSessionRequested(id) }
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        describe(row, s)

        let mark = SessionMarkView(state: s.bot, badge: s.badge)
        let name = panelLabel(s.name, font: .systemFont(ofSize: 13, weight: .medium))
        let activity = panelLabel(s.activity, font: .systemFont(ofSize: 12),
                                  color: s.bot == .waiting ? .labelColor : .secondaryLabelColor)
        let elapsed = panelLabel(s.elapsed, font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                                 color: .secondaryLabelColor)
        elapsed.setContentCompressionResistancePriority(.required, for: .horizontal)
        elapsed.setContentHuggingPriority(.required, for: .horizontal)
        for v in [name, activity] {
            v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        [mark, name, activity, elapsed].forEach(row.addSubview)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 44),
            mark.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            mark.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 10),
            name.bottomAnchor.constraint(equalTo: row.centerYAnchor, constant: 1),
            name.trailingAnchor.constraint(lessThanOrEqualTo: elapsed.leadingAnchor, constant: -8),
            activity.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            activity.topAnchor.constraint(equalTo: row.centerYAnchor, constant: 1),
            activity.trailingAnchor.constraint(lessThanOrEqualTo: elapsed.leadingAnchor, constant: -8),
            elapsed.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            elapsed.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        sessionViews[s.id] = (mark, name, activity, elapsed, row)
        return row
    }

    private func emptyState() -> NSView {
        let holder = NSView()
        let mark = SessionMarkView(state: .idle)
        let title = panelLabel("No Pi sessions", font: .systemFont(ofSize: 13, weight: .medium))
        let hint = panelLabel("Start pi in a terminal and it shows up here.", font: .systemFont(ofSize: 12),
                              color: .secondaryLabelColor)
        [mark, title, hint].forEach(holder.addSubview)
        NSLayoutConstraint.activate([
            mark.topAnchor.constraint(equalTo: holder.topAnchor, constant: 14),
            mark.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            title.topAnchor.constraint(equalTo: mark.bottomAnchor, constant: 8),
            title.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            hint.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -18),
        ])
        return holder
    }

    // Today's totals, whatever range the Dashboard is set to: the day bucket for today.
    private func footer() -> NSView {
        let holder = NSView()
        let line = SeparatorView()
        line.translatesAutoresizingMaskIntoConstraints = false
        let today = store.snapshot.days.first { $0.day == Format.dayKey }
        let left = panelLabel("Today " + Format.tokens(today?.tokens ?? 0) + " tokens",
                              font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                              color: .secondaryLabelColor)
        let right = panelLabel((today?.cost ?? 0) > 0 ? Format.cost(today?.cost ?? 0) : "",
                               font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                               color: .secondaryLabelColor)
        [line, left, right].forEach(holder.addSubview)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: holder.topAnchor, constant: 6),
            line.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -14),
            line.heightAnchor.constraint(equalToConstant: 1),
            left.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 8),
            left.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
            left.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -10),
            right.firstBaselineAnchor.constraint(equalTo: left.firstBaselineAnchor),
            right.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -16),
        ])
        return holder
    }
}
