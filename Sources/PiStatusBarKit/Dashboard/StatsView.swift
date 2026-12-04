import Cocoa

// The Dashboard view of the panel: one big number, three facts, the days as
// columns, then one ranked list chosen by a segmented control. It draws a
// snapshot and owns nothing derived: every apply rebuilds from the snapshot.
final class StatsView: NSView {
    private let store: DashboardStore
    private let hero = NSTextField(labelWithString: "")
    private let unit = NSTextField(labelWithString: "tokens")
    private let facts = NSTextField(labelWithString: "")
    private let rangeControl = PanelSegments(labels: StatsRange.allCases.map(\.label), small: true)
    private let chartHolder = NSView()
    private let axisStart = panelLabel("", font: Format.caption, color: .tertiaryLabelColor)
    private let axisEnd = panelLabel("", font: Format.caption, color: .tertiaryLabelColor)
    private let listControl = PanelSegments(labels: ["Models", "Projects", "Languages", "Tools"], small: true)
    private let listDocument = FlippedView()
    private var snapshot = DashboardSnapshot()
    private lazy var chartHeight = chartHolder.heightAnchor.constraint(equalToConstant: 64)

    init(store: DashboardStore) {
        self.store = store
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        unit.font = Format.text(.body)
        unit.textColor = .secondaryLabelColor
        facts.lineBreakMode = .byTruncatingTail

        rangeControl.target = self
        rangeControl.action = #selector(rangeChanged(_:))
        rangeControl.setAccessibilityLabel("Time range")

        listControl.target = self
        listControl.action = #selector(listChanged(_:))
        listControl.setAccessibilityLabel("Ranking")

        let line = SeparatorView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        listDocument.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = listDocument

        for v in [hero, unit, rangeControl, facts, chartHolder, axisStart, axisEnd, line, listControl, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            hero.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            hero.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            unit.firstBaselineAnchor.constraint(equalTo: hero.firstBaselineAnchor),
            unit.leadingAnchor.constraint(equalTo: hero.trailingAnchor, constant: 6),
            rangeControl.centerYAnchor.constraint(equalTo: hero.centerYAnchor),
            rangeControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            unit.trailingAnchor.constraint(lessThanOrEqualTo: rangeControl.leadingAnchor, constant: -8),

            facts.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 2),
            facts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            facts.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),

            chartHolder.topAnchor.constraint(equalTo: facts.bottomAnchor, constant: 14),
            chartHolder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            chartHolder.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chartHeight,
            axisStart.topAnchor.constraint(equalTo: chartHolder.bottomAnchor, constant: 4),
            axisStart.leadingAnchor.constraint(equalTo: chartHolder.leadingAnchor),
            axisEnd.firstBaselineAnchor.constraint(equalTo: axisStart.firstBaselineAnchor),
            axisEnd.trailingAnchor.constraint(equalTo: chartHolder.trailingAnchor),

            line.topAnchor.constraint(equalTo: axisStart.bottomAnchor, constant: 10),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            line.heightAnchor.constraint(equalToConstant: 1),

            listControl.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 10),
            listControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            scroll.topAnchor.constraint(equalTo: listControl.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            scroll.heightAnchor.constraint(equalToConstant: 200),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            listDocument.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            listDocument.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            listDocument.topAnchor.constraint(equalTo: clip.topAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    func apply(_ snapshot: DashboardSnapshot) {
        self.snapshot = snapshot
        hero.attributedStringValue = Format.hero(Format.tokens(snapshot.tokens.total))
        facts.attributedStringValue = factsLine(snapshot)
        if let index = StatsRange.allCases.firstIndex(of: snapshot.range) {
            rangeControl.selectedSegment = index
        }

        chartHolder.subviews.forEach { $0.removeFromSuperview() }
        // One day is not a trend; the chart starts at two.
        let showChart = snapshot.days.count > 1
        if showChart {
            let chart = ColumnChartView(days: snapshot.days)
            chart.frame = chartHolder.bounds
            chart.autoresizingMask = [.width, .height]
            chartHolder.addSubview(chart)
            axisStart.stringValue = chart.days.first.map { Format.shortDay($0.day) } ?? ""
            axisEnd.stringValue = chart.days.last.map { Format.shortDay($0.day) } ?? ""
        } else {
            axisStart.stringValue = ""
            axisEnd.stringValue = ""
        }
        chartHeight.constant = showChart ? 64 : 0
        applyList()
    }

    // Values in the label colour, words in secondary, so the numbers lead.
    private func factsLine(_ s: DashboardSnapshot) -> NSAttributedString {
        var parts: [(String, String)] = []
        if s.cost.total > 0 { parts.append((Format.cost(s.cost.total), "cost")) }
        parts.append((Format.count(s.sessions), s.sessions == 1 ? "session" : "sessions"))
        parts.append((Format.count(s.activeDays), s.activeDays == 1 ? "active day" : "active days"))
        let out = NSMutableAttributedString()
        for (i, part) in parts.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "    ")) }
            out.append(NSAttributedString(string: part.0, attributes: [
                .font: Format.mono(.callout, weight: .medium), .foregroundColor: NSColor.labelColor,
            ]))
            out.append(NSAttributedString(string: " " + part.1, attributes: [
                .font: Format.text(.callout), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        return out
    }

    private func applyList() {
        let s = snapshot
        let rows: [RankedRow]
        switch listControl.selectedSegment {
        case 1:
            rows = s.projects.map { RankedRow($0.label, Format.listValue($0, s.metric), Format.listMagnitude($0, s.metric)) }
        case 2:
            rows = s.languages.map {
                RankedRow($0.name, Format.count($0.lines) + " lines", Double($0.lines),
                          mark: LanguageMarks.mark(for: $0.name), symbol: LanguageMarks.symbol(for: $0.name))
            }
        case 3:
            rows = s.tools.map { RankedRow($0.label, Format.count($0.count), Double($0.count)) }
        default:
            rows = s.models.map { RankedRow($0.label, Format.listValue($0, s.metric), Format.listMagnitude($0, s.metric)) }
        }
        listDocument.subviews.forEach { $0.removeFromSuperview() }
        let list = RankedListView(rows: rows)
        list.translatesAutoresizingMaskIntoConstraints = false
        listDocument.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: listDocument.topAnchor),
            list.leadingAnchor.constraint(equalTo: listDocument.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: listDocument.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: listDocument.bottomAnchor),
        ])
    }

    @objc private func rangeChanged(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard index >= 0, index < StatsRange.allCases.count else { return }
        store.setRange(StatsRange.allCases[index])
        // setRange publishes without a callback; the refresh delivers the snapshot.
        store.refresh { [weak self] snapshot in self?.apply(snapshot) }
    }

    @objc private func listChanged(_ sender: NSSegmentedControl) {
        applyList()
    }
}
