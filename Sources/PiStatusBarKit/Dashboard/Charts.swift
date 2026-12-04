import Cocoa

// Tokens per day as columns, oldest on the left. The peak day takes the accent;
// every other day stays neutral, so the one highlight means something.
final class ColumnChartView: NSView {
    // shortcut: a long "All" range shows only its last 60 days, so columns stay
    // readable; bucket into weeks if people want the full history in the chart.
    static let maxDays = 60
    let days: [DayUsage]

    init(days: [DayUsage]) {
        self.days = Array(days.suffix(ColumnChartView.maxDays))
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Tokens per day")
        setAccessibilityValue(summary)
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 64) }

    private var summary: String {
        guard let peak = days.max(by: { $0.tokens < $1.tokens }), peak.tokens > 0 else { return "No usage yet" }
        let active = days.filter { $0.tokens > 0 }.count
        return "\(active) active days, peak \(Format.tokens(peak.tokens)) on \(Format.shortDay(peak.day))"
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !days.isEmpty else { return }
        let gap: CGFloat = days.count > 31 ? 2 : 3
        let width = (bounds.width - gap * CGFloat(days.count - 1)) / CGFloat(days.count)
        let peak = max(1, days.map(\.tokens).max() ?? 0)
        for (index, day) in days.enumerated() {
            let x = CGFloat(index) * (width + gap)
            if day.tokens <= 0 {
                // A 1 point tick: an empty day reads as empty, not as a missing column.
                Palette.emptyTick.setFill()
                NSRect(x: x, y: 0, width: width, height: 1).fill()
                continue
            }
            let height = max(2, CGFloat(day.tokens) / CGFloat(peak) * bounds.height)
            (day.tokens == peak ? Palette.peakFill : Palette.trackFill).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: width, height: height),
                         xRadius: min(2, width / 2), yRadius: min(2, width / 2)).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
