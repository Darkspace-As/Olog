import SwiftUI

enum WidgetGroup: String, CaseIterable {
    case all = "全部", data = "数据", review = "回顾", tools = "工具", achievements = "成就"
}

enum TodayModule: String, CaseIterable, Identifiable, Codable {
    case week, resume, metrics, tools, reports, recent
    case goal, heatmap, today, month, year, random, close, dormant, releases
    case series, streak, hours, monthly, genres, milestones, memories, achievements, timeline
    case picks, monthlyReview, statistics
    var id: String { rawValue }
    var title: String { info.0 }
    var icon: String { info.1 }
    var group: WidgetGroup { info.2 }
    private var info: (String, String, WidgetGroup) {
        switch self {
        case .week: return ("游玩概况", "chart.bar.fill", .data)
        case .resume: return ("从游戏库开始", "rectangle.stack.fill", .tools)
        case .metrics: return ("总游玩时间", "gamecontroller.fill", .data)
        case .tools: return ("已固定的小程序", "square.grid.2x2", .tools)
        case .reports: return ("年度游戏报告", "calendar.badge.clock", .review)
        case .statistics: return ("游玩统计", "chart.xyaxis.line", .data)
        case .picks: return ("今天玩什么", "dice.fill", .review)
        case .monthlyReview: return ("月度回顾", "calendar", .review)
        case .recent: return ("最近游玩", "clock.fill", .review)
        case .goal: return ("今日目标", "target", .tools)
        case .heatmap: return ("游玩日历", "square.grid.3x3.fill", .data)
        case .today: return ("今天玩了啥", "sun.max.fill", .review)
        case .month: return ("本月游玩", "calendar", .review)
        case .year: return ("年度游戏", "gamecontroller.fill", .review)
        case .random: return ("随机推荐", "dice.fill", .tools)
        case .close: return ("即将通关", "flag.checkered", .achievements)
        case .dormant: return ("好久没玩", "moon.zzz.fill", .review)
        case .releases: return ("新游上架", "sparkles", .tools)
        case .series: return ("系列进度", "books.vertical.fill", .achievements)
        case .streak: return ("连续天数", "flame.fill", .data)
        case .hours: return ("游玩时段", "clock.fill", .data)
        case .monthly: return ("本月小结", "calendar.circle.fill", .review)
        case .genres: return ("类型分布", "chart.pie.fill", .data)
        case .milestones: return ("游玩里程碑", "medal.fill", .achievements)
        case .memories: return ("那年今日", "clock.arrow.circlepath", .review)
        case .achievements: return ("游玩成就", "trophy.fill", .achievements)
        case .timeline: return ("游玩时间轴", "point.3.connected.trianglepath.dotted", .review)
        }
    }
}

struct TodayLayout: Codable, Equatable {
    var order = TodayModule.allCases
    var hidden = Set<TodayModule>()
    var visible: [TodayModule] { order.filter { !hidden.contains($0) } }
    static let original: Set<TodayModule> = [.week, .resume, .metrics, .tools, .reports, .recent]
    static func key(_ scope: String) -> String { "playlog.today.v1." + scope }
    static func standard(dashboard: Bool) -> Self {
        let first: [TodayModule] = [.week, .goal, .resume, .metrics, .today, .heatmap, .statistics, .reports, .picks, .memories, .monthlyReview, .recent, .tools]
        var value = Self(order: first + TodayModule.allCases.filter { !first.contains($0) },
                         hidden: Set(TodayModule.allCases).subtracting(first))
        if !dashboard { value.hidden.insert(.metrics) }
        return value
    }
    static func read(_ data: Data, dashboard: Bool) -> Self {
        guard var saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.order.count == Set(saved.order).count,
              original.isSubset(of: saved.order), saved.hidden.isSubset(of: saved.order),
              !saved.visible.isEmpty else { return standard(dashboard: dashboard) }
        // Migrate the bundled shortcuts once. Never restore a deliberately hidden card.
        if !saved.order.contains(.picks), let i = saved.order.firstIndex(of: .reports) {
            let split: [TodayModule] = [.statistics, .picks, .memories, .monthlyReview]
            let missing = split.filter { !saved.order.contains($0) }
            saved.order.insert(contentsOf: missing, at: i + 1)
            if saved.hidden.contains(.reports) { saved.hidden.formUnion(missing) }
            else if saved.order.contains(.memories) { saved.hidden.remove(.memories) }
        }
        let additions = TodayModule.allCases.filter { !saved.order.contains($0) }
        saved.order += additions
        saved.hidden.formUnion(additions)
        return saved
    }
    mutating func show(_ module: TodayModule, _ enabled: Bool) {
        if enabled { hidden.remove(module) }
        else if visible.count > 1 { hidden.insert(module) }
    }
    mutating func move(_ offsets: IndexSet, to destination: Int, within subset: [TodayModule]) {
        let slots = order.indices.filter { subset.contains(order[$0]) }
        guard slots.map({ order[$0] }) == subset, (0...slots.count).contains(destination),
              offsets.allSatisfy({ slots.indices.contains($0) }) else { return }
        var updated = subset
        updated.move(fromOffsets: offsets, toOffset: destination)
        for (index, module) in zip(slots, updated) { order[index] = module }
    }
}


struct TodaySettings: View {
    @AppStorage private var saved: Data
    @Environment(\.playlogLayout) private var layout
    @State private var group = WidgetGroup.all
    @State private var onlyEnabled = false
    init(scope: String) { _saved = AppStorage(wrappedValue: Data(), TodayLayout.key(scope)) }
    private var config: TodayLayout { TodayLayout.read(saved, dashboard: layout.dashboard) }
    private func edit(_ change: (inout TodayLayout) -> Void) {
        var value = config
        change(&value)
        if let bytes = try? JSONEncoder().encode(value) { saved = bytes }
    }

    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(WidgetGroup.allCases, id: \.self) { item in
                    Button {
                        group = item
                    } label: {
                        Text(item.rawValue).font(.subheadline.bold())
                            .foregroundStyle(group == item ? Color.white : Color.primary)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(group == item ? Color.accentColor : Color.secondary.opacity(0.1), in:RoundedRectangle(cornerRadius:6))
                    }.buttonStyle(.plain).accessibilityAddTraits(group == item ? .isSelected : [])
                }
            }.padding(.horizontal, PlayLogUI.pageMargin).padding(.vertical, 6)
        }
    }

    var body: some View {
        let value = config
        let items = (onlyEnabled ? value.visible : value.order).filter { group == .all || $0.group == group }
        VStack(spacing: 0) {
            categories
            List {
                Section {
                    ForEach(items) { module in
                        Toggle(isOn: Binding(get: { !value.hidden.contains(module) },
                                             set: { on in edit { $0.show(module, on) } })) {
                            Label(module.title, systemImage: module.icon)
                        }.disabled(value.visible == [module])
                            .accessibilityIdentifier("today." + module.rawValue)
                    }.onMove { offsets, to in edit { $0.move(offsets, to: to, within: items) } }
                    if items.isEmpty { Text("此分类没有已开启的组件").foregroundStyle(.secondary) }
                } header: { Text("已开启 \(value.visible.count) 项") }
                Button("恢复默认布局") { saved = Data(); onlyEnabled = false; group = .all }
            }.environment(\.editMode, .constant(.active)).modifier(PlayLogListChrome())
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title: "首页组件"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { onlyEnabled.toggle() } label: {
                    Label(onlyEnabled ? "显示全部" : "只看已开启",
                          systemImage: onlyEnabled ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }.accessibilityIdentifier("today.onlyEnabled")
            }
        }
    }
}


enum RecentPlayPreview {
    static let limit=3
    static func events(_ rows:[Session])->[Session] {
        rows.filter(\.countsAsPlay).sorted {
            $0.end==$1.end ? $0.id<$1.id:$0.end>$1.end
        }
    }
}

// A journal event has a real interval; imported cumulative playtime never
// becomes a fabricated session. Day boundaries are half-open and calendar-aware.
struct DayActivitySnapshot {
    let plays, imports, achievementNotes: [Session]
    static func seconds(_ row:Session,on day:Date,calendar:Calendar = .current)->Int {
        guard row.countsAsPlay, let interval=calendar.dateInterval(of:.day,for:day) else {return 0}
        return max(0,min(row.end,Int(interval.end.timeIntervalSince1970))-max(row.start,Int(interval.start.timeIntervalSince1970)))
    }
    init(rows:[Session],day:Date,calendar:Calendar = .current) {
        let start=calendar.startOfDay(for:day)
        let end=calendar.date(byAdding:.day,value:1,to:start) ?? start
        let lower=start.timeIntervalSince1970,upper=end.timeIntervalSince1970
        let live=rows.filter{$0.deleted != true}
        plays=live.filter{$0.countsAsPlay && Double($0.start)<upper && Double($0.end)>lower}
            .sorted{$0.start == $1.start ? $0.id<$1.id : $0.start>$1.start}
        imports=live.filter{$0.kind=="library" && $0.start>0 && $0.start==$0.end && Double($0.start)>=lower && Double($0.start)<upper}
            .sorted{$0.start == $1.start ? $0.id<$1.id : $0.start>$1.start}
        achievementNotes=live.filter{$0.kind != "library" && $0.end>0 && Double($0.end)>=lower && Double($0.end)<upper && !($0.achievement ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
            .sorted{$0.end == $1.end ? $0.id<$1.id : $0.end>$1.end}
    }
}

struct DayActivityRows: View {
    let rows:[Session]
    enum Kind:Equatable { case play, imported, note }
    let kind:Kind
    var onDay:Date?=nil
    var body: some View {
        ForEach(rows) { row in
            HStack(alignment:.center,spacing:PlayLogUI.small) {
                GameCover(title:row.title,source:row.cover ?? "",steam:row.platform=="Steam" ? Int(row.appId ?? ""):nil,resolution:.thumbnail)
                    .frame(width:76,height:43).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                VStack(alignment:.leading,spacing:4) {
                    Text(kind == .note ? (row.achievement ?? "") : row.title).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text([kind == .note ? row.title:nil,row.platform,row.account].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · "))
                        .font(.caption).foregroundStyle(.secondary)
                    switch kind {
                    case .play:
                        Text(row.date.formatted(date:.abbreviated,time:.shortened)+" – "+Date(timeIntervalSince1970:Double(row.end)).formatted(date:.abbreviated,time:.shortened))
                        if let onDay {
                            let seconds=DayActivitySnapshot.seconds(row,on:onDay)
                            if seconds<row.end-row.start {
                                Text("当天 "+shortTime(seconds)+" · 全程 "+shortTime(row.end-row.start)).fontWeight(.medium)
                            } else {Text(duration([row])).fontWeight(.medium)}
                        } else {Text(duration([row])).fontWeight(.medium)}
                    case .imported: Text("入库 · "+row.date.formatted(date:.omitted,time:.shortened))
                    case .note: Text("记录场次结束 · "+Date(timeIntervalSince1970:Double(row.end)).formatted(date:.abbreviated,time:.shortened))
                    }
                }.font(.caption).foregroundStyle(.secondary)
                Spacer(minLength:0)
            }.padding(.vertical,4)
        }
    }
}

struct DayActivityPage: View {
    let snapshot:DayActivitySnapshot
    let day:Date
    @EnvironmentObject private var model:PlayerJournalModel
    @State private var achievements:[CachedAchievement] = []
    @State private var failed=false
    @State private var loading=true
    private var unlocked:[CachedAchievement] {
        achievements.filter{game in game.recent.contains{event in event.time>0 && Calendar.current.isDate(Date(timeIntervalSince1970:Double(event.time)),inSameDayAs:day)}}
    }
    var body:some View {
        List {
            Section { Text(day.formatted(date:.complete,time:.omitted)).font(.headline) }
            Section("游玩 · \(snapshot.plays.count)") {
                if snapshot.plays.isEmpty {Text("暂无已记录场次").foregroundStyle(.secondary)}
                DayActivityRows(rows:snapshot.plays,kind:.play,onDay:day)
            }
            Section("入库 · \(snapshot.imports.count)") {
                if snapshot.imports.isEmpty {Text("暂无已知入库日期").foregroundStyle(.secondary)}
                DayActivityRows(rows:snapshot.imports,kind:.imported)
            }
            Section("手动记录的成就") {
                if snapshot.achievementNotes.isEmpty {Text("暂无手动记录").foregroundStyle(.secondary)}
                DayActivityRows(rows:snapshot.achievementNotes,kind:.note)
            }
            Section("已同步的近期 Steam 解锁") {
                if loading {ProgressView()}
                else if failed {Button("读取失败 · 重试"){Task{await load()}}}
                else if unlocked.isEmpty {Text("此日暂无已获取的解锁时间").foregroundStyle(.secondary)}
                ForEach(unlocked) {game in
                    ForEach(game.recent.filter{$0.time>0 && Calendar.current.isDate(Date(timeIntervalSince1970:Double($0.time)),inSameDayAs:day)}) {item in
                        CachedAchievementRow(item:item,subtitle:game.title+" · Steam "+String(game.uid.suffix(6)))
                    }
                }
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"当天活动"))
            .task {await load()}.refreshable {await load()}
    }
    @MainActor private func load() async {
        loading=true;defer{loading=false}
        do { achievements=try await model.achievementCenter();failed=false }
        catch {if !Task.isCancelled {failed=true}}
    }
}
