import SwiftUI

func computerHours(_ ms: Int64?) -> String { ProfileMetric.time(ms) }

func computerMoney(_ cents: Int?) -> String {
    guard let cents else { return "—" }
    return "¥" + (Double(cents)/100).formatted(.number.precision(.fractionLength(0...2)))
}

struct ComputerArt: View {
    let item: ComputerGame
    var hero = false
    @EnvironmentObject private var personal: ComputerPersonal
    var body: some View {
        Group {
            if let thumb = item.thumbnail {
                AgentThumbnail(digest: thumb, flexible: true, fallback: item.game.title)
            } else if let product = item.product, let source = personal.covers[product] {
                GameCover(title: item.game.title, source: source.cover ?? "", steam: item.steamID,
                          shape: hero ? .hero : .wide, resolution: hero ? .hero : .thumbnail, placeholderTitle: false)
            } else {
                GamePrint(title: item.game.title, showTitle: false)
            }
        }.clipped().accessibilityHidden(true)
    }
}

struct ProfileBanner<Heading: View, Art: View>: View {
    let values: [(String,String)]
    @ViewBuilder let heading: () -> Heading
    @ViewBuilder let art: () -> Art
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogPalette) private var palette
    @Environment(\.playlogLayout) private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading().font(PlayLogUI.itemTitle)
            ShelfMetricStrip(values: values)
        }.padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: PlayLogUI.bannerHeight, alignment: .leading)
            .foregroundStyle(layout.heroInk)
            .background {
                Rectangle().fill(layout.heroSurface(palette))
                if !layout.neutralHero {
                    art().opacity(0.65)
                    LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.52)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing)
                }
            }.clipShape(.rect(cornerRadius: layout.radius))
    }
}

struct ComputerCollection: View {
    let snapshot: ComputerSnapshot
    @Bindable var state: ShelfWorkspace
    @State private var overview: ComputerOverview?
    @State private var presented: Scope?
    @State private var alertIndex = [String:Date]()
    @State private var featured = [ComputerLine]()
    @State private var lastAlerts: [String:Date]?
    @State private var period = ComputerPeriod()
    @State private var lines = [ComputerLine]()
    @State private var applied: Request?
    @EnvironmentObject private var personal: ComputerPersonal
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage(LocalGameMarks.key) private var localLabels = Data()
    @State private var markFailed = false
    @State private var marks: Set<String>? = []
    @AppStorage("playlog.shelf.computer.mode") private var mode = "list"

    private struct Scope: Equatable {
        let revision: UUID
        let device: String
        let period: ComputerPeriod
    }
    private struct Request: Equatable {
        let scope: Scope
        let filter: ComputerFilter
        let ratings: [String:Int]
        let facet: DesktopFacet
        let alerts: [String:Date]
        let marks: Data
    }
    private var devices: [String] { Array(Set(snapshot.games.map(\.device))).sorted() }
    private var filter: ComputerFilter { state.computer }
    private var device: String { state.device }
    private var selection: Binding<String> {
        Binding(get: { filter.tab.rawValue }, set: { value in
            guard let tab = ComputerTab(rawValue: value) else { return }
            state.computer.tab = tab
            if tab == .rated { state.computer.sort = .rating; state.computer.reverse = false }
            else if filter.sort == .rating { state.computer.sort = .total; state.computer.reverse = false }
        })
    }
    private var order: Binding<String> {
        Binding(get: { filter.sort.rawValue + (filter.reverse ? "↑" : "") }, set: { value in
            guard let sort = ComputerSort(rawValue: ProfileMetric.key(value)) else { return }
            state.computer.sort = sort
            state.computer.reverse = value.hasSuffix("↑")
        })
    }
    private func devicePicker(_ ids: [String]) -> some View {
        Menu {
            Picker("设备", selection: $state.device) {
                Text("全部电脑").tag("")
                ForEach(ids, id: \.self) { id in Text("电脑 " + String(id.prefix(8))).tag(id) }
            }
        } label: {
            Label(device.isEmpty ? "全部电脑" : String(device.prefix(8)), systemImage: "arrow.left.arrow.right")
                .font(.caption.bold()).frame(minHeight: 44)
                .fixedSize(horizontal: false, vertical: true)
        }.buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("选择设备")
            .accessibilityValue(device.isEmpty ? "全部电脑" : device)
            .accessibilityIdentifier("computer.device")
    }
    private func banner(_ info: ComputerOverview, devices: [String]) -> some View {
        let value = info.estimate(personal.quotes)
        let label = value.count > 0 && value.count < info.priceCount ? "部分估值" : "参考估值"
        let time = info.measured > 0 && info.measured < info.lines.count ? "已知时长" : "总时长"
        let stacked = size >= .xxLarge
        let arrangement = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return ProfileBanner(values: [(label, computerMoney(value.cents)), (time, computerHours(info.played)),
                                      ("游戏数量", info.lines.count.formatted())]) {
            arrangement {
                Label("本地游戏", systemImage: "desktopcomputer")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("computer.heading")
                if devices.count > 1 {
                    if !stacked { Spacer() }
                    devicePicker(devices)
                }
            }
        } art: {
            if let game = info.lines.first?.item { ComputerArt(item: game, hero: true) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("computer.summary")
    }

    private var highlights: some View {
        let picks = featured
        return ShelfHighlights(count: picks.count) {
            ForEach(picks) { line in
                let game = line.item
                let reminder = alertIndex[game.id]
                PlayLogRootLink(coverZoom: true) {
                    ComputerDetail(item: game)
                } label: {
                    if let reminder {
                        ShelfHighlight(title: game.game.title, symbol: "bell.fill",
                                       value: reminder.formatted(.dateTime.month(.defaultDigits).day().hour().minute())) {
                            ComputerArt(item: game)
                        }
                    } else {
                        let sheet = game.bestSheet
                        let timeFirst = game.latest > 0 && game.id == picks.first?.id
                        let symbol = timeFirst ? "clock" : (sheet == nil ? "desktopcomputer" : "trophy.fill")
                        let value = timeFirst ? "两周 " + computerHours(line.recent) : (sheet?.summary ?? game.deviceName)
                        ShelfHighlight(title: game.game.title, symbol: symbol, value: value) { ComputerArt(item: game) }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("computer.card." + game.id)
            }
        }
    }

    private func actions(_ info: ComputerOverview) -> some View {
        let count = size.isAccessibilitySize ? 1 : (size >= .xxLarge ? 2 : 4)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: count), spacing: 3) {
            ForEach(ComputerTool.allCases, id: \.self) { tool in
                PlayLogRootLink {
                    ComputerToolPage(tool: tool, info: info)
                } label: {
                    PlayerShortcut(title: tool.rawValue, symbol: tool.icon, tint: tool.color)
                }.accessibilityIdentifier("computer.tool." + tool.rawValue)
            }
        }.buttonStyle(.plain)
            .background(Color.secondary.opacity(0.095), in: .rect(cornerRadius: PlayLogUI.controlRadius))
    }
    private var controls: some View {
        VStack(spacing: 2) {
            ShelfTabs(title: "我的本地游戏", labels: ComputerTab.allCases.map(\.rawValue), selection: selection)
            ShelfControls(query: $state.computer.query, order: order, prefix: "computer",
                          ratings: filter.tab == .rated, filtered: state.facet != .all,
                          filterValue: state.facet.rawValue) {
                Picker("本地档案", selection: $state.facet) {
                    ForEach(DesktopFacet.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                }.pickerStyle(.inline)
            }
        }
    }

    private var empty: some View {
        let searching = !filter.query.isEmpty || state.facet != .all
        let title = filter.tab == .owned ? "暂无本地游戏" : (filter.tab == .rated ? "暂无评分" : "暂无全成就游戏")
        return Group {
            if searching {
                GameStateView("没有匹配的游戏", systemImage: "magnifyingglass", action: "清除搜索与筛选") {
                    state.computer.query = ""; state.facet = .all
                }
            } else if filter.tab == .rated, let error = personal.ratingsError {
                GameStateView(error) { Task { await personal.loadRatings() } }
            } else { GameStateView(title, systemImage: "tray") }
        }
    }

    private func mark(_ game: ComputerGame) {
        guard let value = LocalGameMarks.toggling(game.id, in: localLabels) else { markFailed = true; return }
        localLabels = value
    }
    private func row(_ line: ComputerLine, showDevice: Bool, marked: Bool) -> some View {
        let game = line.item, sheet = game.bestSheet
        let award = ShelfAwards(earned: sheet?.earned, total: sheet?.total, complete: sheet?.complete == true)
        let source = showDevice ? game.deviceName : ""
        let status = marked ? "假入库" : (game.product == nil ? "本地记录" : "")
        let action = marked ? "取消假入库标记" : "标为假入库"
        return PlayLogRootLink(coverZoom: true) {
            ComputerDetail(item: game)
        } label: {
            ShelfReadingRow(mode: mode, title: game.game.title, order: order.wrappedValue,
                            total: game.totalMS, recent: line.recent, awards: award, source: source,
                            rating: personal.ratings[game.id], rated: filter.tab == .rated, status: status) {
                ComputerArt(item: game)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("computer.game." + line.id)
            .contextMenu {
                Button { mark(game) } label: { Label(action, systemImage: marked ? "tag.slash" : "tag") }
            }.accessibilityAction(named: Text(action)) { mark(game) }
    }

    private func update(_ request: Request) async {
        let scope = request.scope
        if presented != scope || lastAlerts != request.alerts {
            let source = snapshot.games
            let worker = Task.detached(priority: .userInitiated) {
                let items = scope.device.isEmpty ? source : source.filter { $0.device == scope.device }
                let info = ComputerOverview(items, period: scope.period)
                var dates = [String:Date]()
                if !request.alerts.isEmpty {
                    let now = Date()
                    for item in items {
                        if Task.isCancelled { break }
                        if let at = request.alerts[ComputerPersonal.reminderID(item.id)], at > now { dates[item.id] = at }
                    }
                }
                return (info, dates, info.spotlights(dates))
            }
            let value = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            overview = value.0; alertIndex = value.1; featured = value.2
            presented = scope; lastAlerts = request.alerts
        }
        guard let info = overview else { return }
        if !request.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        let alerts = Set(alertIndex.filter { $0.value > .now }.keys)
        let worker = Task.detached(priority: .userInitiated) {
            let labels = LocalGameMarks.decode(request.marks)
            let source = request.facet == .all ? info.lines : info.lines.filter {
                request.facet.includes($0.item, reminders: alerts, marked: labels ?? [])
            }
            return (request.filter.results(source, ratings: request.ratings),labels)
        }
        let sorted = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        lines = sorted.0; marks = sorted.1
        applied = request
    }

    var body: some View {
        let ids = devices
        let scope = Scope(revision: snapshot.revision, device: device, period: period)
        let request = Request(scope: scope, filter: filter, ratings: personal.ratings, facet: state.facet, alerts: personal.reminders, marks: localLabels)
        ScrollView {
            VStack(alignment: .leading, spacing: PlayLogUI.tight) {
                if let warning = snapshot.warning {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.footnote)
                }
                if let info = overview, presented == scope {
                    banner(info, devices: ids)
                    if !featured.isEmpty { highlights }
                    actions(info)
                    controls
                    if marks == nil { Text("假入库标记读取失败").font(.footnote) }
                    if applied != request { GameLoadingLine("正在整理游戏库") }
                    else if lines.isEmpty { empty }
                    else {
                        ShelfGrid(mode: mode) {
                            ForEach(lines) { line in row(line, showDevice: ids.count > 1 && device.isEmpty, marked: marks?.contains(line.id) == true) }
                        }
                    }
                } else { GameLoadingLine("正在整理游戏库") }
            }.padding(.horizontal, PlayLogUI.pageMargin).padding(.vertical, 8)
        }.scrollDismissesKeyboard(.interactively)
            .modifier(ShelfScroll(anchor: state.pcScroll, ready: applied == request,
                                  reset: [device,filter.query,filter.tab.rawValue,state.facet.rawValue,mode]))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ShelfLayoutMenu(selection: $mode, prefix: "computer") }
            }
            .onChange(of: ids, initial: true) { _, next in if !device.isEmpty && !next.contains(device) { state.device = "" } }
            .onChange(of: snapshot.revision) { _,_ in period = ComputerPeriod() }
            .onChange(of: phase) { _, value in if value == .active { period = ComputerPeriod() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in period = ComputerPeriod() }
            .alert("无法更新假入库标记，已保留原数据", isPresented: $markFailed) { Button("好", role: .cancel) {} }
            .task(id: request) { await update(request) }
            .task(id: alertIndex.values.min()) {
                guard let next = alertIndex.values.min() else { return }
                while next > Date() {
                    do { try await Task.sleep(for: .seconds(min(86_400, max(0.1, next.timeIntervalSinceNow)))) }
                    catch { return }
                }
                if !Task.isCancelled { period = ComputerPeriod() }
            }
    }
}
