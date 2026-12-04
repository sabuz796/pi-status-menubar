import Cocoa

// Fills get their own colours per appearance. The label colours invert with the
// appearance and are meant for text, so painting one as a block yields a light
// slab in dark mode with no room for text on top of it.
enum Palette {
    static let trackFill = dynamic(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.09))
    static let emptyTick = dynamic(light: NSColor(white: 0, alpha: 0.18), dark: NSColor(white: 1, alpha: 0.22))
    static let peakFill = NSColor.controlAccentColor

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

// All number formatting and typography lives here, so no view has to know which
// metric is in play and every value that can change keeps monospaced digits.
enum Format {
    // MARK: numbers

    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
        return String(n)
    }

    static func count(_ n: Int) -> String { countFormatter.string(from: NSNumber(value: n)) ?? String(n) }

    static func cost(_ d: Double) -> String { String(format: "$%.2f", d) }

    static func value(_ tokenTotal: Int, _ costTotal: Double, _ metric: Metric) -> String {
        metric == .cost ? cost(costTotal) : tokens(tokenTotal)
    }

    static func magnitude(_ tokenTotal: Int, _ costTotal: Double, _ metric: Metric) -> Double {
        metric == .cost ? costTotal : Double(tokenTotal)
    }

    static func listValue(_ entry: RankedEntry, _ metric: Metric) -> String {
        value(entry.tokens, entry.cost, metric)
    }

    static func listMagnitude(_ entry: RankedEntry, _ metric: Metric) -> Double {
        magnitude(entry.tokens, entry.cost, metric)
    }

    static var dayKey: String { DayKey.key(Date()) }

    // Day keys are "2026-10-17"; an axis reads better as "17 Oct". Month
    // names stay English on purpose, like the keys themselves.
    static func shortDay(_ key: String) -> String {
        DayKey.date(key).map { shortDayFormatter.string(from: $0) } ?? key
    }

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    private static let countFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    // MARK: type

    // Sizes come from text styles. The mono-digit variants keep a right-aligned
    // column still while its value changes.
    static func text(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    static func mono(_ style: NSFont.TextStyle, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    static let rowText = text(.body)
    static let rowTextStrong = text(.body, weight: .medium)
    static let rowValue = mono(.callout)
    static let caption = text(.caption1)

    // The hero is the largest type in the panel, so its tracking is the tightest.
    static func hero(_ number: String) -> NSAttributedString {
        let size = NSFont.preferredFont(forTextStyle: .largeTitle).pointSize
        return NSAttributedString(string: number, attributes: [
            .font: mono(.largeTitle, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .kern: -0.02 * size,
        ])
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// One row of a ranked list. The bar behind it is proportional to the value.
// Only languages carry a mark: a mark that repeats on every row says nothing.
struct RankedRow {
    var label: String
    var text: String
    var magnitude: Double
    var mark: LanguageMarks.Mark?
    var symbol: String?

    init(_ label: String, _ text: String, _ magnitude: Double,
         mark: LanguageMarks.Mark? = nil, symbol: String? = nil) {
        self.label = label
        self.text = text
        self.magnitude = magnitude
        self.mark = mark
        self.symbol = symbol
    }
}

final class RankedRowView: NSView {
    private let bar = NSView()
    private let icon = NSImageView()
    private let row: RankedRow
    private let fraction: CGFloat
    private let leader: Bool

    init(row: RankedRow, fraction: CGFloat, leader: Bool) {
        self.row = row
        self.fraction = fraction
        self.leader = leader
        super.init(frame: .zero)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 6
        addSubview(bar)

        let label = NSTextField(labelWithString: row.label)
        label.font = leader ? Format.rowTextStrong : Format.rowText
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let value = NSTextField(labelWithString: row.text)
        value.font = Format.rowValue
        value.textColor = .secondaryLabelColor
        value.alignment = .right
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)

        for v in [label, value] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        var constraints = [
            heightAnchor.constraint(equalToConstant: 28),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: value.leadingAnchor, constant: -8),
            value.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            value.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ]
        if row.mark != nil || row.symbol != nil {
            icon.imageScaling = .scaleProportionallyDown
            icon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(icon)
            constraints += [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 14),
                icon.heightAnchor.constraint(equalToConstant: 14),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            ]
        } else {
            constraints.append(label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8))
        }
        NSLayoutConstraint.activate(constraints)
        applyColors()
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    // Layer colours are resolved once, so a light/dark switch reapplies them.
    private func applyColors() {
        // Neutral bars; the accent marks only the leader, like the chart's peak.
        bar.layer?.backgroundColor = leader
            ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            : Palette.trackFill.cgColor
        if let mark = row.mark {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            icon.image = LanguageMarks.tinted(mark, dark: dark, size: 14)
            icon.contentTintColor = nil
        } else if let symbol = row.symbol {
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { applyColors() }
    }

    // Frame set directly on every layout: nothing grows or animates, so Reduce
    // Motion needs no branch here.
    override func layout() {
        super.layout()
        let width = fraction <= 0 ? 0 : max(4, fraction * bounds.width)
        bar.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
    }
}

final class RankedListView: NSView {
    init(rows: [RankedRow]) {
        super.init(frame: .zero)
        let maxValue = rows.map(\.magnitude).max() ?? 0
        let leader = maxValue > 0 ? rows.firstIndex { $0.magnitude == maxValue } : nil
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // An empty list says so, instead of leaving a blank area.
        if rows.isEmpty {
            let empty = NSTextField(labelWithString: "Nothing in this range yet")
            empty.font = Format.rowText
            empty.textColor = .secondaryLabelColor
            stack.addArrangedSubview(empty)
            stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        }
        for (index, row) in rows.enumerated() {
            let fraction = maxValue > 0 ? CGFloat(row.magnitude / maxValue) : 0
            let view = RankedRowView(row: row, fraction: fraction, leader: index == leader)
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
    required init?(coder: NSCoder) { fatalError("not supported") }
}
