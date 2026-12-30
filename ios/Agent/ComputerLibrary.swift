import SwiftUI

func computerHours(_ ms: Int64?) -> String {
    guard let ms else { return "—" }
    if ms == .max { return "超出上限" }
    if ms == 0 { return "0 分" }
    if ms < 1_000 { return "<1 秒" }
    if ms < 60_000 { return "\(ms/1_000) 秒" }
    if ms < 3_600_000 { return "\(ms/60_000) 分" }
    return String(format: "%.1f h", Double(ms)/3_600_000)
}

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
        let columns = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        VStack(alignment: .leading, spacing: 12) {
            heading().font(.subheadline.weight(.semibold))
            columns {
                ForEach(values.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(values[i].1).font(PlayLogUI.largeValue).lineLimit(size.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(0.65)
                        Text(values[i].0).font(.caption).foregroundStyle(layout.heroSecondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                }
            }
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
    @State private var device = ""
    @State private var filter = ComputerFilter()
    @State private var overview: ComputerOverview?
    @State private var presented: Scope?
    @State private var period = ComputerPeriod()
    @EnvironmentObject private var personal: ComputerPersonal
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("playlog.cards.large") private var large = false

    private struct Scope: Equatable {
        let revision: UUID
        let device: String
        let period: ComputerPeriod
    }
    private var devices: [String] { Array(Set(snapshot.games.map(\.device))).sorted() }

    private func banner(_ info: ComputerOverview, devices: [String]) -> some View {
        let value = info.estimate(personal.quotes)
        let label = value.count > 0 && value.count < info.priceCount ? "部分估值" : "游戏估值"
        let time = info.measured > 0 && info.measured < info.lines.count ? "已知时长" : "总时长"
        return ProfileBanner(values: [(label, computerMoney(value.cents)), (time, computerHours(info.played)),
                                      ("游戏数量", info.lines.count.formatted())]) {
            HStack {
                Label("本地游戏", systemImage: "desktopcomputer")
                Spacer()
                if devices.count > 1 {
                    Menu {
                        Picker("设备", selection: $device) {
                            Text("全部电脑").tag("")
                            ForEach(devices, id: \.self) { id in Text("电脑 " + String(id.prefix(8))).tag(id) }
                        }
                    } label: {
                        Label(device.isEmpty ? "全部电脑" : String(device.prefix(8)), systemImage: "arrow.left.arrow.right")
                            .font(.caption.bold()).frame(minHeight: 44)
                    }.buttonStyle(.plain).accessibilityLabel("选择设备").accessibilityIdentifier("computer.device")
                }
            }
        } art: {
            if let game = info.lines.first?.item { ComputerArt(item: game, hero: true) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("computer.summary")
    }

    private func highlights(_ info: ComputerOverview) -> some View {
        let columns = size.isAccessibilitySize ? 1 : min(info.lines.count, size >= .xxLarge ? 2 : 3)
        let games = Array(info.lines.prefix(columns))
        return HStack(spacing: 6) {
            ForEach(games) { line in
                let game = line.item
                PlayLogRootLink(coverZoom: true) {
                    ComputerDetail(item: game)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.game.title).font(.caption.bold()).lineLimit(size.isAccessibilitySize ? nil : 1)
                        if let sheet = game.bestSheet, sheet.total > 0 {
                            Label(sheet.summary, systemImage: "trophy.fill")
                        } else if let time = game.totalMS {
                            Label(computerHours(time), systemImage: "clock")
                        } else {
                            Label(game.deviceName, systemImage: "desktopcomputer")
                        }
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8).padding(8)
                        .frame(maxWidth: .infinity, minHeight: large ? 132 : 60, alignment: .bottomLeading)
                        .background {
                            ComputerArt(item: game)
                            LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.86)],
                                           startPoint: .top, endPoint: .bottom)
                        }.clipShape(.rect(cornerRadius: PlayLogUI.compactRadius))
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

    var body: some View {
        let ids = devices
        let scope = Scope(revision: snapshot.revision, device: device, period: period)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let warning = snapshot.warning {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.footnote)
                }
                if let info = overview, presented == scope {
                    banner(info, devices: ids)
                    if !info.lines.isEmpty { highlights(info) }
                    actions(info)
                    ComputerList(info: info, filter: $filter, showDevice: ids.count > 1 && device.isEmpty)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, PlayLogUI.pageMargin).padding(.vertical, 8)
        }.scrollDismissesKeyboard(.interactively)
            .onChange(of: ids) { _, next in if !next.contains(device) { device = "" } }
            .onChange(of: phase) { _, value in if value == .active { period = ComputerPeriod() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in period = ComputerPeriod() }
            .task(id: scope) {
                let source = snapshot.games, key = device, span = ComputerPeriod()
                let value = await Task.detached(priority: .userInitiated) {
                    ComputerOverview(key.isEmpty ? source : source.filter { $0.device == key }, period: span)
                }.value
                if !Task.isCancelled { overview = value; presented = scope }
            }
    }
}

private struct ComputerList: View {
    let info: ComputerOverview
    @Binding var filter: ComputerFilter
    let showDevice: Bool
    @Environment(\.dynamicTypeSize) private var size
    @EnvironmentObject private var personal: ComputerPersonal
    @FocusState private var searching: Bool
    @State private var lines = [ComputerLine]()
    @State private var peak: Int64 = 0
    @State private var applied: Request?

    private struct Request: Equatable {
        let id: UUID
        let filter: ComputerFilter
        let ratings: [String:Int]
    }

    private var tabs: some View {
        Picker("我的本地游戏", selection: $filter.tab) {
            ForEach(ComputerTab.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
        }.pickerStyle(.segmented).frame(minHeight: 44)
            .onChange(of: filter.tab) { _, tab in
                if tab == .rated { filter.sort = .rating; filter.reverse = false }
                else if filter.sort == .rating { filter.sort = .total; filter.reverse = false }
            }
    }

    private var field: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索", text: $filter.query).focused($searching)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel("搜索游戏名称").accessibilityIdentifier("computer.search")
                .submitLabel(.search)
            if !filter.query.isEmpty {
                Button { filter.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("清空搜索")
            }
        }.font(.caption).padding(.horizontal, 8).frame(minHeight: 44)
            .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: PlayLogUI.controlRadius))
    }

    private var headings: some View {
        let keys: [ComputerSort] = [.name, .total, .recent, filter.tab == .rated ? .rating : .achievement]
        let count = size.isAccessibilitySize ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: count), spacing: 0) {
            ForEach(keys, id: \.self) { key in
                let active = filter.sort == key
                let up = (key == .name) != filter.reverse
                Button { filter.select(key) } label: {
                    HStack(spacing: 2) {
                        Text(key.rawValue)
                        if active { Image(systemName: up ? "arrow.up" : "arrow.down").font(.caption2) }
                    }.font(.caption.weight(active ? .bold : .medium))
                        .lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.72)
                        .foregroundStyle(active ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("computer.sort." + key.rawValue)
                    .accessibilityValue(active ? (up ? "升序" : "降序") : "")
            }
        }
    }

    private var empty: String {
        if !filter.query.isEmpty { return "没有匹配的游戏" }
        switch filter.tab {
        case .owned: return "暂无本地游戏"
        case .rated: return personal.ratingsError ?? "暂无评分"
        case .perfect: return "暂无全成就游戏"
        }
    }

    var body: some View {
        let request = Request(id: info.id, filter: filter, ratings: personal.ratings)
        let expanded = size >= .xxLarge || searching || !filter.query.isEmpty
        let controls = expanded ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 5))
        LazyVStack(alignment: .leading, spacing: 6) {
            tabs
            controls {
                field.frame(width: expanded ? nil : 78)
                headings
            }
            if applied == request && lines.isEmpty { GameStateView(empty, systemImage: "tray") }
            ForEach(applied == request ? lines : []) { line in
                PlayLogRootLink(coverZoom: true) {
                    ComputerDetail(item: line.item)
                } label: {
                    ComputerRow(line: line, filter: filter, peak: peak, showDevice: showDevice)
                }.buttonStyle(.plain).accessibilityIdentifier("computer.game." + line.id)
            }
        }.task(id: request) {
            let source = info.lines
            if !request.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled else { return }
            let sorted = await Task.detached(priority: .userInitiated) {
                request.filter.results(source, ratings: request.ratings)
            }.value
            guard !Task.isCancelled else { return }
            lines = sorted
            peak = sorted.compactMap { $0.number(request.filter.sort, ratings: request.ratings) }.max() ?? 0
            applied = request
        }
    }
}

struct ComputerRow: View {
    let line: ComputerLine
    let filter: ComputerFilter
    let peak: Int64
    let showDevice: Bool
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogAccent) private var accent
    @EnvironmentObject private var personal: ComputerPersonal

    @ViewBuilder private var bar: some View {
        let value = line.number(filter.sort, ratings: personal.ratings)
        let cap: Int64 = filter.sort == .achievement ? 100_000 : (filter.sort == .rating ? 10 : peak)
        if let value, cap > 0 {
            let tint: Color = filter.sort == .achievement || filter.sort == .rating ? .orange :
                (filter.sort == .recent ? .teal : accent)
            ProgressView(value: Double(value)/Double(cap)).tint(tint).accessibilityHidden(true)
        }
    }

    var body: some View {
        let game = line.item
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        HStack(spacing: 12) {
            ComputerArt(item: game).frame(width: size.isAccessibilitySize ? 72 : 104, height: 58)
                .clipShape(.rect(cornerRadius: PlayLogUI.compactRadius))
            VStack(alignment: .leading, spacing: 5) {
                Text(game.game.title).font(PlayLogUI.itemTitle).lineLimit(size.isAccessibilitySize ? nil : 2)
                if showDevice { Text(game.deviceName).font(.caption2).foregroundStyle(.secondary) }
                layout {
                    Text(computerHours(game.totalMS)).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("总时长 " + computerHours(game.totalMS))
                    Text(computerHours(line.recent)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: size >= .xxLarge ? .leading : .center)
                        .accessibilityLabel("两周时长 " + computerHours(line.recent))
                    if filter.tab == .rated, let rating = personal.ratings[game.id] {
                        Label("\(rating)/10", systemImage: "star.fill").foregroundStyle(.orange)
                    } else {
                        Text(game.bestSheet?.summary ?? "—")
                            .accessibilityLabel("成就 " + (game.bestSheet?.summary ?? "未知"))
                    }
                }.font(PlayLogUI.columnFont).lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.72)
                bar
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 3).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
