import Foundation

/// These are observed milliseconds, independent of the journal and store totals.
struct ComputerPeriod: Equatable {
    let start, end: Int64
    init(now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -13, to: today) ?? today
        start = Int64(first.timeIntervalSince1970 * 1000)
        end = Int64(now.timeIntervalSince1970 * 1000)
    }

    func observed(_ rows: [AgentObservedSession]) -> Int64? {
        guard !rows.isEmpty else { return nil }
        var value: Int64 = 0
        for row in rows {
            let a = row.start_ms, b = row.end_ms
            guard b > start, a < end, row.observed_run_ms > 0 else { continue }
            if a >= start && b <= end {
                value = Self.sum(value, row.observed_run_ms)
            } else {
                // A discontinuous observation cannot be split at a time boundary.
                guard b > a, b - a == row.observed_run_ms else { return nil }
                value = Self.sum(value, min(end,b) - max(start,a))
            }
        }
        return value
    }

    static func sum(_ a: Int64, _ b: Int64) -> Int64 {
        let result = a.addingReportingOverflow(b)
        return result.overflow ? .max : result.partialValue
    }
}

extension AgentMedalSheet {
    var isPerfect: Bool { complete && total > 0 && earned == total }
    var progressScore: Int? { complete && total > 0 ? earned * 100_000 / total : nil }
    var summary: String {
        guard total > 0 else { return complete ? "无成就" : "未知" }
        return complete ? "\(earned)/\(total)" : "局部 \(earned)/\(total)"
    }
    /// Never combine unlocks across accounts, products or snapshots.
    static func representative(_ rows: [Self]) -> Self? {
        rows.max {
            let left = $0.progressScore ?? -1, right = $1.progressScore ?? -1
            if left != right { return left < right }
            if $0.read_at != $1.read_at { return $0.read_at < $1.read_at }
            return $0.id > $1.id
        }
    }
}

extension ComputerGame {
    var steamID: Int? {
        guard let product, product.platform == "steam", let id = UInt32(product.appId),
              id > 0, String(id) == product.appId else { return nil }
        return Int(id)
    }

    var totalMS: Int64? { observations.isEmpty ? nil : playedMS }
    var perfect: Bool { bestSheet?.isPerfect == true }
}

enum ComputerTab: String, CaseIterable {
    case owned = "拥有游戏", perfect = "完美通关", rated = "我的评分"
}

enum ComputerSort: String, CaseIterable {
    case name = "名称", total = "总时长", recent = "两周时长", achievement = "成就", rating = "评分"
}

struct ComputerLine: Identifiable {
    let item: ComputerGame
    let recent: Int64?
    var id: String { item.id }

    func number(_ order: ComputerSort, ratings: [String:Int]) -> Int64? {
        switch order {
        case .name: return nil
        case .total: return item.totalMS
        case .recent: return recent
        case .achievement: return item.bestSheet?.progressScore.map(Int64.init)
        case .rating: return ratings[id].map(Int64.init)
        }
    }
}

struct ComputerFilter: Equatable {
    var tab = ComputerTab.owned
    var query = ""
    var sort = ComputerSort.total
    var reverse = false

    mutating func select(_ key: ComputerSort) {
        reverse = key == sort && !reverse
        sort = key
    }

    func results(_ rows: [ComputerLine], ratings: [String:Int]) -> [ComputerLine] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter {
            if tab == .perfect && !$0.item.perfect { return false }
            if tab == .rated && ratings[$0.id] == nil { return false }
            return term.isEmpty || $0.item.game.title.localizedStandardContains(term)
        }.sorted {
            if sort != .name {
                let a = $0.number(sort, ratings: ratings), b = $1.number(sort, ratings: ratings)
                if let a, let b, a != b { return reverse ? a < b : a > b }
                if (a == nil) != (b == nil) { return a != nil }
            }
            let comparison = $0.item.game.title.localizedStandardCompare($1.item.game.title)
            if comparison == .orderedSame { return $0.id < $1.id }
            return comparison == (sort == .name && reverse ? .orderedDescending : .orderedAscending)
        }
    }
}

struct ComputerOverview {
    let id = UUID()
    let lines: [ComputerLine]
    let played, recent: Int64?
    let measured, recentMeasured, perfect: Int
    let products: Set<GroupMember>
    let unlinked: Int
    var priceCount: Int { products.count + unlinked }

    init(_ items: [ComputerGame], period: ComputerPeriod) {
        lines = items.map { ComputerLine(item: $0, recent: period.observed($0.observations)) }
        let all = items.compactMap(\.totalMS), last = lines.compactMap(\.recent)
        measured = all.count
        recentMeasured = last.count
        played = all.isEmpty ? nil : all.reduce(0, ComputerPeriod.sum)
        recent = last.isEmpty ? nil : last.reduce(0, ComputerPeriod.sum)
        perfect = items.filter(\.perfect).count
        products = Set(items.compactMap(\.product))
        unlinked = items.filter { $0.product == nil }.count
    }

    func estimate(_ quotes: [GroupMember:Int]) -> (cents: Int?, count: Int) {
        let prices = products.compactMap { quotes[$0] }.filter { (0...100_000_000).contains($0) }
        return (prices.isEmpty ? nil : prices.reduce(0,+), prices.count)
    }
}

enum EditionScope: String, CaseIterable {
    case all = "全部", platform = "仅平台", computer = "仅本地", multiple = "多版本"

    func includes(_ work: GameEditionSet) -> Bool {
        switch self {
        case .all: return true
        case .platform: return !work.online.isEmpty && work.local.isEmpty
        case .computer: return !work.local.isEmpty && work.online.isEmpty
        case .multiple: return work.count > 1
        }
    }
}
