import Foundation

struct HomeGame: Identifiable {
    let row: Session
    let subtitle: String
    var id: String { row.id }
}

struct PlayBreakdown: Identifiable {
    let title: String
    let value: Int
    var id: String { title }

    static func selectedIndex(_ angle:Int?, in parts:[Self]) -> Int? {
        guard let angle,angle>=0 else { return nil }
        var end=0
        for (index,item) in parts.enumerated() where item.value>0 {
            end += item.value
            if angle < end { return index }
        }
        return nil
    }

    static func sorted(_ values: [String: Int]) -> [Self] {
        values.map { Self(title: $0.key, value: $0.value) }.sorted {
            $0.value == $1.value ? $0.title < $1.title : $0.value > $1.value
        }
    }

    // Split the union at real local hour boundaries, including daylight saving changes.
    static func times(_ rows: [Session], calendar: Calendar, hourly:Bool=false) -> [Self] {
        let step=hourly ? 1:4
        var values = [Int](repeating: 0, count: 24/step)
        var boundary = 0
        for row in rows.filter(\.countsAsPlay).sorted(by: { $0.start < $1.start }) {
            var t = max(row.start, boundary)
            boundary = max(boundary, row.end)
            while t < row.end {
                let date = Date(timeIntervalSince1970: Double(t))
                guard let hour = calendar.dateInterval(of: .hour, for: date), !Task.isCancelled else { break }
                let next = min(row.end, Int(hour.end.timeIntervalSince1970))
                guard next > t else { break }
                values[calendar.component(.hour, from: date) / step] += next - t
                t = next
            }
        }
        return values.enumerated().map { index,seconds in
            let title=hourly ? String(format:"%02d:00",index):String(format:"%02d–%02d",index*step,index*step+step)
            return Self(title:title,value:seconds)
        }
    }

    static func genres(_ ranking: [ReportRanking], metadata: [PersonalIdentity: GameMetadata], catalogue: [PersonalIdentity: [String]]) -> [Self] {
        var counts = [String: Int]()
        for rank in ranking {
            let labels = Set(rank.rows.flatMap { metadata[PersonalIdentity($0)]?.genres ?? catalogue[PersonalIdentity($0)] ?? [] })
            for label in labels where !label.isEmpty { counts[label, default: 0] += 1 }
        }
        return sorted(counts)
    }
}

/// Platform totals have no date. Keep them as a separate source on the
/// lifetime card, never in the calendar, day counts or session totals.
struct LibraryPlaytime {
    let seconds, played: Int
    let parts: [PlayBreakdown]

    static func hasPlatformTime(_ rows:[Session]) -> Bool {
        rows.contains { row in
            row.kind=="library" && row.deleted != true && row.libraryProductKey != nil && (1...100_000_000).contains(row.minutes ?? 0)
        }
    }

    init(_ rows: [Session], identity: GameIdentity) {
        var best = [String:Session]()
        for row in rows where row.deleted != true && row.kind == "library" {
            guard row.libraryProductKey != nil, let minutes = row.minutes,
                  (1...100_000_000).contains(minutes) else { continue }
            let key = identity.key(row)
            // An overlapping platform copy or second snapshot isn't a new play.
            if minutes > (best[key]?.minutes ?? 0) { best[key] = row }
        }
        played = best.count
        var values: [(key:String, name:String, time:Int)] = []
        values.reserveCapacity(best.count)
        for (key,row) in best {
            values.append((key,identity.title([row]),(row.minutes ?? 0)*60))
        }
        values.sort { a,b in a.time == b.time ? a.key < b.key : a.time > b.time }
        seconds = values.reduce(0) { $0 + $1.time }
        var slices = values.prefix(5).map { PlayBreakdown(title:$0.name, value:$0.time) }
        if values.count > 5 {
            slices.append(PlayBreakdown(title:"其他", value:values.dropFirst(5).reduce(0) { $0 + $1.time }))
        }
        parts = slices
    }
}

struct HomePeriod {
    let seconds: Int
    let sessions: Int
    let ranking: [ReportRanking]
    let games: [HomeGame]
    let hours: [PlayBreakdown]

    init(_ rows: [Session], interval: DateInterval, identity: GameIdentity, calendar: Calendar, split: Bool = false) {
        let a = Int(interval.start.timeIntervalSince1970), b = Int(interval.end.timeIntervalSince1970)
        let clipped = rows.compactMap { item -> Session? in
            guard item.countsAsPlay, item.start < b, item.end > a else { return nil }
            var row = item
            row.start = max(row.start, a)
            row.end = min(row.end, b)
            return row
        }
        seconds = playedSeconds(clipped)
        sessions = clipped.count
        ranking = ReportRanking.make(identity.groups(clipped), identity: identity)
        games = ranking.compactMap { rank in
            guard let first = rank.rows.first else { return nil }
            return HomeGame(row: first, subtitle: shortTime(rank.seconds) + " · \(rank.rows.count) 场")
        }
        hours = split ? PlayBreakdown.times(clipped, calendar: calendar) : []
    }
}

struct YearStatus {
    let finished, dropped: [HomeGame]

    init(plays: [Session], catalogue: [RecordingChoice], profiles: [PersonalProfile],
         identity: GameIdentity, start: Int, end: Int) {
        let saved = Dictionary(profiles.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        var dates = [PersonalIdentity: Int](), latest = [PersonalIdentity: (Int, String)]()
        var active = Set<PersonalIdentity>()
        for row in plays where row.countsAsPlay {
            let key = PersonalIdentity(row)
            if row.start < end && row.end > start { active.insert(key) }
            guard let status = row.status, !status.isEmpty else { continue }
            if row.end > (latest[key]?.0 ?? 0) { latest[key] = (row.end, status) }
            if status == "通关", row.end >= start, row.end < end { dates[key] = max(dates[key] ?? 0, row.end) }
        }
        var cleared = [HomeGame](), quit = [HomeGame]()
        var completeKeys = Set<String>(), quitKeys = Set<String>()
        for choice in catalogue {
            let row = choice.game, key = PersonalIdentity(row), group = identity.key(row)
            let profile = saved[key]
            let recorded = profile?.completionDates.last { $0 >= start && $0 < end }
            let stamp = max(dates[key] ?? 0, recorded ?? 0)
            if stamp > 0, completeKeys.insert(group).inserted {
                let date = Date(timeIntervalSince1970: Double(stamp))
                cleared.append(HomeGame(row: row, subtitle: date.formatted(.dateTime.month().day()) + " · 通关"))
            }
            let chosen = profile?.status ?? "未设置"
            let status = chosen == "未设置" ? (latest[key]?.1 ?? "未设置") : chosen
            if active.contains(key), status == "放弃", quitKeys.insert(group).inserted {
                quit.append(HomeGame(row: row, subtitle: row.platform + " · 已弃坑"))
            }
        }
        finished = cleared
        dropped = quit
    }
}

struct HomeInput: Equatable {
    let rows: [Session]
    let groups: [GameGroup]
    let profiles: [PersonalProfile]
    let day: Date
    let calendar: Calendar
}

struct SeriesProgress: Identifiable {
    let id: String
    let complete: Int
    let games: [HomeGame]
}

struct HomeSnapshot {
    let today, week, month, year: HomePeriod
    let priorWeekSeconds:Int
    let lifetimeHours:[PlayBreakdown]
    let libraryPlaytime:LibraryPlaytime?
    let days: [PlayDay]
    let recentDays:[Date:[HomeGame]]
    let library, recent, dormant, close, finished, dropped, memories, waiting: [HomeGame]
    let series: [SeriesProgress]
    let total, played, streak, best, monthActive: Int
    let timeline: [HomeGame]

    init(_ input: HomeInput) {
        let cal = input.calendar, day = cal.startOfDay(for: input.day)
        let end = cal.date(byAdding: .day, value: 1, to: day) ?? day
        let live = input.rows.filter { $0.deleted != true }
        let id = GameIdentity(live, links: input.groups)
        let catalogue = RecordingChoice.catalog(live)
        let art = Dictionary(catalogue.compactMap { choice -> (RecordingChoice.Key, String)? in
            guard let url = choice.game.cover, !url.isEmpty else { return nil }
            return (choice.id, url)
        }, uniquingKeysWith: { first, _ in first })
        let plays = RecentPlayPreview.events(live).map { item -> Session in
            var row = item
            if let cover = art[.init(game: PersonalIdentity(item), account: item.account ?? "")] { row.cover = cover }
            return row
        }
        func period(_ component: Calendar.Component, split: Bool = false) -> HomePeriod {
            let start = cal.dateInterval(of: component, for: day)?.start ?? day
            return HomePeriod(plays, interval: DateInterval(start: start, end: end), identity: id, calendar: cal, split: split)
        }
        today = period(.day, split: true)
        week = period(.weekOfYear)
        month = period(.month, split: true)
        year = period(.year)
        total = playedSeconds(plays)
        lifetimeHours = PlayBreakdown.times(plays,calendar:cal)
        let imported = LibraryPlaytime(live,identity:id)
        libraryPlaytime = imported.seconds>0 ? imported : nil
        played = Set(plays.map { id.key($0) }).count
        let first = plays.map(\.start).min().map { cal.startOfDay(for: Date(timeIntervalSince1970: Double($0))) } ?? day
        let count = max(91, (cal.dateComponents([.day], from: first, to: day).day ?? 0) + 1)
        let history = daily(plays, count: count, ending: day, calendar: cal)
        days = Array(history.suffix(91))
        let weekDays=history.suffix(7)
        let since=Int((weekDays.first?.id ?? day).timeIntervalSince1970)
        let recentPlays=plays.filter{$0.end>since}
        var byDay=[Date:[HomeGame]]()
        for date in weekDays {
            guard let span=cal.dateInterval(of:.day,for:date.id) else {continue}
            byDay[date.id]=date.seconds>0 ? HomePeriod(recentPlays,interval:span,identity:id,calendar:cal).games:[]
        }
        recentDays=byDay
        let weekStart=cal.dateInterval(of:.weekOfYear,for:day)?.start ?? day
        let a=cal.date(byAdding:.day,value:-7,to:weekStart) ?? weekStart
        let b=cal.date(byAdding:.day,value:-7,to:end) ?? end
        priorWeekSeconds=history.suffix(14).filter{$0.id>=a && $0.id<b}.reduce(0){$0+$1.seconds}
        monthActive = history.suffix(cal.component(.day, from: day)).filter { $0.seconds > 0 }.count
        var run = 0, high = 0
        for d in history {
            run = d.seconds == 0 ? 0 : run + 1
            high = max(high, run)
        }
        streak = run
        best = high
        let cutoff = cal.date(byAdding: .day, value: -30, to: day) ?? day
        let start = cal.dateInterval(of: .year, for: day)?.start ?? day
        let lower = Int(start.timeIntervalSince1970), upper = Int(end.timeIntervalSince1970)
        let profiles = Dictionary(input.profiles.map { ($0.identity, $0) }, uniquingKeysWith: { a, _ in a })
        let statusFilter = YearStatus(plays: plays, catalogue: catalogue, profiles: input.profiles,
                                      identity: id, start: lower, end: upper)
        var near = [HomeGame]()
        var idle = [HomeGame](), shelf = [HomeGame](), collections = [String: [HomeGame]]()
        var seen = Set<String>()
        let last = Dictionary(plays.map { (id.key($0), $0.end) }, uniquingKeysWith: max)
        for item in catalogue {
            let row = item.game
            let profile = profiles[PersonalIdentity(row)]
            let status = profile?.status ?? "未设置"
            let platform = [row.platform, row.account ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            let game = HomeGame(row: row, subtitle: platform)
            shelf.append(game)
            let key = id.key(row)
            if seen.insert(key).inserted, let t = last[key], Double(t) < cutoff.timeIntervalSince1970 {
                let date = Date(timeIntervalSince1970: Double(t))
                idle.append(HomeGame(row: row, subtitle: "上次游玩 · " + date.formatted(date: .abbreviated, time: .omitted)))
            }
            guard let profile else { continue }
            if profile.collections.contains("即将通关"), status != "通关", status != "放弃" { near.append(game) }
            for tag in profile.collections where tag.hasPrefix("系列·") && tag.count > 3 {
                collections[String(tag.dropFirst(3)), default: []].append(HomeGame(row: row, subtitle: status))
            }
        }
        func distinct(_ list: [HomeGame]) -> [HomeGame] {
            var keys = Set<String>()
            return list.filter { keys.insert(id.key($0.row)).inserted }
        }
        series = collections.keys.sorted().map { name in
            let members = collections[name] ?? []
            let cleared = distinct(members.filter { $0.subtitle == "通关" })
            return SeriesProgress(id: name, complete: cleared.count, games: distinct(cleared + members))
        }
        library = shelf
        close = distinct(near)
        dormant = idle
        finished = statusFilter.finished
        dropped = statusFilter.dropped
        waiting = NextPlay.picks(live, profiles: input.profiles, identity: id).compactMap { pick in
            pick.versions.first.map { HomeGame(row: $0, subtitle: pick.reason) }
        }
        recent = plays.map { HomeGame(row: $0, subtitle: $0.date.formatted(.dateTime.month().day().hour().minute()) + " · " + shortTime($0.end - $0.start)) }
        var past = [HomeGame]()
        let target = cal.dateComponents([.month, .day], from: day)
        for hit in history.reversed() where hit.seconds > 0 && hit.id < start {
            guard cal.dateComponents([.month, .day], from: hit.id) == target,
                  let interval = cal.dateInterval(of: .day, for: hit.id) else { continue }
            let items = HomePeriod(plays, interval: interval, identity: id, calendar: cal).games
            past += items.map { HomeGame(row: $0.row, subtitle: String(cal.component(.year, from: hit.id)) + " · " + $0.subtitle) }
        }
        memories = past
        var firstSeen = Set<String>()
        timeline = Array(plays.sorted { $0.start < $1.start }.compactMap { row -> HomeGame? in
            guard firstSeen.insert(id.key(row)).inserted else { return nil }
            return HomeGame(row: row, subtitle: "首次记录 · " + row.date.formatted(date: .abbreviated, time: .omitted))
        }.reversed())
    }
}

/// Stable per-version session IDs. Personal spending never comes from a store quote.
struct GamePurchases:Codable,Equatable {
    static let limit=99_999_999
    var amounts=[String:Int]()
    // Optional for migration from the original amount-only ledger.
    enum Access:String,Codable,CaseIterable {
        case purchased="个人购买", claimed="免费领取", shared="家庭共享"
    }
    var access:[String:Access]?=nil
    func source(_ id:String)->String {
        if let type=access?[id] {return type.rawValue}
        guard let cents=amounts[id] else {return "平台库"}
        return cents>0 ? "已记实付":"零元记录"
    }
    mutating func record(_ id:String,amount:Int?,kind:Access?) {
        amounts[id]=amount
        var labels=access ?? [:]
        labels[id]=kind
        access=labels.isEmpty ? nil:labels
    }
    static func cents(_ raw:String)->Int? {
        let amount=raw.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")
        let pieces=amount.split(separator:".",omittingEmptySubsequences:false)
        guard pieces.count==1 || pieces.count==2,
              pieces.allSatisfy({!$0.isEmpty && $0.utf8.allSatisfy{(48...57).contains($0)}}),
              let whole=Int(pieces[0]),whole<=limit/100 else {return nil}
        if pieces.count==1 {return whole*100}
        guard pieces[1].count<=2,let part=Int(pieces[1]) else {return nil}
        return whole*100+(pieces[1].count==1 ? 10:1)*part
    }
    var valid:Bool {
        guard amounts.count<=100_000, amounts.allSatisfy({!$0.key.isEmpty && (0...Self.limit).contains($0.value)}) else {return false}
        let labels=access ?? [:]
        return labels.count<=100_000 && labels.allSatisfy{ id,value in
            !id.isEmpty && (value == .purchased ? (amounts[id] ?? 1)>0:amounts[id]==nil)
        }
    }
}

struct GameAssets {
    let copies:[Session]
    let played,waiting,unknown,duplicates,shortPlays,favorites,unfinished:[HomeGame]
    let paidCount,paidCents,timedCount:Int
    let hourlyCNY:Double?
    let spending:[PlayBreakdown]
    var games:Int {played.count+waiting.count+unknown.count}

    init(rows:[Session],links:[GameGroup],profiles:[PersonalProfile],catalogue:CatalogueVersionIndex,purchases:GamePurchases) {
        let live=rows.filter{$0.deleted != true}
        let identity=GameIdentity(live,links:links)
        var seen=Set<[String]>()
        let library=live.filter { row in
            guard row.kind=="library" else {return false}
            if let record=catalogue.record(row),!AccountLibraryOverview.included(record) {return false}
            return seen.insert(row.libraryProductKey ?? ["row",row.id]).inserted
        }.sorted { a,b in
            let order=a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id<b.id:order == .orderedAscending
        }
        copies=library
        let plays=identity.groups(live.filter(\.countsAsPlay))
        let metadata=Dictionary(profiles.map{($0.identity,$0)},uniquingKeysWith:{a,_ in a})
        let items=identity.groups(library)
        var started=[HomeGame](),backlog=[HomeGame](),missing=[HomeGame](),multi=[HomeGame]()
        var brief=[HomeGame](),stars=[HomeGame](),active=[HomeGame]()
        var covered=0,amount=0,hours=0
        var expenses=[String:Int]()
        for row in library {
            guard let cents=purchases.amounts[row.id],(0...GamePurchases.limit).contains(cents) else {continue}
            expenses[row.platform,default:0]+=cents
            if let minutes=row.minutes,(1...100_000_000).contains(minutes) {
                covered+=1;amount+=cents;hours+=minutes
            }
        }
        paidCount=library.filter{purchases.amounts[$0.id] != nil}.count
        paidCents=expenses.values.reduce(0,+)
        timedCount=covered
        hourlyCNY=hours>0 ? Double(amount)*0.6/Double(hours):nil
        spending=PlayBreakdown.sorted(expenses)
        var processed=Set<String>()
        for row in library {
            let key=identity.key(row)
            guard processed.insert(key).inserted,let versions=items[key] else {continue}
            let names=Set(versions.map(\.platform)).sorted().joined(separator:" · ")
            let linked=versions.compactMap{metadata[PersonalIdentity($0)]}
            let recorded=playedSeconds(plays[key] ?? [])
            let known=versions.compactMap(\.minutes).filter{(0...100_000_000).contains($0)}
            let seconds=max(recorded,(known.max() ?? 0)*60)
            let entry=HomeGame(row:row,subtitle:names)
            let terminal=linked.contains{$0.status=="放弃" || $0.status=="通关" || !$0.completionDates.isEmpty}
            if versions.count>1 {
                multi.append(contentsOf:versions.map{HomeGame(row:$0,subtitle:$0.platform+" · "+($0.account ?? "本机"))})
            }
            if linked.contains(where:\.favorite) {stars.append(entry)}
            if !terminal && linked.contains(where:{$0.status=="在玩" || $0.collections.contains("即将通关")}) {active.append(entry)}
            if seconds>0 || linked.contains(where:{$0.status=="在玩" || $0.status=="通关" || !$0.completionDates.isEmpty}) {
                started.append(entry)
                if seconds>0 && seconds<3600 && !terminal && known.count==versions.count {
                    brief.append(HomeGame(row:row,subtitle:names+" · "+shortTime(seconds)))
                }
            } else if known.count==versions.count && !terminal {
                backlog.append(entry)
            } else {missing.append(entry)}
        }
        played=started;waiting=backlog;unknown=missing;duplicates=multi
        shortPlays=brief;favorites=stars;unfinished=active
    }
}
