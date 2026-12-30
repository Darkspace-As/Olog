import SwiftUI

enum ComputerTool: String, CaseIterable {
    case medals = "成就", alerts = "提醒", stats = "统计", library = "档案"
    var icon: String {
        switch self {
        case .medals: return "trophy.fill"
        case .alerts: return "bell.fill"
        case .stats: return "chart.pie.fill"
        case .library: return "archivebox.fill"
        }
    }
    var color: Color {
        switch self {
        case .medals: return .orange
        case .alerts: return .pink
        case .stats: return .accentColor
        case .library: return .purple
        }
    }
}

private enum ComputerResource: String, CaseIterable {
    case media = "影像", saves = "存档", notes = "手记"
    func includes(_ game: ComputerGame) -> Bool {
        switch self {
        case .media: return game.media > 0
        case .saves: return game.saves > 0
        case .notes: return true
        }
    }
    func subtitle(_ game: ComputerGame) -> String {
        switch self {
        case .media: return "\(game.media) 项"
        case .saves: return "\(game.saves) 版"
        case .notes: return ""
        }
    }
}

private struct ComputerResourcePage: View {
    let item: ComputerGame
    let resource: ComputerResource
    var body: some View {
        if resource == .notes {
            ComputerNoteEditor(device: item.device, game: item.game)
        } else {
            List {
                AgentGameResources(archive: item.archive, game: item.game, focus: resource.rawValue)
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: item.game.title))
        }
    }
}

private struct ComputerMedals: View {
    let item: ComputerGame
    var body: some View {
        if item.medals == 1, let sheet = item.bestSheet {
            AgentMedalPage(sheet: sheet, title: "本地成就")
        } else {
            List {
                AgentMedalLinks(sheets: item.archive.medals(for: item.game.id))
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: item.game.title))
        }
    }
}

private struct ComputerRating: View {
    let item: ComputerGame
    @EnvironmentObject private var personal: ComputerPersonal
    @State private var error = false

    private func save(_ value: Int?) {
        do { try personal.rate(item.id, value: value) } catch { self.error = true }
    }

    var body: some View {
        let score = personal.ratings[item.id]
        Menu {
            ForEach((1...10).reversed(), id: \.self) { n in
                Button { save(n) } label: {
                    if n == score { Label("\(n) 分", systemImage: "checkmark") }
                    else { Text("\(n) 分") }
                }
            }
            if score != nil { Button("清除评分") { save(nil) } }
        } label: {
            LabeledContent {
                Text(score.map { "\($0) / 10" } ?? "未评分").monospacedDigit()
            } label: {
                Label("我的评分", systemImage: "star.fill").foregroundStyle(.orange)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("computer.rating")
            .alert("无法保存评分", isPresented: $error) {
                Button("重新读取") { Task { await personal.loadRatings() } }
                Button("取消", role: .cancel) {}
            }
    }
}

private struct ComputerReminder: View {
    let item: ComputerGame
    @EnvironmentObject private var personal: ComputerPersonal
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3600)
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        Form {
            Section(item.game.title) {
                DatePicker("提醒时间", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.red) }
            }
            if personal.date(item) != nil {
                Button("取消提醒", role: .destructive) { personal.cancel(item); dismiss() }
                    .disabled(busy)
            }
        }.modifier(PlayLogPageChrome(title: "游玩提醒"))
            .onAppear { if let previous = personal.date(item), previous > Date() { date = previous } }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await personal.schedule(item, at: date); dismiss() }
                            catch { message = error.localizedDescription }
                        }
                    }.disabled(busy)
                }
            }
    }
}

struct ComputerRecordRow: View {
    let item: ComputerGame
    let detail: String
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing: 12) {
            ComputerArt(item: item).frame(width: 84, height: 48).clipShape(.rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.game.title).font(PlayLogUI.itemTitle).lineLimit(size.isAccessibilitySize ? nil : 2)
                Text([item.deviceName, detail].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

struct ComputerToolPage: View {
    let tool: ComputerTool
    let info: ComputerOverview
    @EnvironmentObject private var personal: ComputerPersonal
    @State private var resource = ComputerResource.media
    @State private var query = ""
    @State private var refresh = false
    @State private var result = ""
    @State private var perfectOnly = false
    @Environment(\.scenePhase) private var phase
    @State private var span = ComputerPeriod()
    @State private var refreshed: ComputerOverview?

    private var matching: [ComputerGame] {
        info.lines.compactMap { row in
            let game = row.item
            guard query.isEmpty || game.game.title.localizedStandardContains(query) else { return nil }
            switch tool {
            case .medals: return game.medals > 0 && (!perfectOnly || game.perfect) ? game : nil
            case .library: return resource.includes(game) ? game : nil
            case .alerts, .stats: return game
            }
        }
    }

    private func alertRow(_ game: ComputerGame) -> some View {
        let date = personal.date(game)
        return NavigationLink {
            ComputerReminder(item: game)
        } label: {
            ComputerRecordRow(item: game, detail: date?.formatted(date: .abbreviated, time: .shortened) ?? "设置提醒")
        }
    }

    @ViewBuilder private var entries: some View {
        let rows = matching
        if tool == .library {
            Picker("游戏档案", selection: $resource) {
                ForEach(ComputerResource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
        }
        if tool == .medals {
            Picker("成就分类", selection: $perfectOnly) {
                Text("全部成就").tag(false)
                Text("完美通关").tag(true)
            }.pickerStyle(.segmented)
        }
        if rows.isEmpty {
            GameStateView(query.isEmpty ? "暂无" + (tool == .library ? resource.rawValue : tool.rawValue) : "没有匹配的游戏",
                          systemImage: tool.icon)
        } else if tool == .alerts {
            let dated = rows.map { ($0, personal.date($0)) }
            let scheduled = dated.filter { $0.1 != nil }.sorted {
                ($0.1 ?? .distantFuture) < ($1.1 ?? .distantFuture)
            }.map { $0.0 }
            if !scheduled.isEmpty {
                Section("待提醒") { ForEach(scheduled) { game in alertRow(game) } }
            }
            let available = dated.filter { $0.1 == nil }.map { $0.0 }
            if !available.isEmpty {
                Section("选择游戏") { ForEach(available) { game in alertRow(game) } }
            }
        } else {
            ForEach(rows) { game in
                if tool == .library {
                    NavigationLink {
                        ComputerResourcePage(item: game, resource: resource)
                    } label: {
                        ComputerRecordRow(item: game, detail: resource.subtitle(game))
                    }
                } else {
                    NavigationLink {
                        ComputerMedals(item: game)
                    } label: {
                        ComputerRecordRow(item: game, detail: game.bestSheet?.summary ?? "未知")
                    }
                }
            }
        }
    }

    @ViewBuilder private var stats: some View {
        let info = refreshed ?? self.info
        let value = info.estimate(personal.quotes)
        let games = info.lines.map(\.item)
        Section("游玩") {
            LabeledContent(info.measured < games.count ? "已知总时长" : "总时长", value: computerHours(info.played))
            LabeledContent(info.recentMeasured < games.count ? "已知两周时长" : "两周时长", value: computerHours(info.recent))
            LabeledContent("完美通关", value: "\(info.perfect) / \(games.count)")
            LabeledContent("存档版本", value: games.reduce(0) { $0 + $1.saves }.formatted())
            LabeledContent("影像", value: games.reduce(0) { $0 + $1.media }.formatted())
        }
        Section("参考标价") {
            LabeledContent(value.count < info.priceCount ? "部分估值" : "游戏估值", value: computerMoney(value.cents))
            LabeledContent("已知价格", value: "\(value.count) / \(info.priceCount)")
            if games.contains(where: { $0.steamID != nil }) {
                Button {
                    refresh = true
                    result = ""
                } label: {
                    if refresh { ProgressView() } else { Label("更新 Steam 估值", systemImage: "arrow.clockwise") }
                }.disabled(refresh)
                if !result.isEmpty { Text(result).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        let ranked = info.lines.filter { ($0.recent ?? 0) > 0 }.sorted { ($0.recent ?? 0) > ($1.recent ?? 0) }
        if let highest = ranked.first?.recent {
            Section("近两周最常玩") {
                ForEach(Array(ranked.prefix(10))) { row in
                    NavigationLink {
                        ComputerDetail(item: row.item)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ComputerRecordRow(item: row.item, detail: computerHours(row.recent))
                            ProgressView(value: Double(row.recent ?? 0), total: Double(highest))
                        }
                    }
                }
            }
        }
    }

    var body: some View {
        Group {
            if tool == .stats {
                List { stats }
            } else {
                List { entries }.searchable(text: $query, prompt: "搜索游戏")
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: "本地" + tool.rawValue))
            .task(id: refresh) {
                guard refresh else { return }
                defer { refresh = false }
                do {
                    let count = try await personal.updatePrices(info.lines.map(\.item))
                    result = count > 0 ? "已更新 \(count) 款游戏" : "未取得新标价"
                } catch { result = "更新失败，保留原有估值" }
            }
            .task(id: phase) {
                if phase == .active {
                    if tool == .alerts { await personal.refreshReminders() }
                    if tool == .stats { span = ComputerPeriod() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in span = ComputerPeriod() }
            .task(id: span) {
                guard tool == .stats else { return }
                let input = info.lines, period = span
                let snapshot = await Task.detached(priority: .utility) {
                    ComputerOverview(input.map(\.item), period: period)
                }.value
                if !Task.isCancelled { refreshed = snapshot }
            }
    }
}

private struct ComputerMarkToggle: View {
    let id: String
    @AppStorage(LocalGameMarks.key) private var data = Data()
    var body: some View {
        if let marks = LocalGameMarks.decode(data) {
            Toggle(isOn: Binding(get: { marks.contains(id) }, set: { enabled in
                guard let current = LocalGameMarks.decode(data), current.contains(id) != enabled,
                      let next = LocalGameMarks.toggling(id, in: data) else { return }
                data = next
            })) { Label("假入库", systemImage: "tag") }
                .accessibilityIdentifier("computer.detail.mark")
        } else {
            Label("假入库标记读取失败", systemImage: "exclamationmark.triangle").font(.footnote)
        }
    }
}

struct ComputerDetail: View {
    let item: ComputerGame
    @EnvironmentObject private var personal: ComputerPersonal
    @State private var period = ComputerPeriod()
    @Environment(\.playlogLayout) private var layout
    @Environment(\.scenePhase) private var phase

    private var banner: some View {
        let recent = period.observed(item.observations)
        let costs = computerMoney(personal.price(item))
        return ProfileBanner(values: [("总时长", computerHours(item.totalMS)), ("两周时长", computerHours(recent)),
                                      ("参考标价", costs)]) {
            VStack(alignment: .leading, spacing: 6) {
                Label(item.deviceName, systemImage: "desktopcomputer")
                if item.latest > 0 { Text("最近游玩 · " + agentDate(item.latest)).font(.caption) }
            }.padding(.top, layout.neutralHero ? 0 : 54)
        } art: {
            ComputerArt(item: item, hero: true)
        }
    }

    @ViewBuilder private var achievements: some View {
        if let best = item.bestSheet {
            NavigationLink {
                ComputerMedals(item: item)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent {
                        Text(best.summary).monospacedDigit()
                    } label: {
                        Label(item.medals > 1 ? "最佳成就进度" : "成就", systemImage: "trophy.fill")
                    }
                    if let score = best.progressScore {
                        ProgressView(value: Double(score) / 100_000).tint(.orange)
                    }
                }
            }.accessibilityIdentifier("computer.detail.medals")
        } else {
            LabeledContent("成就", value: "暂无记录")
        }
    }

    private var actions: some View {
        Section {
            ComputerRating(item: item)
            ComputerMarkToggle(id: item.id)
            achievements
            NavigationLink {
                ComputerReminder(item: item)
            } label: {
                LabeledContent {
                    Text(personal.date(item)?.formatted(date: .abbreviated, time: .shortened) ?? "未设置")
                } label: {
                    Label("游玩提醒", systemImage: "bell.fill")
                }
            }.accessibilityIdentifier("computer.detail.alert")
            NavigationLink {
                ComputerNoteEditor(device: item.device, game: item.game)
            } label: {
                Label("本机手记", systemImage: "square.and.pencil")
            }.accessibilityIdentifier("computer.detail.note")
        }
    }

    private var history: some View {
        let sessions = item.observations.sorted { $0.start_ms > $1.start_ms }
        return Section("游玩记录") {
            NavigationLink {
                ComputerTimeline(work:GameEditionSet(id:item.id,title:item.game.title,local:[item]))
            } label:{Label("游玩时间线",systemImage:"clock.arrow.circlepath")}
                .accessibilityIdentifier("computer.detail.timeline")
            NavigationLink { AgentSessionList(sessions: sessions) } label: {
                LabeledContent("全部场次", value: String(sessions.count))
            }.disabled(sessions.isEmpty).accessibilityIdentifier("computer.detail.sessions")
            if let total = item.totalMS { LabeledContent("观测时长", value: agentTime(total)) }
            if sessions.contains(where: { $0.foreground_known_ms > 0 }) {
                LabeledContent("已知前台时长", value: agentTime(agentTotal(sessions, \.foreground_observed_ms)))
            }
        }
    }

    private var media: some View {
        let assets = item.archive.assets.values.map(\.row).filter {
            $0.game_id == item.game.id && $0.thumbnail != nil && ["screenshot","recording","artwork"].contains($0.kind)
        }.sorted { $0.created_at > $1.created_at }
        return Section("游戏档案") {
            if !assets.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(assets.prefix(6))) { asset in
                            GameArtworkLink {
                                AgentAssetPage(asset: asset, events: item.archive.media_events.values.map(\.row).filter { $0.game_id == item.game.id })
                            } label: {
                                AgentThumbnail(digest: asset.thumbnail, flexible: true)
                                    .frame(width: 128, height: 76).clipShape(.rect(cornerRadius: 10))
                                    .accessibilityLabel("查看影像 " + agentDate(asset.created_at))
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            NavigationLink {
                ComputerResourcePage(item: item, resource: .media)
            } label: {
                LabeledContent("截图与录像", value: String(item.media))
            }.disabled(item.media == 0).accessibilityIdentifier("computer.detail.media")
            NavigationLink {
                ComputerResourcePage(item: item, resource: .saves)
            } label: {
                LabeledContent("存档版本", value: String(item.saves))
            }.disabled(item.saves == 0).accessibilityIdentifier("computer.detail.saves")
        }
    }

    private var source: some View {
        let details = item.archive.steam_details.values.map(\.row).filter { $0.game_id == item.game.id }
        return Section {
            DisclosureGroup("来源资料") {
                LabeledContent("来源", value: item.game.platform)
                if let d = details.max(by: { $0.observed_at < $1.observed_at }) {
                    if !d.developers.isEmpty { LabeledContent("开发商", value: d.developers.joined(separator: "、")) }
                    if !d.genres.isEmpty { LabeledContent("类型", value: d.genres.joined(separator: "、")) }
                    if let date = d.release_date { LabeledContent("发行日期", value: date) }
                }
                AgentHistoryRows(archive: item.archive, gameID: item.game.id)
            }
        }
    }

    var body: some View {
        List {
            Section {
                banner.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("computer.detail.summary")
            }
            actions
            history
            media
            source
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: item.game.title))
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in period = ComputerPeriod() }
            .task(id: phase) {
                if phase == .active { period = ComputerPeriod(); await personal.refreshReminders() }
            }
    }
}
