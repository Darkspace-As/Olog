import SwiftUI

struct HomeDashboard: View {
    let scope: String
    let context: GameContext
    let message: String
    @AppStorage private var saved: Data
    @AppStorage private var annualFilter: String
    @EnvironmentObject private var model: PlayerJournalModel
    @EnvironmentObject private var groups: GameGroupsModel
    @Environment(\.playlogLayout) private var layout
    @Environment(\.scenePhase) private var phase
    @AppStorage("playlogShowDiscover") private var showDiscover = true
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var source: HomeInput?
    @State private var result: HomeSnapshot?

    init(scope: String, context: GameContext, message: String) {
        self.scope = scope
        self.context = context
        self.message = message
        _saved = AppStorage(wrappedValue: Data(), TodayLayout.key(scope))
        _annualFilter = AppStorage(wrappedValue: "玩过", "playlog.year.status." + scope)
    }

    private var input: HomeInput {
        HomeInput(rows: context.rows, groups: groups.snapshot.groups, profiles: model.profiles, day: day, calendar: .current)
    }

    var body: some View {
        let target = input
        let modules = TodayLayout.read(saved, dashboard: layout.dashboard).visible
        Group {
            if let result, source == target {
                ForEach(modules) { module in
                    widget(module, result).modifier(PlayLogModuleRow())
                }
                if !showDiscover {
                    PlayLogRootLink {
                        Discover(entries: context.rows, base: context.base, key: context.key)
                    } label: {
                        Label("探索新游戏", systemImage: "safari")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    .modifier(PlayLogCard(inset: 12))
                    .modifier(PlayLogModuleRow())
                    .accessibilityIdentifier("today.discover")
                }
            } else { ProgressView("正在整理游玩记录") }
        }
        .task(id: target) {
            guard source != target else { return }
            let worker = Task.detached(priority: .userInitiated) { HomeSnapshot(target) }
            let next = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, target == input else { return }
            source = target
            result = next
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in day = Calendar.current.startOfDay(for: .now) }
        .onChange(of: phase) { _, value in if value == .active { day = Calendar.current.startOfDay(for: .now) } }
    }

    @ViewBuilder private func widget(_ module: TodayModule, _ data: HomeSnapshot) -> some View {
        switch module {
        case .week: HomeHero(data: data, scope: scope, message: message)
        case .resume: GameRail(title: module.title, games: data.library, context: context, empty: "游戏库暂无游戏")
        case .tools: ToolShelf(scope: scope, rows: context.rows, home: true)
        case .goal: GoalCard(seconds: data.today.seconds, scope: scope)
        case .recent: GameRail(title: module.title, games: data.recent, context: context)
        case .today: GameRail(title: module.title, games: data.today.games, context: context)
        case .month: GameRail(title: module.title, games: data.month.games, context: context, large: true)
        case .year: yearRail(data)
        case .random: GameRail(title: module.title, games: data.library, context: context, empty: "游戏库暂无游戏", random: true)
        case .close: GameRail(title: module.title, games: data.close, context: context, empty: "暂无标记为即将通关的游戏")
        case .dormant: GameRail(title: module.title, games: data.dormant, context: context, empty: "暂无超过 30 天没玩的游戏")
        case .releases: NewReleaseRail(context: context)
        case .memories: GameRail(title: module.title, games: data.memories, context: context, empty: "往年今天没有记录")
        case .timeline: GameRail(title: module.title, games: data.timeline, context: context)
        case .reports: reports(data)
        case .achievements:
            AchievementPanel(rows: context.rows, scope: context.scope, year: nil).modifier(PlayLogCard())
        default:
            VStack(alignment: .leading, spacing: 16) {
                Label(module.title, systemImage: module.icon).font(.headline)
                metrics(module, data)
            }.modifier(PlayLogCard())
        }
    }

    @ViewBuilder private func metrics(_ module: TodayModule, _ data: HomeSnapshot) -> some View {
        switch module {
        case .metrics:
            StatGrid(metrics: [("累计时长", shortTime(data.total)), ("玩过", "\(data.played) 款"), ("今年玩过", "\(data.year.games.count) 款")])
        case .heatmap:
            ActivityHeatmap(days: data.days)
        case .streak:
            StatGrid(metrics: [("连续至今天", "\(data.streak) 天"), ("历史最长", "\(data.best) 天"), ("本月活跃", "\(data.monthActive) 天")])
        case .hours:
            Text("本月 · 按实际游玩时间").font(.caption).foregroundStyle(.secondary)
            PlayBars(values: data.month.hours)
        case .monthly:
            StatGrid(metrics: [("时长", shortTime(data.month.seconds)), ("场次", "\(data.month.sessions) 场"), ("游戏", "\(data.month.games.count) 款")])
            if let first = data.month.ranking.first {
                Label(first.title + " · " + shortTime(first.seconds), systemImage: "crown.fill").font(.subheadline)
            }
        case .genres:
            GenreBars(ranking: data.year.ranking)
        case .milestones:
            ForEach([("累计小时", data.total / 3600), ("玩过游戏", data.played), ("最长连续天数", data.best)], id: \.0) { title, count in
                let target = [1, 3, 7, 10, 30, 50, 100, 365, 500, 1000].first { $0 > count } ?? (count / 1000 + 1) * 1000
                LabeledContent(title, value: "\(count) / \(target)").font(.subheadline)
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

    private func shortcut<Destination: View>(_ title: String, _ symbol: String, @ViewBuilder destination: @escaping @MainActor () -> Destination) -> some View {
        PlayLogRootLink(destination: destination) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Color.accentColor)
                Text(title).font(.caption.bold()).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, minHeight: 64).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func reports(_ data: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PlayLogRootLink {
                    PlayReport(rows: context.rows, identityRows: context.rows)
                } label: {
                    Label("游玩统计", systemImage: "chart.bar.fill").font(.subheadline.bold()).modifier(PlayLogCard())
                }.buttonStyle(.plain)
                PlayLogRootLink {
                    AnnualPlayReport(rows: context.rows, identityRows: context.rows, scope: context.scope)
                } label: {
                    Label("年度游戏报告", systemImage: "calendar").font(.subheadline.bold())
                        .foregroundStyle(layout.heroInk).modifier(PlayLogCard(hero: true))
                }.buttonStyle(.plain).accessibilityIdentifier("today.annual")
            }
            HStack(spacing: 4) {
                shortcut("今天玩什么", "dice") {
                    HomeGameList(title: "今天玩什么", games: data.waiting, context: context)
                }
                shortcut("那年今日", "clock.arrow.circlepath") {
                    HomeGameList(title: "那年今日", games: data.memories, context: context)
                }
                shortcut("月度回顾", "calendar") {
                    MonthlyRecapPage(rows: context.rows, links: groups.snapshot.groups)
                }
            }.modifier(PlayLogCard(inset: 8))
        }
    }
}

struct GenreBars: View {
    @EnvironmentObject private var model: PlayerJournalModel
    let ranking: [ReportRanking]
    var body: some View {
        let values = PlayBreakdown.genres(ranking, metadata: model.metadata, catalogue: model.catalogueGenres)
        if values.isEmpty { Text("暂无已获取的类型资料").font(.subheadline).foregroundStyle(.secondary) }
        else {
            PlayBars(values: values, time: false)
            Text("按有类型资料的游戏统计，一款游戏可属于多个类型。").font(.caption).foregroundStyle(.secondary)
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

    init(rows: [Session], profiles: [PersonalProfile], snapshots: [CachedAchievement],
         year: Int?, calendar: Calendar = .current) {
        func matches(_ time: Int) -> Bool {
            guard time > 0 else { return false }
            guard let year else { return true }
            return calendar.component(.year, from: Date(timeIntervalSince1970: Double(time))) == year
        }
        let live = rows.filter { $0.deleted != true }
        let available = Set(live.map { PersonalIdentity($0) })
        notes = live.filter { $0.countsAsPlay && matches($0.end) && !($0.achievement ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.end > $1.end }
        challenges = profiles.filter { available.contains($0.identity) }.flatMap(\.challenges).compactMap(\.doneAt).filter(matches).count
        let dated = snapshots.flatMap { game in
            game.recent.filter { matches($0.time) }.map { ($0.time, game.title + " · " + $0.name) }
        }.sorted { $0.0 > $1.0 }
        unlocks = dated.count
        highlights = dated.prefix(3).map { $0.1 }
        games = snapshots.filter { game in
            game.total > 0 && (year == nil || game.recent.contains { matches($0.time) })
        }.sorted { $0.unlocked > $1.unlocked }
        totals = AchievementTotals(games.map { ($0.unlocked, $0.total) })
    }
}

struct AchievementPanel: View {
    let rows: [Session]
    let scope: ActivityScope
    let year: Int?
    @EnvironmentObject private var model: PlayerJournalModel
    @State private var snapshots = [CachedAchievement]()
    @State private var loaded: ActivityScope?
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        let value = AchievementSummary(rows: rows, profiles: model.profiles,
                                       snapshots: loaded == scope ? snapshots : [], year: year)
        VStack(alignment: .leading, spacing: 14) {
            Label(year == nil ? "游玩成就" : "年度成就", systemImage: "trophy.fill").font(.headline)
            StatGrid(metrics: [("手记", "\(value.notes.count) 条"), ("完成挑战", "\(value.challenges) 项"),
                               ("已知解锁", scope.base == nil || failed || loaded != scope ? "—" : "\(value.unlocks) 个")])
            if !value.games.isEmpty {
                Divider()
                Text(year == nil ? "Steam · 当前进度" : "当年有解锁记录的游戏 · 当前进度").font(.subheadline.bold())
                StatGrid(metrics: [("已解锁", "\(value.totals.unlocked)"), ("成就总数", "\(value.totals.total)"), ("全成就", "\(value.totals.perfect) 份")])
                ForEach(value.games.prefix(4)) { item in
                    LabeledContent(item.title, value: "\(item.unlocked) / \(item.total)").font(.caption)
                    ProgressView(value: Double(item.unlocked), total: Double(item.total))
                }
            }
            ForEach(Array(value.highlights.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "checkmark.seal.fill").font(.subheadline)
            }
            ForEach(value.notes.prefix(3)) { note in
                Label(note.title + " · " + (note.achievement ?? ""), systemImage: "pencil").font(.subheadline)
            }
            if failed { Button("成就读取失败 · 重试") { retry += 1 }.buttonStyle(.borderless) }
            else if scope.base != nil {
                Text("仅统计已同步且有解锁时间的近期 Steam 成就，按账号分别计数。").font(.caption).foregroundStyle(.secondary)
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
