import Foundation

/// Presentation only. Never write the selected copy's numbers back into a game.
enum ProfileMetric {
    static func time(_ ms: Int64?) -> String {
        guard let ms, ms >= 0 else { return "—" }
        if ms == .max { return "超出上限" }
        if ms == 0 { return "0 分" }
        if ms < 1_000 { return "<1 秒" }
        if ms < 60_000 { return "\(ms/1_000) 秒" }
        if ms < 3_600_000 { return "\(ms/60_000) 分" }
        return (Double(ms)/3_600_000).formatted(.number.precision(.fractionLength(1))) + " h"
    }

    static func milliseconds(_ minutes: Int?) -> Int64? {
        guard let minutes, minutes >= 0 else { return nil }
        let (value, overflow) = Int64(minutes).multipliedReportingOverflow(by: 60_000)
        return overflow ? .max : value
    }

    // This sentinel is displayed as "超出上限". A bad duration in a
    // remote archive must not trap while accumulating a platform or library.
    static func sum<T: FixedWidthInteger>(_ a: T, _ b: T) -> T {
        let (result, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : result
    }

    static func recorded(_ seconds: Int) -> Int64 {
        let (value, overflow) = Int64(seconds).multipliedReportingOverflow(by: 1_000)
        return overflow ? .max : value
    }

    // Keep a platform's lifetime and fortnight together. A local play is
    // not evidence for a missing platform field (even if that field is zero).
    static func playback(platform: Int64?, fortnight: Int64?, recorded: Int64?, recent: Int64?) -> (total: Int64?, recent: Int64?) {
        if let platform {
            return (platform, fortnight.flatMap { $0 <= platform ? $0 : nil })
        }
        if let recorded { return (recorded, recent) }
        return (nil, fortnight)
    }

    static func ratio(earned: Int?, total: Int?) -> Double? {
        guard let earned, let total, total > 0, (0...total).contains(earned) else { return nil }
        return Double(earned)/Double(total)
    }

    static func nextOrder(_ key: String, current: String) -> String {
        current == key ? key + "↑" : key
    }
    static func key(_ order: String) -> String {
        order.hasSuffix("↑") ? String(order.dropLast()) : order
    }
    static func ascending(_ order: String) -> Bool {
        (key(order) == "名称") != order.hasSuffix("↑")
    }
}

struct ShelfAwards: Equatable {
    let earned: Int?
    let total: Int?
    var complete = true
    var ratio: Double? { complete ? ProfileMetric.ratio(earned: earned, total: total) : nil }
    var label: String {
        if complete && total == 0 { return "无成就" }
        guard let earned else { return "—" }
        guard let total, total > 0 else { return "\(earned) 项" }
        return (complete ? "" : "局部 ") + "\(earned)/\(total)"
    }
    static func best(_ rows: [Self]) -> Self {
        rows.max { lhs,rhs in
            let a = lhs.ratio ?? -1, b = rhs.ratio ?? -1
            if a != b { return a < b }
            return (lhs.earned ?? -1) < (rhs.earned ?? -1)
        } ?? Self(earned: nil, total: nil)
    }
}

enum ShelfOwnership: String, CaseIterable {
    case all = "全部获取方式", paid = "个人购买", free = "免费领取", shared = "家庭共享", other = "未标明"
    func accepts(_ id: String, ledger: GamePurchases?) -> Bool {
        if self == .all { return true }
        guard let ledger else { return false }
        switch ledger.access?[id] {
        case .purchased: return self == .paid
        case .claimed: return self == .free
        case .shared: return self == .shared
        case nil: return (ledger.amounts[id] ?? 0) > 0 ? self == .paid : self == .other
        }
    }
}

/// A local-only, explicit label. A store match or a shortcut is not proof
/// of a licence. Preserve corrupt preferences instead of overwriting them.
enum LocalGameMarks {
    static let key = "playlog.pc.local.marks.v1"
    static func decode(_ data: Data) -> Set<String>? {
        if data.isEmpty { return [] }
        return try? JSONDecoder().decode(Set<String>.self, from: data)
    }
    static func toggling(_ id: String, in data: Data) -> Data? {
        guard var keys = decode(data) else { return nil }
        if !keys.insert(id).inserted { keys.remove(id) }
        return try? JSONEncoder().encode(keys.sorted())
    }
}

enum DesktopFacet: String, CaseIterable {
    case all = "全部本地记录", marked = "假入库", media = "有影像", saves = "有存档", awards = "有成就记录", reminders = "有提醒", offline = "未关联商品"
    func includes(_ item: ComputerGame, reminders: Set<String>, marked: Set<String>) -> Bool {
        switch self {
        case .all: return true
        case .marked: return marked.contains(item.id)
        case .media: return item.media > 0
        case .saves: return item.saves > 0
        case .awards: return item.medals > 0
        case .reminders: return reminders.contains(item.id)
        case .offline: return item.product == nil
        }
    }
}

struct WorkLine: Identifiable {
    let work: GameEditionSet
    var id: String { work.id }
    let total, recent, platform, local, recordedMS: Int64?
    let awards: ShelfAwards
    let price: Int?
    let labels: [String]
    let last: Int
    init(_ work: GameEditionSet, catalogue: CatalogueVersionIndex, period: ComputerPeriod,
         quotes: [GroupMember:Int], ledger: GamePurchases?, marked: Set<String> = []) {
        self.work = work
        let records = work.online.compactMap { catalogue.record($0) }
        let longest = work.online.compactMap { $0.minutes ?? catalogue.record($0)?.minutes }.max()
        let end = Int(period.end / 1_000)
        let sessions = work.sessions.compactMap { row -> Session? in
            guard row.countsAsPlay, row.start < end, row.end < 253402300800 else { return nil }
            var clipped = row
            clipped.end = min(end, row.end)
            return clipped
        }
        let recorded = sessions.isEmpty ? nil : Int64(playedSeconds(sessions)) * 1_000
        let recordedRecent = sessions.isEmpty ? nil : Int64(playedSeconds(sessions, since: Int(period.start/1_000))) * 1_000
        let online = ProfileMetric.milliseconds(longest)
        recordedMS = recorded
        let pc = work.local.compactMap(\.totalMS).max()
        // Platform totals and local observations can describe the same time.
        // Keep both visible and take a single maximum per work, never add them.
        platform = online
        local = pc
        let pair = ProfileMetric.playback(platform: online, fortnight: ProfileMetric.milliseconds(records.compactMap(\.fortnight).max()),
                                          recorded: recorded, recent: recordedRecent)
        let longestKnown = [pair.total, pc].compactMap { $0 }.max()
        total = longestKnown
        let localRecent = work.local.compactMap { period.observed($0.observations) }.max()
        let recentMax = [pair.recent, localRecent].compactMap { $0 }.max()
        if let recentMax, let ceiling = longestKnown, recentMax > ceiling {
            recent = nil
        } else { recent = recentMax }
        var badges = records.map { ShelfAwards(earned: $0.earned, total: $0.total) }
        for game in work.local {
            if let sheet = game.bestSheet {
                badges.append(ShelfAwards(earned: sheet.earned, total: sheet.total, complete: sheet.complete))
            }
        }
        awards = .best(badges)
        let prices = work.local.compactMap { $0.product }.compactMap { quotes[$0] }
        price = (prices + records.compactMap(\.listCNY)).filter { (0...100_000_000).contains($0) }.max()
        var sources = [String]()
        if let ledger {
            let values = work.online.map { copy -> String in
                let kind = ledger.source(copy.id)
                guard let amount = ledger.amounts[copy.id] else { return kind }
                let paid = (Double(amount)/100).formatted(.number.precision(.fractionLength(0...2)))
                return kind + " ¥" + paid
            }
            sources = Set(values).subtracting(["平台库"]).sorted()
        }
        if work.local.contains(where: { marked.contains($0.id) }) {
            sources.append(work.count > 1 ? "含假入库版本" : "假入库")
        }
        labels = sources
        last = work.latest > 0 && work.latest <= end ? work.latest : 0
    }
    func value(_ key: String) -> Int64? {
        switch key {
        case "总时长": return total
        case "两周时长": return recent
        case "成就": return awards.ratio.map { Int64($0 * 100_000) }
        case "最近活动": return last > 0 ? Int64(last) : nil
        default: return nil
        }
    }
}

struct WorkFilter: Equatable {
    var scope = EditionScope.all
    var query = ""
    var order = "总时长"
    var source = ""
    var awardsOnly = false

    func results(_ lines: [WorkLine]) -> [WorkLine] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = ProfileMetric.key(order), ascending = ProfileMetric.ascending(order)
        return lines.filter { line in
            let item = line.work
            guard scope.includes(item), !awardsOnly || line.awards.ratio != nil else { return false }
            if !source.isEmpty && !(source == "本地" && !item.local.isEmpty) &&
                !item.online.contains(where: { $0.platform == source }) { return false }
            if term.isEmpty || item.title.localizedStandardContains(term) { return true }
            return item.local.contains { $0.game.title.localizedStandardContains(term) } ||
                item.online.contains { $0.title.localizedStandardContains(term) }
        }.sorted { a,b in
            if key != "名称" {
                let x = a.value(key), y = b.value(key)
                if let x, let y, x != y { return ascending ? x < y : x > y }
                if (x == nil) != (y == nil) { return x != nil }
            }
            let comparison = a.work.title.localizedStandardCompare(b.work.title)
            if comparison == .orderedSame { return a.id < b.id }
            return comparison == (key == "名称" && !ascending ? .orderedDescending : .orderedAscending)
        }
    }
}

struct WorkSummary {
    let lines: [WorkLine]
    let platforms, desktops, multiple, perfect, measured, priced: Int
    let value: Int?
    let played: Int64?
    let distribution: [(String, Int)]
    let leaders: [WorkLine]
    init(_ lines: [WorkLine]) {
        self.lines = lines
        let online = lines.flatMap(\.work.online)
        platforms = online.count
        desktops = lines.reduce(0) { $0 + $1.work.local.count }
        multiple = lines.filter { $0.work.count > 1 }.count
        perfect = lines.filter { $0.awards.ratio == 1 }.count
        let times = lines.compactMap(\.total)
        measured = times.count
        played = times.isEmpty ? nil : times.reduce(0, ComputerPeriod.sum)
        let prices = lines.compactMap(\.price)
        priced = prices.count
        value = prices.isEmpty ? nil : prices.reduce(0, +)
        var counts = Dictionary(grouping: online, by: \.platform).mapValues(\.count)
        if desktops > 0 { counts["本地", default: 0] += desktops }
        distribution = counts.map { ($0.key, $0.value) }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0 < $1.0
        }
        leaders = Array(lines.lazy.filter { $0.last > 0 }.prefix(3))
    }
}

extension ComputerOverview {
    /// One entry per computer and game. Prioritize a recent play, the next
    /// reminder and a game in progress, then fill from the most recent records.
    func spotlights(_ alerts: [String:Date]) -> [ComputerLine] {
        var picks = [ComputerLine]()
        if let played = lines.first(where: { $0.item.latest > 0 }) { picks.append(played) }
        if let next = alerts.keys.min(by: { a,b in
            let x = alerts[a] ?? .distantFuture, y = alerts[b] ?? .distantFuture
            return x == y ? a < b : x < y
        }), let row = lines.first(where: { $0.id == next }), next != picks.first?.id { picks.append(row) }
        if let challenge = lines.first(where: { line in
            guard let value = line.item.bestSheet?.progressScore, value > 0 && value < 100_000 else { return false }
            return !picks.contains { $0.id == line.id }
        }) { picks.append(challenge) }
        if picks.count < 3 {
            for line in lines where !picks.contains(where: { $0.id == line.id }) {
                picks.append(line)
                if picks.count == 3 { break }
            }
        }
        return picks
    }
}
