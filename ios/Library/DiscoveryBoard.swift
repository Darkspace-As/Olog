import SwiftUI

struct DiscoveryChart<Row: View>: View {
    let target: String
    let groups: [String:[StoreItem]]
    let region: String
    @ViewBuilder let row: (StoreItem) -> Row
    @State private var results = [String:[StoreItem]]()
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        let key = region + target
        let data = results[key] ?? groups[target] ?? []
        Group {
            if !data.isEmpty {
                ForEach(Array(data.prefix(6))) { item in row(item) }
            } else if failed {
                Button("榜单暂不可用 · 重试") { retry += 1 }.buttonStyle(.bordered)
            } else { ProgressView().frame(maxWidth: .infinity) }
        }.task(id: key + String(retry)) {
            failed = false
            guard data.isEmpty else { return }
            let page = try? await StoreSearch.page(board: target, query: "", region: region, start: 0)
            guard !Task.isCancelled else { return }
            let rows = page?.hits.map(SteamStore.searchItem) ?? []
            if rows.isEmpty { failed = true }
            else { results[key] = DiscoveryFeed.merge(rows, with: [], board: target) }
        }
    }
}

enum SaleOrder: String, CaseIterable {
    case standard = "折扣精选", newest = "最新折扣", ending = "即将截止", deepest = "折扣力度"
    func sorted(_ items: [StoreItem]) -> [StoreItem] {
        switch self {
        case .standard: return items
        case .newest: return items.sorted { ($0.saleStart ?? 0) > ($1.saleStart ?? 0) }
        case .ending: return items.sorted { ($0.saleEnd ?? Int.max) < ($1.saleEnd ?? Int.max) }
        case .deepest: return items.sorted { $0.discount > $1.discount }
        }
    }
}

/// Only the vertical list drives the platform strip. Ignore horizontal pans,
/// rubber-banding and re-layout when the header changes height.
struct BoardScrollDirection {
    mutating func update(from old:CGFloat,to new:CGFloat,hidden:Bool)->Bool {
        // Finger reversal in the middle of the list must not reveal the strip.
        if new<=1 {return false}
        return hidden || (new>old && new>=8)
    }
}

private struct BoardScroll: ViewModifier {
    @Binding var hidden: Bool
    @State private var direction = BoardScrollDirection()
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                dragging = phase == .interacting || phase == .decelerating
                if phase == .idle { direction = BoardScrollDirection() }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let inset = geometry.contentInsets
                let limit = geometry.contentSize.height + inset.top + inset.bottom - geometry.containerSize.height
                return max(0, min(geometry.contentOffset.y + inset.top, limit))
            } action: { old, new in
                guard dragging || new <= 2 else { return }
                let next = direction.update(from: old, to: new, hidden: hidden)
                if next != hidden {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { hidden = next }
                }
            }
    }
}

struct DiscoveryBoard: View {
    let context: GameContext
    let region: String
    let owned: Set<Int>
    let seeds: [String:[StoreItem]]
    @Binding var board: String
    @Binding var platform: LibrarySite
    var pageTitle: String? = nil
    var scrollSignal = 0
    @Environment(\.playlogProof) private var proof
    @State private var filter = DiscoveryFilter()
    @State private var sale = SaleOrder.standard
    @State private var games = [StoreItem]()
    @State private var rankDelta=[Int:String]()
    private func recordRanks(_ list:[StoreItem]) {
        rankDelta=[:]
        guard filter==DiscoveryFilter(),!list.isEmpty,DiscoveryFeed.chartBoards.values.contains(board) else {return}
        let key="playlog.rank.v1."+region+"."+board
        let first=Array(list.prefix(50).map(\.id))
        let prior=UserDefaults.standard.array(forKey:key) as? [Int] ?? []
        if !prior.isEmpty {
            for (position,id) in first.enumerated() {
                guard let old=prior.firstIndex(of:id) else {
                    if position<prior.count {rankDelta[id]="新"}
                    continue
                }
                let difference=old-position
                if difference != 0 {rankDelta[id]=(difference>0 ? "↑":"↓")+String(abs(difference))}
            }
        }
        UserDefaults.standard.set(first,forKey:key)
    }
    @State private var pages = PageWindow<Int>()
    @State private var request: ScopedRequest?
    @State private var loaded: [String]?
    @State private var loading = false
    @State private var failure = ""
    @State private var retryMore = false
    @State private var lows = [Int:PricePoint]()
    @State private var lowFailure = false
    @State private var lowScope: [String]?
    @State private var top = 0
    @State private var platformsHidden = false
    @State private var artRetry=Date.distantPast

    private var root: Bool { pageTitle == nil }
    private var boards: [String] {
        platform == .steam ? ["热销","特惠","近期热门","最新发布","即将推出","最高评分","最受期待","关注在线"] : ["热销","特惠","最新发布","即将推出"]
    }
    private var scope: [String] {
        [region, platform.rawValue, board, filter.genre, String(filter.chinese), String(filter.status == "免费")] +
        StoreRequestScope.connection(base: context.base, key: context.key, archive: context.archive)
    }
    private var fallback: [StoreItem] {
        guard filter.genre == "全部", !filter.chinese else { return [] }
        return seeds[board] ?? []
    }
    private var filtered: [StoreItem] {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-PlayLogBoardScrollTest") {
            return (1...32).map {StoreItem(id:9000000+$0,name:"榜单滚动测试 · "+String($0))}
        }
        #endif
        let rows = loaded == scope ? games : fallback
        let extras = seeds[board] ?? []
        let merged = DiscoveryFeed.merge(rows, with: extras, board: board)
        let matches = merged.filter { game in
            var item = game
            if lowScope == scope, let point = lows[game.id], let amount = game.discoveryAmount {
                let sameCurrency = game.currency == point.currency || (game.currency == nil && game.price == point.label)
                item.trackedLow = amount <= point.amount && sameCurrency
            }
            return filter.matches(item, owned: owned, region: region)
        }
        return board == "特惠" ? sale.sorted(matches) : matches
    }

    @Namespace private var platformHighlight
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var platforms: some View {
        Picker("榜单平台",selection:Binding(get:{platform},set:{site in
            guard platform != site else {return}
            platform=site
            if !boards.contains(board) {board="热销"}
            filter=DiscoveryFilter();sale = .standard
        })) {
            ForEach([LibrarySite.steam,.xbox,.nintendo,.psn],id:\.self) {site in
                Text(site == .steam ? "PC":site.rawValue).tag(site).accessibilityIdentifier("discover.platform."+site.rawValue)
            }
        }.pickerStyle(.segmented)
    }
    private func categoryLabel(_ value: String) -> some View {
        let selected = board == value
        let name = value == "特惠" ? (selected ? sale.rawValue : "折扣精选") : value == "热销" ? "商城热销" : value
        return HStack(spacing: 4) {
            Text(name)
            if value == "特惠" { Image(systemName: "chevron.down").font(.caption2) }
        }.font(.subheadline.weight(selected ? .bold : .regular))
            .foregroundStyle(selected ? Color.primary : .secondary).padding(.vertical, 10)
            .overlay(alignment: .bottom) { if selected { Capsule().fill(Color.accentColor).frame(height: 3) } }
    }
    private var categories: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(boards, id: \.self) { value in
                        if value == "特惠" {
                            Menu {
                                ForEach(SaleOrder.allCases, id: \.self) { order in
                                    Button {
                                        sale = order
                                        board = value
                                    } label: {
                                        if board == value && sale == order { Label(order.rawValue, systemImage: "checkmark") }
                                        else { Text(order.rawValue) }
                                    }
                                }
                            } label: { categoryLabel(value) }
                        } else {
                            Button { board = value } label: { categoryLabel(value) }.buttonStyle(.plain)
                        }
                    }
                }
            }.onAppear { reader.scrollTo(board, anchor: .center) }
            .onChange(of: board) { _, next in withAnimation { reader.scrollTo(next, anchor: .center) } }
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            if root {
                if !platformsHidden {
                    platforms
                        .transition(reducedMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                }
                categories
            }
            if board != "关注在线" { DiscoveryFilterBar(filter: $filter, region: platform.console ? "us" : region, console: platform.console) }
            if platform.console {
                ConsoleBoard(site: platform, board: board, context: context, region: region, filter: filter, sale: sale, top: top)
                    .modifier(BoardScroll(hidden: root ? $platformsHidden : .constant(false)))
            } else if board == "关注在线" {
                FollowedDiscovery(context: context, region: region)
                    .modifier(BoardScroll(hidden: root ? $platformsHidden : .constant(false)))
            } else {
                steamList
                    .modifier(BoardScroll(hidden: root ? $platformsHidden : .constant(false)))
            }
        }.padding(.horizontal, 12)
        .onChange(of: top) { _, _ in platformsHidden = false }
        .onChange(of: platform) { _, _ in platformsHidden = false }
        .onChange(of: region) { _, _ in filter.price = 0...100 }
        .onChange(of: filter) { _, _ in pages.filtersChanged(); top += 1 }
        .onChange(of: scrollSignal) { _, _ in top += 1 }
        .onChange(of: sale) { _, _ in top += 1 }
        .onChange(of: board) { _, _ in top += 1 }
    }

    @ViewBuilder private func gameRow(_ item: StoreItem) -> some View {
        let tile = DiscoverTile(item:item,row:true,isOwned:owned.contains(item.id))
            .overlay(alignment:.topLeading) {
                if loaded==scope,filter==DiscoveryFilter(),let delta=rankDelta[item.id] {
                    Text(delta).font(.caption2.bold().monospacedDigit()).padding(4)
                        .foregroundStyle(.white).background(delta.hasPrefix("↓") ? Color.indigo:Color.teal,
                                                           in:RoundedRectangle(cornerRadius:PlayLogUI.labelRadius))
                        .padding(.leading,34)
                }
            }
        if root {
            PlayLogRootLink(coverZoom:true) { detail(item) } label: { tile }.buttonStyle(.plain)
        } else {
            NavigationLink { detail(item) } label: { tile }.buttonStyle(.plain)
        }
    }
    private func detail(_ item: StoreItem) -> some View {
        SteamDetail(seed: item, entries: context.rows, base: context.base, key: context.key, shopRegion: region)
    }
    private var steamList: some View {
        let rows = filtered
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    Color.clear.frame(height: 1).id("discover.top")
                    if board == "特惠", sale == .newest || sale == .ending {
                        let hasDates = rows.contains { (sale == .newest ? $0.saleStart : $0.saleEnd) != nil }
                        Text(hasDates ? "按已公布的促销时间排序，未知时间排在后面" : "暂无促销时间，沿用商店顺序")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if filter.status == "追踪史低" && lowFailure {
                        Button("追踪记录暂不可用 · 重试") { Task { await loadLows() } }.buttonStyle(.bordered)
                    }
                    ForEach(Array(rows.enumerated()),id:\.element.id) { i,item in
                        gameRow(item).task(id:item.id) {
                            guard i%4==0,i+4<rows.count else {return}
                            do {try await Task.sleep(for:.milliseconds(90))}catch{return}
                            for next in rows[(i+4)..<min(i+8,rows.count)] {
                                guard !Task.isCancelled else {return}
                                let paths=GameImages.sources(next.header,steam:next.id,shape:.wide)
                                if let url=paths.first(where:PublicArtworkSession.allows) {
                                    _=try? await ArtworkPool.shared.fetch(url,retry:artRetry,resolution:.thumbnail)
                                }
                            }
                        }
                    }
                    if loading { ProgressView().frame(maxWidth: .infinity, minHeight: 54) }
                    if !failure.isEmpty {
                        Button(failure + " · 重试") { Task { await load(more: retryMore) } }.buttonStyle(.bordered)
                    }
                    if loaded == scope && !loading && rows.isEmpty && failure.isEmpty && (pages.next == nil || pages.paused) {
                        ContentUnavailableView {
                            Label("暂无匹配的游戏", systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text(filter == DiscoveryFilter() ? "该地区暂未返回内容。" : "可以调整筛选条件或继续查看下一页。")
                        } actions: {
                            if filter != DiscoveryFilter() { Button("清除筛选") { filter = DiscoveryFilter() } }
                        }
                    }
                    if loaded == scope, let next = pages.next, failure.isEmpty {
                        Button("加载更多") { Task { await load(more: true) } }
                            .frame(maxWidth: .infinity).disabled(loading)
                            .task(id: next) {
                                guard !pages.paused, !loading else { return }
                                await load(more: true)
                            }
                    }
                }.padding(.bottom, 18)
            }.environment(\.artworkRetry,artRetry).refreshable { artRetry=Date();await load(refresh: true); await loadLows() }
            .onChange(of: top) { _, _ in reader.scrollTo("discover.top", anchor: .top) }
        }
        .task(id: scope) { if loaded != scope || games.isEmpty { await load() } }
        .task(id: scope + [String(filter.status == "追踪史低")]) { await loadLows() }
    }

    @MainActor private func loadLows() async {
        let current = scope
        lowFailure = false
        guard filter.status == "追踪史低" else { return }
        do {
            let values = try await DiscoveryLows.read(context: context, proof: proof, region: region)
            guard scope == current, !Task.isCancelled else { return }
            lows = values
            lowScope = current
        } catch { if scope == current && !Task.isCancelled { lowFailure = true } }
    }

    @MainActor private func load(more: Bool = false, refresh: Bool = false) async {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-PlayLogBoardScrollTest") {return}
        #endif
        if more && (loading || loaded != scope || pages.next == nil) { return }
        let token = ScopedRequest(scope: scope)
        let start = more ? pages.next ?? 0 : 0
        let tag = StoreSearch.genreTags[filter.genre]
        let chinese = filter.chinese
        request = token
        loading = true
        failure = ""
        retryMore = more
        if loaded != scope { pages = PageWindow(); games = []; loaded = nil }
        defer { if request == token { loading = false } }
        do {
            let page = try await StoreSearch.page(board: board, query: "", region: region, start: start, tag: tag,
                                                  chinese: chinese, freeOnly: filter.status == "免费", refresh: refresh)
            guard token.accepts(request, scope: scope), !Task.isCancelled else { return }
            let old = more ? games : []
            var ids = Set(old.map(\.id))
            let new = page.hits.compactMap { hit -> StoreItem? in
                guard ids.insert(hit.id).inserted else { return nil }
                var item = SteamStore.searchItem(hit)
                if chinese { item.supportsChinese = true }
                if tag != nil, !item.searchTags.contains(filter.genre) { item.searchTags.append(filter.genre) }
                if board == "即将推出" || board == "最受期待" { item.comingSoon = true }
                return item
            }
            if !more && new.isEmpty && !games.isEmpty { failure = "未取得更新，保留上次结果"; return }
            if !more { pages = PageWindow();recordRanks(new) }
            let growth = new.contains { filter.matches($0, owned: owned, region: region) }
            pages.receive(start, next: page.next.flatMap { $0 > start ? $0 : nil }, added: new.count, visibleGrowth: growth)
            games = old + new
            loaded = scope
        } catch {
            guard token.accepts(request, scope: scope), !Task.isCancelled else { return }
            if case StoreSearch.Issue.httpStatus(429) = error { failure = "商店请求过于频繁" }
            else { failure = more ? "下一页暂不可用" : "榜单暂不可用" }
            GameDiagnostics.shared.record(.storeFailed)
        }
    }
}
