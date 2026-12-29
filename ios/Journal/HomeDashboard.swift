import SwiftUI
import Charts

struct HomeDashboard: View {
    let scope: String
    let context: GameContext
    let message: String
    let open: @MainActor (PlayLogRootRoute) -> Void
    @AppStorage private var saved: Data
    @AppStorage private var annualFilter: String
    @EnvironmentObject private var model: PlayerJournalModel
    @EnvironmentObject private var groups: GameGroupsModel
    @Environment(\.playlogLayout) private var layout
    @Environment(\.scenePhase) private var phase
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var selectedDay:Date?
    @State private var source: HomeInput?
    @State private var result: HomeSnapshot?

    init(scope: String, context: GameContext, message: String, open: @escaping @MainActor (PlayLogRootRoute) -> Void) {
        self.open = open
        self.scope = scope
        self.context = context
        self.message = message
        _saved = AppStorage(wrappedValue: Data(), TodayLayout.key(scope))
        _annualFilter = AppStorage(wrappedValue: "玩过", "playlog.year.status." + scope)
    }

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var platformRecent=[HomeGame]()
    private func recent(_ data:HomeSnapshot)->[HomeGame] {
        if let selectedDay {return data.recentDays[selectedDay] ?? []}
        return data.recent.isEmpty ? platformRecent:data.recent
    }
    @MainActor private func loadPlatformRecent(_ target:HomeInput) async {
        guard scope=="local" else {platformRecent=[];return}
        let found=await Task.detached(priority:.utility) {
            let players=(try? AccountLedger(scope:"local").read().accounts) ?? []
            var recent=[String:[String:Int]]()
            for player in players {
                let account=player.site.rawValue+"\u{0}"+player.alias
                for item in player.library {
                    guard let minutes=item.fortnight,minutes>0 else {continue}
                    recent[account,default:[:]][item.appId]=minutes
                }
            }
            return target.rows.compactMap {row -> (Session,Int)? in
                let account=row.platform+"\u{0}"+(row.account ?? "")
                guard row.kind=="library",row.deleted != true,let id=row.appId,let value=recent[account]?[id] else {return nil}
                return (row,value)
            }.sorted{$0.1>$1.1}.map{HomeGame(row:$0.0,subtitle:"近两周 · "+shortTime($0.1*60))}
        }.value
        if !Task.isCancelled {platformRecent=found}
    }
    private var input: HomeInput {
        HomeInput(rows: context.rows, groups: groups.snapshot.groups, profiles: model.profiles, day: day, calendar: .current)
    }

    var body: some View {
        let target = input
        Group {
            if let result, source == target {
                let modules=TodayLayout.home(saved,dashboard:layout.dashboard,platformTime:result.libraryPlaytime != nil,
                                             hasPlays:result.total>0,
                                             achievements:!saved.isEmpty || result.libraryPlaytime != nil || TodayLayout.suggestAchievements(scope:scope,rows:target.rows,profiles:target.profiles))
                ForEach(HomeBlock.arrange(modules.visible)) { group in
                    block(group, result).environment(\.gameWidgetSize,modules.size(group.first))
                }
            } else { GameLoadingSurface(title:"正在整理游玩记录") }
        }
        .task(id: target) {
            guard source != target else { return }
            let worker = Task.detached(priority: .userInitiated) { HomeSnapshot(target) }
            let next = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, target == input else { return }
            source = target
            result = next
            if next.recent.isEmpty {await loadPlatformRecent(target)}
        }
        .onChange(of:day){_,_ in selectedDay=nil}
        .onChange(of:saved){_,_ in selectedDay=nil}
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in day = Calendar.current.startOfDay(for: .now) }
        .onChange(of: phase) { _, value in if value == .active { day = Calendar.current.startOfDay(for: .now) } }
    }

    @ViewBuilder private func block(_ group:HomeBlock, _ data:HomeSnapshot) -> some View {
        if group.review || group.first == .statistics || group.first == .picks {
            let tiles=group.review && group.members.count>1 && textSize < .xxLarge
            let line=tiles ? AnyLayout(HStackLayout(spacing:4)):AnyLayout(VStackLayout(alignment:.leading,spacing:0))
            line {
                ForEach(group.members) { module in
                    if !tiles && module != group.first {Divider().padding(.leading,48)}
                    report(module,data).environment(\.compactReview,tiles)
                }
            }.modifier(PlayLogCard(inset:4))
        } else if group.members.contains(.picks) {
            let posters=group.first == .resume
            GameRail(title:posters ? group.first.title:recentTitle,games:posters ? data.library : recent(data),context:context,
                     empty:posters ? "游戏库暂无游戏":noPlays,poster:posters,open:open,picks:posters || selectedDay==nil ? data.waiting:nil)
        } else if group.members.contains(.statistics) {
            let showReport: @MainActor () -> Void = {
                open(PlayLogRootRoute {PlayReport(rows:context.rows,identityRows:context.rows)})
            }
            if group.first == .week {
                HomeHero(data:data,scope:scope,message:message,focus:$selectedDay,showReport:showReport)
            } else {
                LifetimeSummary(data:data,showReport:showReport)
            }
        } else {
            widget(group.first,data)
        }
    }

    private var recentTitle:String {
        selectedDay.map{$0.formatted(.dateTime.month().day())+" · 继续游玩"} ?? TodayModule.recent.title
    }
    private var noPlays:String {selectedDay==nil ? "暂无游玩记录":"当天暂无游玩记录"}

    @ViewBuilder private func widget(_ module: TodayModule, _ data: HomeSnapshot) -> some View {
        switch module {
        case .week: HomeHero(data:data,scope:scope,message:message,focus:$selectedDay)
        case .resume: GameRail(title: module.title, games: data.library, context: context, empty: "游戏库暂无游戏", poster: true,open:open)
        case .tools: ToolShelf(scope: scope, rows: context.rows, home: true)
        case .goal: GoalCard(seconds: data.today.seconds, scope: scope)
        case .recent: GameRail(title:recentTitle,games:recent(data),context:context,empty:noPlays)
        case .today: GameRail(title: module.title, games: data.today.games, context: context)
        case .month: GameRail(title: module.title, games: data.month.games, context: context, large: true)
        case .year: yearRail(data)
        case .random: GameRail(title: module.title, games: data.library, context: context, empty: "游戏库暂无游戏", random: true)
        case .close: GameRail(title: module.title, games: data.close, context: context, empty: "暂无标记为即将通关的游戏")
        case .dormant: GameRail(title: module.title, games: data.dormant, context: context, empty: "暂无超过 30 天没玩的游戏")
        case .releases: NewReleaseRail(context: context)
        case .picks, .memories, .monthlyReview, .reports, .statistics: report(module, data)
        case .metrics: LifetimeSummary(data: data)
        case .timeline: GameRail(title: module.title, games: data.timeline, context: context)
        case .achievements:
            AchievementPanel(rows: context.rows, scope: context.scope, year: nil,focus:selectedDay).modifier(PlayLogCard())
        default:
            VStack(alignment: .leading, spacing: 16) {
                Label(module.title, systemImage: module.icon).font(PlayLogUI.sectionTitle)
                metrics(module, data)
            }.modifier(PlayLogCard())
        }
    }

    @ViewBuilder private func metrics(_ module: TodayModule, _ data: HomeSnapshot) -> some View {
        switch module {
        case .heatmap:
            ActivityHeatmap(days: data.days)
        case .streak:
            StatGrid(metrics: [("连续至今天", "\(data.streak) 天"), ("历史最长", "\(data.best) 天"), ("本月活跃", "\(data.monthActive) 天")])
        case .hours:
            Text("本月 · 按实际游玩时间").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            PlayBars(values: data.month.hours)
        case .monthly:
            StatGrid(metrics: [("时长", shortTime(data.month.seconds)), ("场次", "\(data.month.sessions) 场"), ("游戏", "\(data.month.games.count) 款")])
            if let first = data.month.ranking.first {
                Label(first.title + " · " + shortTime(first.seconds), systemImage: "crown.fill").font(PlayLogUI.bodyFont)
            }
        case .genres:
            GenreBars(ranking: data.year.ranking)
        case .milestones:
            ForEach([("累计小时", data.total / 3600), ("玩过游戏", data.played), ("最长连续天数", data.best)], id: \.0) { title, count in
                let target = [1, 3, 7, 10, 30, 50, 100, 365, 500, 1000].first { $0 > count } ?? (count / 1000 + 1) * 1000
                LabeledContent(title, value: "\(count) / \(target)").font(PlayLogUI.bodyFont)
                ProgressView(value: Double(count), total: Double(target))
            }
        case .series:
            if data.series.isEmpty { Text("暂无已标记系列").foregroundStyle(.secondary) }
            ForEach(data.series) { series in
                PlayLogRootLink {
                    HomeGameList(title: series.id, games: series.games, context: context)
                } label: {
                    VStack(spacing: 6) {
                        LabeledContent(series.id, value: "\(series.complete) / \(series.games.count) 通关")
                        ProgressView(value: Double(series.complete), total: Double(max(1, series.games.count)))
                    }
                }.buttonStyle(.plain)
            }
        default: EmptyView()
        }
    }

    private func yearRail(_ data: HomeSnapshot) -> some View {
        let games = annualFilter == "通关" ? data.finished : annualFilter == "弃坑" ? data.dropped : data.year.games
        return VStack(alignment: .leading, spacing: 10) {
            Picker("今年的游戏", selection: $annualFilter) {
                ForEach(["玩过", "通关", "弃坑"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            GameRail(title: annualFilter == "弃坑" ? "今年玩过 · 已弃坑" : "今年" + annualFilter,
                     games: games, context: context, empty: "没有符合条件的游戏", large: true)
        }
    }

    @ViewBuilder private func report(_ module: TodayModule, _ data: HomeSnapshot) -> some View {
        switch module {
        case .reports:
            shortcut(module, "\(data.year.games.count) 款  ·  \(shortTime(data.year.seconds))", .indigo, "today.annual") {
                AnnualPlayReport(rows: context.rows, identityRows: context.rows, scope: context.scope)
            }
        case .statistics:
            shortcut(module, "本周  \(shortTime(data.week.seconds))", .blue, "today.statistics") {
                PlayReport(rows: context.rows, identityRows: context.rows)
            }
        case .picks:
            shortcut(module, data.waiting.isEmpty ? "暂无待玩游戏" : "待玩 \(data.waiting.count) 款", .orange, "today.picks") {
                HomeGameList(title: module.title, games: data.waiting, context: context)
            }
        case .memories:
            shortcut(module, data.memories.first?.row.title ?? "往年今天没有记录", .teal, "today.memories") {
                HomeGameList(title: module.title, games: data.memories, context: context)
            }
        case .monthlyReview:
            shortcut(module, "本月 \(data.monthActive) 天  ·  \(shortTime(data.month.seconds))", .purple, "today.monthlyReview") {
                MonthlyRecapPage(rows: context.rows, links: groups.snapshot.groups)
            }
        default: EmptyView()
        }
    }

    private func shortcut<Destination: View>(_ module: TodayModule, _ subtitle: String, _ tint: Color, _ identifier: String,
                                             @ViewBuilder destination: @escaping @MainActor () -> Destination) -> some View {
        Button { open(PlayLogRootRoute(destination: destination)) } label: {
            ReviewShortcut(module:module,subtitle:subtitle,tint:tint)
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }
}

private struct ReviewOrientation:EnvironmentKey {static let defaultValue=false}
private extension EnvironmentValues {
    var compactReview:Bool {
        get {self[ReviewOrientation.self]}
        set {self[ReviewOrientation.self]=newValue}
    }
}
private struct ReviewShortcut:View {
    let module:TodayModule
    let subtitle:String
    let tint:Color
    @Environment(\.compactReview) private var compact
    @Environment(\.gameWidgetSize) private var density
    var body:some View {
        let line=compact ? AnyLayout(VStackLayout(spacing:5)):AnyLayout(HStackLayout(spacing:10))
        line {
            Image(systemName:module.icon).font(density=="大号" ? .title2:.body).foregroundStyle(tint)
            Text(module.title).font(compact ? .caption.weight(.medium):PlayLogUI.itemTitle)
                .lineLimit(compact ? 1:2).minimumScaleFactor(0.8)
            if !compact {Spacer(minLength:1)}
            if !compact || density=="大号" {
                Text(subtitle).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).lineLimit(2)
            }
            if !compact {Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)}
        }.frame(maxWidth:.infinity,minHeight:compact && density != "紧凑" ? 60:44)
            .padding(.horizontal,4).contentShape(Rectangle()).accessibilityElement(children:.combine)
            .accessibilityLabel(module.title+"，"+subtitle)
    }
}

private struct LifetimeSummary: View {
    let data:HomeSnapshot
    var showReport:(@MainActor ()->Void)?=nil
    @Environment(\.playlogAccent) private var accent
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("playlog.hero.total.chart") private var mode:HomeHero.Mode = .horizontal
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("playlog.hero.total.sessions") private var prefersSessions=false
    private var platform:Bool {data.libraryPlaytime != nil && !(prefersSessions && data.total>0)}
    private var values:[PlayBreakdown] {platform ? (data.libraryPlaytime?.parts ?? []) : data.lifetimeHours}
    private var seconds:Int {platform ? (data.libraryPlaytime?.seconds ?? 0) : data.total}
    @ViewBuilder private var sourceMenu:some View {
        if data.libraryPlaytime != nil && data.total>0 {
            Menu {
                Picker("统计范围",selection:$prefersSessions) {
                    Text("平台累计").tag(false)
                    Text("已记录场次").tag(true)
                }
            } label:{
                HStack(spacing:4) {
                    Text(platform ? "平台累计":"已记录场次")
                    Image(systemName:"chevron.up.chevron.down").font(PlayLogUI.noteFont)
                }.font(.caption.bold()).padding(.horizontal,12).frame(minHeight:44)
                    .glassEffect(.regular.interactive(),in:.capsule)
            }.buttonStyle(.plain).accessibilityIdentifier("home.total.source")
        }
    }
    private var unit:Double {platform ? 3600:60}
    private func label(_ part:PlayBreakdown,_ index:Int)->String {
        guard platform else {return part.title}
        let length=mode == .horizontal ? 12:5
        let name=part.title.count>length ? String(part.title.prefix(length))+"…":part.title
        return "\(index+1) "+name
    }
    @ViewBuilder private var emptyChart:some View {
        switch mode {
        case .pie,.ring:
            Circle().inset(by:1).fill(Color.primary.opacity(mode == .pie ? 0.12:0))
                .overlay {Circle().strokeBorder(Color.primary.opacity(0.23),lineWidth:mode == .pie ? 1:16)}
                .frame(width:110,height:110).frame(maxWidth:.infinity)
        case .horizontal:
            VStack(spacing:9) {
                ForEach(values) {part in
                    HStack {
                        Text(part.title).font(.caption.monospacedDigit())
                        Capsule().fill(Color.primary.opacity(0.13)).frame(height:6)
                    }
                }
            }
        case .vertical:
            HStack(alignment:.bottom,spacing:6) {
                ForEach(values) {part in
                    VStack(spacing:6) {
                        RoundedRectangle(cornerRadius:4).strokeBorder(Color.primary.opacity(0.2))
                            .frame(width:20,height:73)
                        Text(part.title).font(PlayLogUI.noteFont).lineLimit(1).minimumScaleFactor(0.65)
                    }.frame(maxWidth:.infinity)
                }
            }
        case .number: EmptyView()
        }
    }
    private var barColor:Color {accent}
    @Environment(\.gameWidgetSize) private var density
    @State private var selectedPart:String?
    private var chartHeight:CGFloat {
        let normal:CGFloat=mode == .horizontal ? 126:96
        return density=="大号" ? normal+56:(density=="紧凑" && !type.isAccessibilitySize ? normal-26:normal)
    }
    @ViewBuilder private var chart:some View {
        let bars=Chart {
            ForEach(Array(values.enumerated()),id:\.offset) { index,part in
                switch mode {
                case .number,.vertical,.ring,.pie:
                    BarMark(x:.value("分组",label(part,index)),y:.value("时长",Double(part.value)/unit))
                        .cornerRadius(4).foregroundStyle(barColor.gradient)
                        .accessibilityLabel(Text(part.title)).accessibilityValue(Text(shortTime(part.value)))
                case .horizontal:
                    BarMark(x:.value("时长",Double(part.value)/unit),y:.value("分组",label(part,index)))
                        .cornerRadius(4).foregroundStyle(barColor.gradient)
                        .accessibilityLabel(Text(part.title)).accessibilityValue(Text(shortTime(part.value)))
                }
            }
        }.frame(height:chartHeight).id(mode)
        if mode == .horizontal {
            bars.chartYSelection(value:$selectedPart)
        } else {
            bars.chartXSelection(value:$selectedPart)
        }
        if let selectedPart,let element=values.enumerated().first(where:{label($0.element,$0.offset)==selectedPart}) {
            LabeledContent(element.element.title,value:shortTime(element.element.value)).font(PlayLogUI.itemTitle)
        }
    }
    private var smallBars:Bool {mode == .vertical && type < .xxLarge && density != "大号" && seconds>0}
    var body:some View {
        VStack(alignment:.leading,spacing:PlayLogUI.tight) {
            HStack {
                if let showReport {
                    Button(action:showReport) {
                        HStack(spacing:5) {
                            Label("总游玩时间",systemImage:"clock.fill")
                            Image(systemName:"chevron.right").font(.caption2.bold())
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(PlayLogUI.sectionTitle).accessibilityLabel("游玩统计").accessibilityIdentifier("today.statistics")
                } else {Label("总游玩时间",systemImage:"clock.fill").font(PlayLogUI.sectionTitle)}
                Spacer()
                HomeChartMenu(mode:$mode,identifier:"home.total.chart")
            }
            let summaryLayout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout())
            summaryLayout {
                VStack(alignment:.leading,spacing:3) {
                    Text(shortTime(seconds)).gameNumber(seconds).font(PlayLogUI.largeValue)
                        .lineLimit(1).minimumScaleFactor(0.65).monospacedDigit()
                    if smallBars {sourceMenu}
                }
                if type < .xxLarge {Spacer(minLength:0)}
                if smallBars {
                    VStack(spacing:3) {chart}.frame(maxWidth:202)
                } else {sourceMenu}
            }
            if mode != .number && !smallBars {
                if seconds == 0 {
                    emptyChart.accessibilityElement(children:.ignore).accessibilityLabel(mode.rawValue+"，暂无时长")
                } else if mode == .pie || mode == .ring {
                    PlayWheel(parts:values,ring:mode == .ring)
                } else {
                    chart
                    Text(platform ? "游玩时长 · 小时":"各时段累计时长 · 分钟").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }
            }
            if platform,let library=data.libraryPlaytime {
                Text((data.total>0 ? "":"平台累计  ·  ")+"玩过 \(library.played) 款").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            } else {
                Text("玩过 \(data.played) 款  ·  今年 \(data.year.games.count) 款  ·  最长连续 \(data.best) 天")
                    .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
        }.modifier(HomeChartSurface())
         .onChange(of:platform){_,_ in selectedPart=nil}
         .onChange(of:mode){_,_ in selectedPart=nil}
         .gameSelection(mode)
         .animation(reduced ? nil:.easeInOut(duration:0.28),value:mode)
    }
}

struct GenreBars: View {
    @EnvironmentObject private var model: PlayerJournalModel
    let ranking: [ReportRanking]
    var body: some View {
        let values = PlayBreakdown.genres(ranking, metadata: model.metadata, catalogue: model.catalogueGenres)
        if values.isEmpty { Text("暂无已获取的类型资料").font(PlayLogUI.bodyFont).foregroundStyle(.secondary) }
        else {
            if values.count>=3 {GenreRadar(values:Array(values.prefix(6)),ranking:ranking)}
            PlayBars(values: values, time: false)
            Text("按有类型资料的游戏统计，一款游戏可属于多个类型。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }
    }
}

struct AchievementSummary {
    let notes: [Session]
    let challenges: Int
    let unlocks: Int
    let games: [CachedAchievement]
    let totals: AchievementTotals
    let highlights: [String]
    struct Unlock {let game:CachedAchievement; let entry:CachedAchievement.Entry}
    let latest:[Unlock]

    init(rows: [Session], profiles: [PersonalProfile], snapshots: [CachedAchievement],
         year: Int?, calendar: Calendar = .current, focus:Date?=nil) {
        func matches(_ time: Int) -> Bool {
            guard time > 0 else { return false }
            if let focus,!calendar.isDate(Date(timeIntervalSince1970:Double(time)),inSameDayAs:focus) {return false}
            guard let year else { return true }
            return calendar.component(.year, from: Date(timeIntervalSince1970: Double(time))) == year
        }
        let live = rows.filter { $0.deleted != true }
        let available = Set(live.map { PersonalIdentity($0) })
        notes = live.filter { $0.countsAsPlay && matches($0.end) && !($0.achievement ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.end > $1.end }
        challenges = profiles.filter { available.contains($0.identity) }.flatMap(\.challenges).compactMap(\.doneAt).filter(matches).count
        let dated = snapshots.flatMap { game in
            game.recent.filter { matches($0.time) }.map { Unlock(game:game,entry:$0) }
        }.sorted { $0.entry.time > $1.entry.time }
        unlocks = dated.count
        latest=Array(dated.prefix(10))
        highlights = dated.prefix(3).map { $0.game.title + " · " + $0.entry.name }
        games = snapshots.filter { game in
            game.total > 0 && ((year == nil && focus == nil) || game.recent.contains { matches($0.time) })
        }.sorted { $0.unlocked > $1.unlocked }
        totals = AchievementTotals(games.map { ($0.unlocked, $0.total) })
    }
}

struct AchievementPanel: View {
    @Environment(\.gameWidgetSize) private var density
    @Environment(\.dynamicTypeSize) private var type
    let rows: [Session]
    let scope: ActivityScope
    let year: Int?
    var focus:Date?=nil
    @EnvironmentObject private var model: PlayerJournalModel
    @State private var snapshots = [CachedAchievement]()
    @State private var loaded: ActivityScope?
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        let value = AchievementSummary(rows: rows, profiles: model.profiles,
                                       snapshots: loaded == scope ? snapshots : [], year: year,focus:focus)
        VStack(alignment: .leading, spacing: 14) {
            Label(focus.map{$0.formatted(.dateTime.month().day())+" · 成就"} ?? (year == nil ? "游玩成就" : "年度成就"), systemImage: "trophy.fill").font(PlayLogUI.sectionTitle)
            StatGrid(metrics: [("手记", "\(value.notes.count) 条"), ("完成挑战", "\(value.challenges) 项"),
                               ("已知解锁", scope.base == nil || failed || loaded != scope ? "—" : "\(value.unlocks) 个")])
            if scope.base==nil {
                LocalSteamUnlocks(rows:rows,year:year,focus:focus)
            }
            if year == nil && !value.latest.isEmpty {
                Text("最近解锁").font(PlayLogUI.itemTitle)
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:16) {
                        ForEach(Array(value.latest.enumerated()),id:\.offset) { _, hit in
                            if let appID=Int(hit.game.appId) {
                            NavigationLink {
                                AchievementDetails(row:AchievementItem(id:0,name:hit.entry.name,description:"",icon:hit.entry.icon,
                                    percent:hit.entry.rarity,unlocked:true,stamp:hit.entry.time),appID:appID,version:nil)
                            } label:{
                            HStack(spacing:9) {
                                let url=Int(hit.game.appId).flatMap{StoreSearch.achievementIcon(hit.entry.icon,appID:$0)}
                                PublicArtwork(url:url,resolution:.thumbnail) {
                                    Image(systemName:"trophy.fill").foregroundStyle(.orange)
                                }.frame(width:48,height:48).clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
                                VStack(alignment:.leading,spacing:3) {
                                    Text(hit.entry.name).font(PlayLogUI.itemTitle)
                                    Text(hit.game.title).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                    Text(Date(timeIntervalSince1970:Double(hit.entry.time)),format:.dateTime.month().day().hour().minute())
                                        .font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                                }.lineLimit(1)
                            }.frame(maxWidth:type.isAccessibilitySize ? 305:224,alignment:.leading)
                                .accessibilityElement(children:.combine)
                            }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            if !value.games.isEmpty && density != "紧凑" {
                Divider()
                Text(year == nil ? "Steam · 当前进度" : "当年有解锁记录的游戏 · 当前进度").font(PlayLogUI.itemTitle)
                StatGrid(metrics: [("已解锁", "\(value.totals.unlocked)"), ("成就总数", "\(value.totals.total)"), ("全成就", "\(value.totals.perfect) 份")])
                ForEach(value.games.prefix(density=="大号" ? 8:4)) { item in
                    LabeledContent(item.title, value: "\(item.unlocked) / \(item.total)").font(PlayLogUI.secondaryFont)
                    ProgressView(value: Double(item.unlocked), total: Double(item.total))
                }
            }
            ForEach(Array((year == nil ? []:value.highlights).enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "checkmark.seal.fill").font(PlayLogUI.bodyFont)
            }
            ForEach(value.notes.prefix(density=="紧凑" ? 1:(density=="大号" ? 6:3))) { note in
                Label(note.title + " · " + (note.achievement ?? ""), systemImage: "pencil").font(PlayLogUI.bodyFont)
            }
            if failed {GameStateView("成就读取失败"){retry+=1}}
            else if scope.base != nil {
                Text("仅统计已同步且有解锁时间的近期 Steam 成就，按账号分别计数。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
        }
        .task(id: Request(scope: scope, attempt: retry)) { await load() }
    }
    private struct Request: Equatable { let scope: ActivityScope; let attempt: Int }
    @MainActor private func load() async {
        failed = false
        guard scope.base != nil else { return }
        do {
            let next = try await model.achievementCenter(expected: scope)
            guard !Task.isCancelled else { return }
            snapshots = next
            loaded = scope
        } catch { if !Task.isCancelled { failed = true } }
    }
}

struct GenreRadar:View {
    let values:[PlayBreakdown],ranking:[ReportRanking]
    @EnvironmentObject private var model:PlayerJournalModel
    @Environment(\.playlogAccent) private var accent
    @State private var selected:String?
    private func point(_ index:Int,_ scale:CGFloat,_ size:CGSize)->CGPoint {
        let angle=Double(index)*2*Double.pi/Double(values.count)-Double.pi/2
        let radius=max(0,min(size.width,size.height)/2-24)*scale
        return CGPoint(x:size.width/2+radius*CGFloat(cos(angle)),y:size.height/2+radius*CGFloat(sin(angle)))
    }
    private func polygon(_ size:CGSize,_ scale:(Int)->CGFloat)->Path {
        var outline=Path()
        for index in values.indices {
            let vertex=point(index,scale(index),size)
            if index==0 {outline.move(to:vertex)} else {outline.addLine(to:vertex)}
        }
        outline.closeSubpath()
        return outline
    }
    private func matches(_ name:String)->[ReportRanking] {
        ranking.filter{ rank in
            rank.rows.contains {row in
                let key=PersonalIdentity(row)
                return (model.metadata[key]?.genres ?? model.catalogueGenres[key] ?? []).contains(name)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            GeometryReader { region in
                let size=region.size
                let maxCount=CGFloat(max(1,values.first?.value ?? 0))
                ZStack {
                    ForEach(1...4,id:\.self) {level in
                        polygon(size){_ in CGFloat(level)/4}.stroke(Color.secondary.opacity(0.22),lineWidth:1)
                    }
                    let area=polygon(size){CGFloat(values[$0].value)/maxCount}
                    area.fill(accent.opacity(0.19))
                    area.stroke(accent,style:StrokeStyle(lineWidth:2,lineJoin:.round))
                    ForEach(values.indices,id:\.self) {i in
                        let item=values[i]
                        Button {selected=selected==item.title ? nil:item.title} label:{
                            Text(item.title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                                .frame(width:76,height:44).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(selected==item.title ? accent:Color.primary)
                         .position(point(i,1.18,size))
                         .accessibilityLabel(item.title+"，\(item.value) 款")
                    }
                }
            }.frame(height:224).padding(.horizontal,PlayLogUI.pageMargin)
            if let selected,values.contains(where:{$0.title==selected}) {
                VStack(alignment:.leading,spacing:6) {
                    Text(selected+" · 相关游戏").font(PlayLogUI.itemTitle)
                    ForEach(matches(selected)) {rank in
                        LabeledContent(rank.title,value:shortTime(rank.seconds)).font(PlayLogUI.secondaryFont)
                    }
                }
            }
        }.gameSelection(selected)
    }
}

private struct LocalSteamUnlocks:View {
    let rows:[Session]
    let year:Int?
    let focus:Date?
    private struct Game:Identifiable {
        let account:BrowserProfile
        let product:Candidate
        let number:Int
        var id:String {account.id.uuidString+":"+product.id}
    }
    private struct Badge:Identifiable {
        let game:Game
        let row:AchievementItem
        var id:String {game.id+":"+String(row.id)}
    }
    @State private var games=[Game]()
    @State private var latest=[Badge]()
    private var visible:[Badge] {
        guard let focus else {return Array(latest.prefix(12))}
        return Array(latest.lazy.filter{badge in
            Calendar.current.isDate(Date(timeIntervalSince1970:Double(badge.row.chronology)),inSameDayAs:focus)
        }.prefix(12))
    }
    @State private var retrieved:Date?
    @State private var loadedRows:[Session]?
    private func target(_ game:Game)->some View {
        SteamPublicAchievementsPage(appID:game.number,title:game.product.title,account:game.account,
            duration:game.product.minutes.map{shortTime($0*60)},earned:game.product.earned,total:game.product.total)
    }
    var body:some View {
        if year==nil {
            VStack(alignment:.leading,spacing:10) {
                let displayed=visible
                if !displayed.isEmpty {
                    Text("最近成就").font(PlayLogUI.itemTitle)
                    ScrollView(.horizontal,showsIndicators:false) {
                        LazyHStack(spacing:12) {
                            ForEach(displayed) { badge in
                                PlayLogRootLink(coverZoom:true) {AchievementDetails(row:badge.row,appID:badge.game.number,version:nil)} label:{
                                    VStack(spacing:6) {
                                        AchievementIcon(row:badge.row,appID:badge.game.number,side:58)
                                        Text(badge.row.displayName).font(PlayLogUI.secondaryFont).lineLimit(1)
                                    }.frame(width:78)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                } else if focus != nil {
                    if retrieved != nil {Text("当天暂无已同步的解锁记录").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
                    else {GameLoadingLine("读取近期成就")}
                } else if !games.isEmpty {
                    Text("Steam 成就进度").font(PlayLogUI.itemTitle)
                    ScrollView(.horizontal,showsIndicators:false) {
                        LazyHStack(spacing:10) {
                            ForEach(games) {game in
                                PlayLogRootLink {target(game)} label:{
                                    VStack(alignment:.leading,spacing:5) {
                                        GameCover(title:game.product.title,source:game.product.cover,steam:game.number,resolution:.thumbnail)
                                            .frame(width:120,height:62).clipShape(.rect(cornerRadius:9))
                                        Label("\(game.product.earned ?? 0) / \(game.product.total ?? 0)",systemImage:"trophy.fill").font(.caption.bold())
                                    }.accessibilityLabel(game.product.title)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.task(id:rows){await load()}
        }
    }
    @MainActor private func load() async {
        if loadedRows==rows,let retrieved,Date.now.timeIntervalSince(retrieved)<=300 {return}
        retrieved=nil;latest=[];games=[];loadedRows=rows
        let snapshot=rows
        let list=await Task.detached(priority:.utility) {
            let players=(try? AccountLedger(scope:"local").read().accounts) ?? []
            var result=[Game]()
            for player in players where player.site == .steam {
                let ids=Set(snapshot.filter{$0.platform=="Steam" && $0.account==player.alias && $0.deleted != true}.compactMap(\.appId))
                for item in player.library where ids.contains(item.id) && (item.earned ?? 0)>0 && (item.total ?? 0)>0 {
                    if let id=Int(item.appId) {result.append(Game(account:player,product:item,number:id))}
                }
            }
            return Array(result.sorted {a,b in
                let x=a.product.fortnight ?? 0,y=b.product.fortnight ?? 0
                return x==y ? (a.product.minutes ?? 0)>(b.product.minutes ?? 0):x>y
            }.prefix(6))
        }.value
        guard !Task.isCancelled else {return}
        games=list;latest=[]
        var badges=[Badge]()
        for game in list.prefix(3) {
            guard !Task.isCancelled else {return}
            guard let owner=AchievementCatalogue.owner(game.account,appID:game.number),
                  let progress=try? await game.account.personalAchievements(game.number,owner:owner,earned:game.product.earned,total:game.product.total) else {continue}
            let unlocked=progress.filter{$0.unlocked==true && $0.chronology>0}
            guard !unlocked.isEmpty else {continue}
            let source=unlocked.contains(where:{$0.icon==nil}) ? (try? await StoreSearch.publicAchievements(game.number)):nil
            guard !Task.isCancelled else {return}
            let filled=StoreSearch.enriched(unlocked,from:source ?? [])
            badges.append(contentsOf:filled.filter{$0.icon != nil}.map{Badge(game:game,row:$0)})
            latest=badges.sorted{$0.row.chronology>$1.row.chronology}
        }
        if !Task.isCancelled {retrieved = .now}
    }
}
