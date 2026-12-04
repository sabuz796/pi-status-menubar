import Cocoa
import IOKit

// The bot on the Touch Bar. macOS only shows the Touch Bar of the frontmost
// app, and this app is never frontmost, so it uses the same private
// DFRFoundation calls that Touch Bar utilities (Pock, MTMR, touchbar-claude)
// use: a button in the Control Strip that opens a full-width bar. Every call
// is looked up at run time and skipped when missing, so a macOS that drops
// them loses the Touch Bar bot, not the app.
enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    // Every private call this file makes resolves. Looked up once: the system
    // frameworks do not change while the app runs.
    static let available: Bool = {
        let symbols = ["DFRElementSetControlStripPresenceForIdentifier", "DFRSystemModalShowsCloseBoxWhenFrontMost"]
        let methods: [(AnyClass, String)] = [
            (NSTouchBarItem.self, "addSystemTrayItem:"), (NSTouchBarItem.self, "removeSystemTrayItem:"),
            (NSTouchBar.self, "minimizeSystemModalTouchBar:"),
            (NSTouchBar.self, "presentSystemModalTouchBar:systemTrayItemIdentifier:"),
        ]
        return dfr != nil && symbols.allSatisfy { dlsym(dfr, $0) != nil }
            && methods.allSatisfy { class_getClassMethod($0.0, NSSelectorFromString($0.1)) != nil }
    }()

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) { classCall(NSTouchBarItem.self, "addSystemTrayItem:", item) }
    static func removeSystemTrayItem(_ item: NSTouchBarItem) { classCall(NSTouchBarItem.self, "removeSystemTrayItem:", item) }
    static func minimize(_ bar: NSTouchBar) { classCall(NSTouchBar.self, "minimizeSystemModalTouchBar:", bar) }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    private static func classCall(_ cls: AnyClass, _ name: String, _ arg: AnyObject) {
        let sel = NSSelectorFromString(name)
        guard let m = class_getClassMethod(cls, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(cls, sel, arg)
    }
}

enum TouchBarHardware {
    // The Touch Bar's own HID device, on Intel T2 and Apple silicon alike.
    // Looked up once: hardware does not change while the app runs.
    static let present: Bool = {
        let match = ["IOPropertyMatch": ["Product": "TouchBarUserDevice"]] as CFDictionary
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        defer { if service != 0 { IOObjectRelease(service) } }
        return service != 0
    }()
}

// A view that answers a tap on the Touch Bar.
private final class TapView: NSView {
    var tapped: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tap(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    @objc private func tap(_ sender: NSGestureRecognizer) { tapped() }
}

// The Control Strip button and the bar it opens. It draws nothing itself: the
// menu bar bot computes each frame once and hands the same path to these
// layers, so the Touch Bar costs no extra animation work.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let trayId = NSTouchBarItem.Identifier("io.github.sabuz796.pistatusbar.tray")
    private let mainId = NSTouchBarItem.Identifier("io.github.sabuz796.pistatusbar.main")
    private let bar = NSTouchBar()
    private let tray: NSCustomTouchBarItem
    private let small = CAShapeLayer()
    private let big = CAShapeLayer()
    private let label = NSTextField(labelWithString: "")
    private lazy var mainView = makeMainView()
    private(set) var isOn = false

    // A tap on the open bar: jump to the session it shows.
    var tapped: () -> Void = {}

    // The layers the menu bar bot also draws into, only while shown.
    var mirrors: [CAShapeLayer] { isOn ? [small, big] : [] }

    override init() {
        tray = NSCustomTouchBarItem(identifier: trayId)
        super.init()
        // The Touch Bar is always dark, so the bot is always white there.
        for layer in [small, big] {
            layer.fillRule = .evenOdd
            layer.fillColor = NSColor.white.cgColor
            layer.bounds = CGRect(x: 0, y: 0, width: BotShape.canvas, height: BotShape.canvas)
            layer.contentsScale = 2
        }
        let trayView = TapView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        small.position = CGPoint(x: 15, y: 15)
        trayView.layer?.addSublayer(small)
        trayView.tapped = { [weak self] in self?.open() }
        trayView.setAccessibilityLabel("Pi Status")
        tray.view = trayView
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId]
    }

    // Stays off when the private calls are missing, so the setting shows no
    // checkmark and the bot keeps no Touch Bar mirrors (and no timer for them).
    func setOn(_ on: Bool) {
        let on = on && PrivateTouchBar.available
        guard on != isOn else { return }
        isOn = on
        if on {
            PrivateTouchBar.addSystemTrayItem(tray)
            PrivateTouchBar.setControlStripPresence(trayId, true)
            PrivateTouchBar.showCloseBox(true)
        } else {
            PrivateTouchBar.minimize(bar)
            PrivateTouchBar.setControlStripPresence(trayId, false)
            PrivateTouchBar.removeSystemTrayItem(tray)
        }
    }

    // What the open bar says: the activity and the timer, each only if its
    // setting is on. No session name: the bar is too short to spend on it.
    static func text(activity: String?, elapsed: String, showText: Bool, showTimer: Bool) -> String {
        guard let activity else { return showText ? "No Pi sessions" : "" }
        return SessionReading.joined([showText ? activity : "", showTimer ? elapsed : ""], separator: "   ")
    }

    // Set only on change: the bar is redrawn by the system when it changes.
    func update(text: String) {
        if label.stringValue != text { label.stringValue = text }
    }

    private func open() { PrivateTouchBar.present(bar, trayId: trayId) }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == mainId else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = mainView
        return item
    }

    // The open bar: a bigger bot and the lead session's activity and timer. A tap jumps
    // to that session, the system close box folds it back into the strip.
    private func makeMainView() -> NSView {
        let view = TapView(frame: NSRect(x: 0, y: 0, width: 420, height: 30))
        big.position = CGPoint(x: 18, y: 15)
        big.setAffineTransform(CGAffineTransform(scaleX: 1.25, y: 1.25))
        view.layer?.addSublayer(big)
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 420),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 40),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        view.tapped = { [weak self] in self?.tapped() }
        view.setAccessibilityLabel("Pi session status")
        return view
    }
}
