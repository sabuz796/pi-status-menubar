import Foundation

struct TokenTotals: Codable, Equatable {
    var total = 0
    var records = 0

    static func + (a: TokenTotals, b: TokenTotals) -> TokenTotals {
        TokenTotals(total: a.total + b.total, records: a.records + b.records)
    }
}

struct CostTotals: Codable, Equatable {
    var total = 0.0

    static func + (a: CostTotals, b: CostTotals) -> CostTotals {
        CostTotals(total: a.total + b.total)
    }
}

// One day of one transcript. Every dimension is scoped to the day so a range
// filter can rebuild any view without touching the files again.
struct DayBucket: Codable, Equatable {
    var tokens = TokenTotals()
    var cost = CostTotals()
    var byModel: [String: TokenTotals] = [:]
    var costByModel: [String: Double] = [:]
    var toolCalls: [String: Int] = [:]
    var linesByLanguage: [String: Int] = [:]

    static func + (a: DayBucket, b: DayBucket) -> DayBucket {
        var out = DayBucket()
        out.tokens = a.tokens + b.tokens
        out.cost = a.cost + b.cost
        for (k, v) in a.byModel { out.byModel[k] = (out.byModel[k] ?? TokenTotals()) + v }
        for (k, v) in b.byModel { out.byModel[k] = (out.byModel[k] ?? TokenTotals()) + v }
        for (k, v) in a.costByModel { out.costByModel[k, default: 0] += v }
        for (k, v) in b.costByModel { out.costByModel[k, default: 0] += v }
        for (k, v) in a.toolCalls { out.toolCalls[k, default: 0] += v }
        for (k, v) in b.toolCalls { out.toolCalls[k, default: 0] += v }
        for (k, v) in a.linesByLanguage { out.linesByLanguage[k, default: 0] += v }
        for (k, v) in b.linesByLanguage { out.linesByLanguage[k, default: 0] += v }
        return out
    }
}

// What the header control selects. The window is inclusive of today.
enum StatsRange: String, Codable, CaseIterable {
    case day, week, month, all

    var label: String {
        switch self {
        case .day: return "Today"
        case .week: return "7d"
        case .month: return "30d"
        case .all: return "All"
        }
    }

    // nil means no lower bound.
    var window: Int? {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        case .all: return nil
        }
    }
}

struct FileContribution: Codable, Equatable {
    var cwd = ""
    // A subagent run: its header names a parentSession. It adds tokens and
    // cost but is not a session of its own.
    var child = false
    // Keyed "yyyy-MM-dd" in the local calendar. Rows with no usable timestamp
    // land under "", which every bounded range excludes by construction.
    var byDay: [String: DayBucket] = [:]
}

struct FileCursor: Codable, Equatable {
    var inode: UInt64
    var offset: Int64
    var size: Int64
    // When this transcript last changed (nothing written for this long marks
    // the contribution cold enough to prune).
    var lastChanged: Date
    // The file's modification date at scan time. Same size but a newer date
    // means the file was rewritten in place, and the content must be re-read.
    var mtime: Date
}

struct RankedEntry: Codable, Equatable {
    var key: String
    var label: String
    var tokens: Int
    var cost: Double
    var count: Int
}

struct DayUsage: Codable, Equatable {
    var day: String
    var tokens: Int
    var cost: Double
}

struct LanguageEntry: Codable, Equatable {
    var name: String
    var lines: Int
}

struct DashboardSnapshot: Codable, Equatable {
    var range: StatsRange = .all
    var sessions = 0, activeDays = 0
    var tokens = TokenTotals(), cost = CostTotals()
    var days: [DayUsage] = []
    var models: [RankedEntry] = []
    var projects: [RankedEntry] = []
    var languages: [LanguageEntry] = []
    var tools: [RankedEntry] = []
    var metric: Metric { Metric(costTotal: cost.total) }
}

enum Metric: String, Codable {
    case tokens, cost
    init(costTotal: Double) { self = costTotal > 0 ? .cost : .tokens }
}

struct DashboardCache: Codable {
    var version = 3
    var timeZoneIdentifier: String
    var range: StatsRange = .all
    var savedAt: Date
    var cursors: [String: FileCursor]
    var contributions: [String: FileContribution]
    // Pruned transcripts, keyed by path. Retired wholesale (not merged into
    // one blob), so sessions and project rows keep their identity even after
    // the hot set is capped.
    var archive: [String: FileContribution] = [:]
    var snapshot: DashboardSnapshot
}

// The one day key in the app. Rows are stamped with it, ranges are cut by it,
// and "today" is read from it, so all three must use this formatter or a day
// lands in a bucket the range filter does not look at.
enum DayKey {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }()

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    static func date(_ key: String) -> Date? { formatter.date(from: key) }
}
