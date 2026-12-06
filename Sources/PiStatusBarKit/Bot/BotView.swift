import Cocoa

// The bot on screen: one shape layer, redrawn from the engine on a timer. The
// fill is the label colour of wherever the view sits (the menu bar or the
// panel), so it is black on a light bar and white on a dark one, and the eye
// holes show the real background.
final class BotView: NSView {
    private let shape = CAShapeLayer()
    private let engine: BotEngine
    private var timer: Timer?
    private var lastPose: BotPose?
    private var asleep = false // display asleep, or the user switched away or locked the screen
    private var observers: [NSObjectProtocol] = []

    // Other layers that show the same frame (the Touch Bar). The path is
    // computed once and shared, so a mirror costs no animation work.
    var mirrors: () -> [CAShapeLayer] = { [] }

    init(state: BotState = .idle, seed: UInt64 = 7) {
        engine = BotEngine(state: state, seed: seed, at: CACurrentMediaTime())
        super.init(frame: NSRect(x: 0, y: 0, width: BotShape.canvas, height: BotShape.canvas))
        wantsLayer = true
        shape.fillRule = .evenOdd
        shape.frame = bounds
        layer?.addSublayer(shape)
        setAccessibilityElement(false)
        // Nobody can see the bot while the display sleeps or the session is
        // switched away or locked: stop the timer, not just the drawing.
        let center = NSWorkspace.shared.notificationCenter
        for (name, value) in [(NSWorkspace.screensDidSleepNotification, true),
                              (NSWorkspace.sessionDidResignActiveNotification, true),
                              (NSWorkspace.screensDidWakeNotification, false),
                              (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.asleep = value
                self?.refresh()
            })
        }
        draw(at: CACurrentMediaTime())
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    // Transparent to clicks: the status button or the row underneath gets them.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ newState: BotState) {
        if engine.request(newState, at: CACurrentMediaTime()) { refresh() }
    }

    // The red ! or green tick on the top-right corner, here and on every mirror.
    var badge: BotBadge? {
        didSet { if badge != oldValue { applyBadge() } }
    }

    private func applyBadge() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for host in [shape] + mirrors() { BadgeLayer.apply(badge, to: host) }
        }
    }

    // MARK: drawing

    private func draw(at now: Double) {
        let pose = engine.frame(at: now, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // Holds in a clip, and Reduce Motion between blinks, repeat the last
        // frame: skip building and sending a path nobody would see change.
        guard pose != lastPose else { return }
        lastPose = pose
        let path = BotShape.path(pose)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path
        for mirror in mirrors() { mirror.path = path }
        CATransaction.commit()
    }

    // The timer runs only while someone can see a bot: the menu bar is on
    // screen (not hidden by a full-screen app) or the Touch Bar shows it.
    func refresh() {
        let visible = window?.occlusionState.contains(.visible) == true || !mirrors().isEmpty
        let run = window != nil && !asleep && visible
        if run, timer == nil {
            // 30 fps: at 22 pt, 60 fps looked no smoother and cost twice the CPU.
            let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.draw(at: CACurrentMediaTime()) }
            t.tolerance = 0.01 // lets macOS line our wake-ups up with others
            RunLoop.main.add(t, forMode: .common)
            timer = t
            lastPose = nil
            draw(at: CACurrentMediaTime())
        } else if !run {
            timer?.invalidate()
            timer = nil
        }
    }

    @objc private func occlusionChanged(_ note: Notification) { refresh() }

    // The Touch Bar was turned on or off: draw the current frame into the
    // new set of layers now, not at the next pose change.
    func mirrorsChanged() {
        lastPose = nil
        refresh()
        draw(at: CACurrentMediaTime())
        applyBadge()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        applyInk()
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shape.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyInk()
    }

    // A CGColor freezes the appearance it was made in, so the ink is resolved
    // in this view's appearance (the menu bar's, inside the status button).
    private func applyInk() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.fillColor = NSColor.labelColor.cgColor
        }
    }

    deinit {
        timer?.invalidate()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
}

// The badge as layers: a coloured disc and a white glyph. It fades in and out;
// the colour and glyph swap without animating.
private final class BadgeLayer: CALayer {
    let disc = CAShapeLayer()
    let glyph = CAShapeLayer()

    override init() {
        super.init()
        disc.path = BotShape.badgeDisc()
        glyph.fillColor = nil
        glyph.strokeColor = NSColor.white.cgColor
        glyph.lineWidth = 1.35
        glyph.lineCap = .round
        glyph.lineJoin = .round
        addSublayer(disc)
        addSublayer(glyph)
        opacity = 0
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not supported") }

    static func apply(_ badge: BotBadge?, to host: CALayer) {
        let layer = host.sublayers?.lazy.compactMap { $0 as? BadgeLayer }.first ?? {
            let l = BadgeLayer()
            l.frame = host.bounds
            l.contentsScale = host.contentsScale
            host.addSublayer(l)
            return l
        }()
        if let badge {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.disc.fillColor = (badge == .attention ? NSColor.systemRed : NSColor.systemGreen).cgColor
            layer.glyph.path = BotShape.badgeGlyph(badge)
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(badge == nil ? 0.35 : 0.15)
        layer.opacity = badge == nil ? 0 : 1
        CATransaction.commit()
    }
}
