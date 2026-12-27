import SwiftUI

private struct StoreArt: View {
    let address:String
    var ratio:CGFloat = 2.14
    var body:some View {
        Rectangle().fill(Color.secondary.opacity(0.12)).aspectRatio(ratio,contentMode:.fit)
            .overlay {
                PublicArtwork(url:address.hasPrefix("https://") ? URL(string:address):nil) {Image(systemName:"gamecontroller").foregroundStyle(.secondary)}

            }.clipped().accessibilityHidden(true)
    }
}

private struct PriceLine: View {
    let game:StoreItem
    var prominent=false
    @ViewBuilder private var previous:some View {
        if let original=game.original,game.price != nil,original != game.price {
            Text(original).strikethrough().foregroundStyle(.secondary).font(.caption)
        }
        if let discount=game.displayDiscount {
            Text("−\(discount)%").font(.caption.weight(.semibold)).monospacedDigit()
                .padding(.horizontal,PlayLogUI.tight).padding(.vertical,PlayLogUI.tiny)
                .foregroundStyle(.white).background(Color(red:0.02,green:0.44,blue:0.32),in:.rect(cornerRadius:5))
        }
    }
    private var current: some View {
        Text(game.price ?? "价格未获取").font(prominent ? .title2.bold():.subheadline.bold())
            .foregroundStyle(game.price==nil ? .secondary:.primary)
            .fixedSize(horizontal:false,vertical:true)
    }
    var body:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:PlayLogUI.tiny) {current;previous}.fixedSize(horizontal:true,vertical:false)
            VStack(alignment:.leading,spacing:PlayLogUI.tiny) {
                current
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:PlayLogUI.tiny) {previous}.fixedSize(horizontal:true,vertical:false)
                    VStack(alignment:.leading,spacing:PlayLogUI.tiny) {previous}
                }
            }
        }.accessibilityElement(children:.combine)
    }
}

private extension Session {
    var ownedSteamID: Int? {
        guard deleted != true, kind == "library", platform == "Steam",
              let appId, let id = Int(appId), String(id) == appId,
              (1...Int(UInt32.max)).contains(id) else { return nil }
        return id
    }
}

struct Discover: View {
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.playlogLayout) private var visualStyle
    @Environment(\.playlogPalette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    let entries: [Session]
    var base: URL? = nil
    var key = ""
    @AppStorage("steamRegion") private var region = "cn"
    private var gateway: SteamStore.Gateway? {base.map {SteamStore.Gateway(base:$0,key:key,archive:archive,proof:proof)}}
    private let owned: Set<Int>
    init(entries: [Session], base: URL? = nil, key: String = "") {
        self.entries = entries
        self.base = base
        self.key = key
        // One index per snapshot, not a library scan for each visible card.
        owned = Set(entries.compactMap(\.ownedSteamID))
    }
    @EnvironmentObject private var journal: PlayerJournalModel
    @Environment(\.scenePhase) private var scene
    @AppStorage("discovery.weekly") private var weekly = false
    @AppStorage("discovery.regions") private var areaList = DiscoveryPreferences.defaults
    @State private var date = Date()
    @State private var category = "推荐"
    @State private var chart = "销量榜"
    @State private var board = "热销"
    @State private var groups = [String:[StoreItem]]()
    @State private var resultsScope: [String]?
    @State private var ticket = UUID()
    @State private var loading = false
    @State private var lastUpdate: Date?
    @State private var stale = false
    @State private var retry = 0
    @State private var boardTop = 0
    @State private var platform: LibrarySite = .steam
    private var context: GameContext { GameContext(rows: entries, base: base, key: key, archive: archive) }
    private var requestKey: [String] { [region] + StoreRequestScope.connection(base: base, key: key, archive: archive) }
    private var visibleGroups: [String:[StoreItem]] { resultsScope == requestKey ? groups : [:] }
    private var picks: [StoreItem] {
        let genres = journal.catalogueGenres.values.flatMap { $0 } + journal.metadata.values.flatMap(\.genres)
        let period = DiscoveryPreferences.period(date, weekly: weekly)
        return DiscoveryFeed.recommended(visibleGroups, owned: owned, genres: Set(genres), period: period)
    }

    @MainActor private func load(force: Bool = false) async {
        let scope = requestKey, shop = region, source = gateway
        if !force, resultsScope == scope, let lastUpdate, Date().timeIntervalSince(lastUpdate) < 900 { return }
        if resultsScope != scope { groups = [:]; resultsScope = scope; lastUpdate = nil }
        let token = UUID()
        ticket = token
        loading = true
        stale = false
        defer { if ticket == token { loading = false } }
        // Present either response immediately, then join by app ID within this region.
        await withTaskGroup(of: (Bool, [String:[StoreItem]]).self) { tasks in
            tasks.addTask { (true, (try? await SteamStore.browse("", region: shop, gateway: source)) ?? [:]) }
            tasks.addTask { (false, (try? await SteamStore.recommendationPages(region: shop, refresh: force)) ?? [:]) }
            var featured = [String:[StoreItem]](), pages = [String:[StoreItem]]()
            for await (isFeatured, result) in tasks {
                guard token == ticket, requestKey == scope, !Task.isCancelled else { tasks.cancelAll(); return }
                if isFeatured { featured = result } else { pages = result }
                var snapshot = groups
                for name in DiscoveryFeed.sections {
                    let first = featured[name] ?? [], next = pages[name] ?? []
                    if first.isEmpty && next.isEmpty { continue }
                    snapshot[name] = DiscoveryFeed.merge(next + first, with: first, board: name)
                }
                groups = snapshot
            }
            guard ticket == token, requestKey == scope, !Task.isCancelled else { return }
            let received = DiscoveryFeed.sections.filter { !(featured[$0] ?? []).isEmpty || !(pages[$0] ?? []).isEmpty }
            stale = groups.keys.contains { !received.contains($0) }
            if !received.isEmpty { lastUpdate = .now }
            else { GameDiagnostics.shared.record(.storeFailed) }
        }
    }

    private func tile(_ item: StoreItem, row: Bool = false, chart: Bool = false, banner: Bool = false) -> some View {
        PlayLogRootLink {
            SteamDetail(seed: item, entries: entries, base: base, key: key, shopRegion: region)
        } label: {
            if banner {
                DiscoverBanner(item: item).aspectRatio(1.85, contentMode: .fit)
            } else {
                DiscoverTile(item: item, row: row, isOwned: owned.contains(item.id), chart: chart)
            }
        }.buttonStyle(.plain)
    }

    private func more(_ title: String, board: String? = nil, items: [StoreItem] = []) -> some View {
        PlayLogRootLink {
            if let board {
                DiscoveryBoard(context: context, region: region, owned: owned, seeds: visibleGroups, board: .constant(board), platform: .constant(.steam), pageTitle: title)
                    .modifier(PlayLogPageChrome(title: title))
            } else {
                DiscoveryList(title: title, items: items, context: context, region: region, owned: owned)
            }
        } label: {
            HStack(spacing: 3) { Text("更多"); Image(systemName: "chevron.right").font(.caption2) }
                .font(.caption.weight(.medium)).frame(minHeight: 36)
        }.accessibilityLabel("更多" + title)
    }

    private var shortcuts: some View {
        HStack(spacing: 6) {
            ForEach(DiscoveryFeed.sections, id: \.self) { name in
                PlayLogRootLink {
                    DiscoveryBoard(context: context, region: region, owned: owned, seeds: visibleGroups, board: .constant(name), platform: .constant(.steam), pageTitle: name)
                        .modifier(PlayLogPageChrome(title: name))
                } label: {
                    let icon = ["热销":"flame.fill", "特惠":"tag.fill", "新品":"sparkles", "即将推出":"calendar"]
                    VStack(spacing: 6) {
                        Image(systemName: icon[name] ?? "gamecontroller").font(.body).foregroundStyle(accent)
                        Text(name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(maxWidth: .infinity, minHeight: 64)
                    .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).accessibilityIdentifier("discover.section." + name)
            }
        }
    }

    private func grid(_ items: [StoreItem], hero: Bool) -> some View {
        let single = visualStyle.verticalDiscover || textSize.isAccessibilitySize
        let count = single ? 1 : (widthClass == .regular ? 3 : 2)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: count)
        return VStack(spacing: 12) {
            if hero, let first = items.first { tile(first, banner: true) }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(items.dropFirst(hero ? 1 : 0).prefix(6))) { item in tile(item, row: single) }
            }
        }
    }

    private func section(_ name: String, board: String, hero: Bool) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(name).font(.headline.bold())
                Spacer()
                more(name, board: board)
            }
            if let games = visibleGroups[board], !games.isEmpty {
                grid(games, hero: hero)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 70)
            } else {
                Button("暂未取得数据 · 重试") { retry += 1 }.buttonStyle(.bordered)
            }
        }
    }

    private var chartSection: some View {
        let target = DiscoveryFeed.chartBoards[chart] ?? "热销"
        return VStack(spacing: 9) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 13) {
                        ForEach(DiscoveryFeed.charts, id: \.self) { title in
                            Button { chart = title } label: {
                                Text(title).font(.subheadline.weight(chart == title ? .bold : .regular)).padding(.vertical, 10)
                                    .foregroundStyle(chart == title ? Color.primary : .secondary)
                                    .overlay(alignment: .bottom) { if chart == title { Capsule().fill(accent).frame(height: 3) } }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Button("更多 ›") { board = target; platform = .steam; category = "榜单" }.font(.caption.bold())
            }
            DiscoveryChart(target: target, groups: visibleGroups, region: region) { item in
                tile(item, row: true, chart: true)
            }
        }
    }

    @ViewBuilder private var recommendations: some View {
        let choices = picks
        if let first = choices.first {
            VStack(spacing: 5) {
                HStack { Text("为你推荐").font(.headline.bold()); Spacer(); more("为你推荐", items: choices) }
                tile(first, banner: true)
            }
        }
        shortcuts
        if stale && !visibleGroups.isEmpty {
            Button("部分栏目仍为上次结果 · 重试") { retry += 1 }.font(.caption).buttonStyle(.bordered)
        }
        if visibleGroups.isEmpty {
            if loading || resultsScope != requestKey {
                ProgressView("读取商店").frame(maxWidth: .infinity, minHeight: 130)
            } else {
                ContentUnavailableView {
                    Label("商店暂时不可用", systemImage: "wifi.exclamationmark")
                } description: { Text("请检查网络或切换商店地区。") } actions: { Button("重新加载") { retry += 1 }.buttonStyle(.bordered) }
                if !owned.isEmpty {
                    Text("已入库").font(.headline)
                    ForEach(ownedPreview) { item in tile(item, row: true) }
                }
            }
        } else {
            section("Steam 促销", board: "特惠", hero: true)
            section("即将上线", board: "即将推出", hero: false)
            chartSection
            section("新品", board: "新品", hero: false)
            section("热销", board: "热销", hero: false)
            let reviews = choices.filter { ($0.reviewCount ?? 0) > 0 && $0.comingSoon != true }
            let wall = Array((reviews.isEmpty ? choices : reviews).prefix(12))
            VStack(spacing: 5) {
                HStack { Text("安利墙").font(.headline.bold()); Spacer(); more("安利墙", items: wall) }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(Array(wall.prefix(4))) { item in
                            PlayLogRootLink {
                                SteamDetail(seed: item, entries: entries, base: base, key: key, shopRegion: region)
                            } label: {
                                DiscoveryOpinion(item: item, gateway: gateway)
                                    .containerRelativeFrame(.horizontal) { size, _ in min(460, size * 0.92) }
                            }.buttonStyle(.plain)
                        }
                    }.scrollTargetLayout()
                }.scrollTargetBehavior(.viewAligned)
            }
            if choices.count > 1 {
                HStack { Text("为你推荐更多").font(.headline.bold()); Spacer(); more("为你推荐更多", items: Array(choices.dropFirst())) }
                ForEach(Array(stride(from: 1, to: choices.count, by: 7).prefix(4)), id: \.self) { index in
                    grid(Array(choices.dropFirst(index).prefix(7)), hero: true)
                }
            }
        }
    }

    private var ownedPreview: [StoreItem] {
        var seen = Set<Int>()
        var items: [StoreItem] = []
        for row in entries {
            guard let id = row.ownedSteamID, seen.insert(id).inserted else { continue }
            items.append(StoreItem(id: id, name: row.title, image: row.cover))
            if items.count == 8 { break }
        }
        return items
    }

    var body: some View {
        PlayLogRootStack { _ in
            ScrollViewReader { proxy in
                VStack(spacing: 5) {
                    DiscoveryTabs(titles: ["推荐", "榜单"], selection: $category) {
                        if category == "榜单" { boardTop += 1 }
                        withAnimation { proxy.scrollTo("discover.top", anchor: .top) }
                    }.padding(.horizontal, 14)
                    if category == "推荐" {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 18) {
                                recommendations
                            }.padding(.horizontal, 14).padding(.bottom, 24).id("discover.top")
                        }.refreshable { await load(force: true) }
                    } else {
                        DiscoveryBoard(context: context, region: region, owned: owned, seeds: visibleGroups, board: $board, platform: $platform, scrollSignal: boardTop)
                    }
                }
            }.background(visualStyle.surface(palette)).modifier(PlayLogPageChrome(title:"发现",root:true))
             .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    PlayLogRootLink {
                        StoreSearchScreen(entries:entries,base:base,key:key,region:region)
                    } label: { Label("搜索游戏",systemImage:"magnifyingglass") }.accessibilityIdentifier("discover.search")
                }
                ToolbarItemGroup(placement:.topBarLeading) {
                    PlayLogRootLink {
                        PriceWatchShelf(base:base,key:key,entries:entries)
                    } label: { Image(systemName:"bookmark").accessibilityLabel("收藏与降价提醒") }.accessibilityIdentifier("discover.wishlist")
                    Menu {
                        Picker("商店地区",selection:$region) {
                            ForEach(DiscoveryPreferences.regions(areaList, current: region),id:\.self) { code in
                                Text(SteamStore.regions[code] ?? code).tag(code)
                            }
                        }
                        Divider()
                        PlayLogRootLink { DiscoverySettings() } label: { Label("管理常用地区", systemImage: "slider.horizontal.3") }
                    } label: {
                        Label("商店地区",systemImage:"globe").labelStyle(.iconOnly).accessibilityValue(SteamStore.regions[region] ?? "中国大陆")
                    }
                }
             }
             .task(id:requestKey) { await load() }
             .onChange(of: retry) { _, _ in Task { await load(force: true) } }
             .onChange(of: scene) { _, phase in if phase == .active { date = .now } }
             .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in date = .now }
        }
    }
}

struct FollowedDiscovery: View {
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    let context: GameContext
    let region: String
    private var base: URL? { context.base }
    private var archive: String? { context.archive }
    private var key: String { context.key }
    private var entries: [Session] { context.rows }
    private var serverScope: [String] { StoreRequestScope.connection(base: base, key: key, archive: archive) }
    private var requestKey: [String] { serverScope + [region] }
    private var visibleFollowed: [MarketFollowed] { followedScope == serverScope ? followed : [] }
    @State private var followed = [MarketFollowed]()
    @State private var followIssue = false
    @State private var followLoading = false
    @State private var followedScope:[String]?
    @State private var followRequest:ScopedRequest?
    @MainActor private func loadFollowed() async {
        guard let base else { return }
        let request=ScopedRequest(scope:requestKey)
        followRequest=request
        if followedScope != serverScope {followed=[];followedScope=serverScope}
        followLoading=true;followIssue=false
        let deadline=Task { @MainActor in
            do {try await Task.sleep(for:.seconds(25))}catch{return}
            guard followRequest==request,request.scope==requestKey else {return}
            followRequest=nil;followLoading=false;followIssue=true
        }
        defer {deadline.cancel();if followRequest==request {followLoading=false}}
        do {
            let result=try await MarketService.followed(base:base,key:key,archive:archive,proof:proof)
            guard request.accepts(followRequest,scope:requestKey),!Task.isCancelled else {return}
            followed=result;followIssue=false
        } catch {
            guard request.accepts(followRequest,scope:requestKey),!Task.isCancelled else {return}
            followIssue=true
        }
    }
    @ViewBuilder private var followedBoard: some View {
        Text("按收藏游戏最近一次 Steam 在线数据排序，不代表全站排行。").font(.caption).foregroundStyle(.secondary)
        if base == nil {
            ContentUnavailableView("尚未连接服务器",systemImage:"chart.line.uptrend.xyaxis",description:Text("连接个人服务器后可持续采集收藏游戏的在线人数。"))
        } else {
            if followLoading {ProgressView("读取关注游戏").frame(maxWidth:.infinity)}
            if followIssue && followedScope==serverScope {
                Button("暂时无法读取 · 重试") { Task { await loadFollowed() } }.disabled(followLoading)
            }
            ForEach(visibleFollowed) { row in
                PlayLogRootLink {
                    SteamDetail(seed:StoreItem(id:row.appid,name:row.name,image:row.image),entries:entries,base:base,key:key,shopRegion:region)
                } label: {
                    HStack(spacing:12) {
                        StoreArt(address:row.image).frame(width:128).clipShape(.rect(cornerRadius:8))
                        VStack(alignment:.leading,spacing:4) {
                            Text(row.name).font(.subheadline.bold()).lineLimit(1).foregroundStyle(.primary)
                            Text((row.players.map{$0.formatted()} ?? "—")+" 在线").font(.subheadline.weight(.medium)).foregroundStyle(accent)
                            if row.stale { Text("暂未更新").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                    }
                }.buttonStyle(.plain)
            }
            if visibleFollowed.isEmpty && !followIssue && !followLoading && followedScope==serverScope { Text("尚无关注游戏").font(.subheadline).foregroundStyle(.secondary) }
        }
        Link("Steam 官方全站在线排行 ↗",destination:URL(string:"https://store.steampowered.com/charts/mostplayed")!)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Color.clear.frame(height: 1).id("discover.top")
                followedBoard
            }
        }.task(id: requestKey) { await loadFollowed() }.refreshable { await loadFollowed() }
    }
}

struct SteamDetail: View {
    @Environment(\.playlogLayout) private var visualStyle
    @Environment(\.playlogPalette) private var palette
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    let seed:StoreItem
    var entries: [Session] = []
    var base: URL? = nil
    var key = ""
    var shopRegion: String? = nil
    var catalogPlatform:String = "Steam"
    var receiveGenres: (([String]) -> Void)? = nil
    @AppStorage("steamRegion") private var savedRegion = "cn"
    private var region: String { shopRegion ?? savedRegion }
    @Environment(\.scenePhase) private var scene
    @State private var tab = "概览"
    @State private var reviewType = 0
    @State private var rating: OpinionPage?
    @State private var recentRating: OpinionPage?
    @State private var ratingChecked:Date?
    @State private var ratingStale=false
    @State private var recentStale=false
    @State private var readingRating=false
    @State private var ratingRequest:ScopedRequest?
    @State private var activity: MarketActivity?
    @State private var personalActivity = [SteamAccountActivity]()
    @State private var personalScope: [String]?
    @State private var personalError = false
    @State private var personalTicket = UUID()
    @State private var readingPlayers = false
    @State private var playersRequest:ScopedRequest?
    @State private var playersFailed = false
    @State private var detail: StoreItem?
    @State private var detailRequest: ScopedRequest?
    @State private var detailScope: [String]?
    @State private var detailLoading = false
    @State private var deckReport:SteamStore.DeckReport?
    @State private var deckFailed=false
    @State private var deckLoading=false
    @State private var deckRequest:ScopedRequest?
    private var deckScope:[String] {StoreRequestScope.game(seed.id,region:region,base:base,key:key,archive:archive)}
    private var pollingScope:[String] {deckScope+[String(describing:scene)]}
    private var reviewScope:[String] {deckScope+[selection]}
    private var personalViewScope:[String] {deckScope+owned.sorted{$0.id<$1.id}.flatMap {[$0.id,$0.account ?? "",$0.appId ?? ""]}}
    private var visibleRating:OpinionPage? {ratingRequest?.scope==deckScope ? rating:nil}
    private var visibleRecentRating:OpinionPage? {ratingRequest?.scope==deckScope ? recentRating:nil}
    private var visibleRatingChecked:Date? {ratingRequest?.scope==deckScope ? ratingChecked:nil}
    private var visibleActivity:MarketActivity? {playersRequest?.scope==deckScope ? activity:nil}
    private var visibleDeck:SteamStore.DeckReport? {deckRequest?.scope==deckScope ? deckReport:nil}
    private var visiblePage:OpinionPage {reviewsLoadedScope==reviewScope ? page:OpinionPage()}

    @State private var failed = false
    @State private var language = "all"
    @State private var order = 0
    @State private var page = OpinionPage()
    @State private var reviewPages = PageWindow<String>()
    @State private var reviewsLoadedScope:[String]?
    @State private var retryReviews = false
    @State private var reading = false
    @State private var issue = ""
    @State private var updated: Date?
    @State private var expanded = Set<String>()
    @State private var ticket = UUID()
    private var gateway: SteamStore.Gateway? {base.map {SteamStore.Gateway(base:$0,key:key,archive:archive,proof:proof)}}
    private var confirmedDetail: StoreItem? { detailScope == deckScope ? detail : nil }
    private var game:StoreItem {
        if let confirmedDetail { return confirmedDetail }
        // The seed may contain a quote from a previous region. Retain its
        // identity/artwork, but never present that quote as the current region.
        var preview = seed
        preview.price=nil;preview.original=nil;preview.amount=nil;preview.currency=nil;preview.discount=0
        return preview
    }
    private var selection:String { language+"|"+String(order)+"|"+String(reviewType) }
    private var owned: [Session] {
        entries.filter { $0.deleted != true && $0.kind == "library" && $0.platform == "Steam" && Int($0.appId ?? "") == seed.id }
    }
    private var sessions: [Session] {
        let identity = GameIdentity(entries)
        return entries.filter { $0.countsAsPlay && $0.platform == "Steam" && Int(identity.appID($0) ?? "") == seed.id }
    }

    @MainActor private func loadPersonal() async {
        let target = personalViewScope
        if personalScope != target { personalScope = target;personalActivity = [];personalError = false }
        guard let base,!owned.isEmpty else { return }
        let ticket = UUID()
        personalTicket = ticket
        do {
            let value = try await SteamActivityService.read(base:base,key:key,archive:archive,proof:proof,appId:seed.id)
            guard !Task.isCancelled,personalTicket == ticket,personalScope == target,personalViewScope == target else { return }
            personalActivity = value
            personalError = false
        } catch {
            if !Task.isCancelled,personalTicket == ticket,personalScope == target,personalViewScope == target { personalError = true }
        }
    }

    @MainActor private func loadPlayers() async {
        let scope=deckScope
        guard !readingPlayers || playersRequest?.scope != scope else { return }
        let request=ScopedRequest(scope:scope)
        if playersRequest?.scope != scope {activity=nil}
        playersRequest=request;readingPlayers=true;playersFailed=false
        defer { if playersRequest==request {readingPlayers=false} }
        do {
            let value = try await MarketService.activity(seed.id,base:base,key:key,archive:archive,proof:proof)
            guard !Task.isCancelled,request.accepts(playersRequest,scope:deckScope) else {return}
            guard value.appid==seed.id else {throw SteamStore.Failure.invalid}
            activity=value;playersFailed=false
        } catch {
            if !Task.isCancelled,request.accepts(playersRequest,scope:deckScope) {activity?.stale=true;playersFailed=true}
        }
    }

    @MainActor private func loadRecent() async {
        let scope=deckScope
        guard !readingRating || ratingRequest?.scope != scope else {return}
        let request=ScopedRequest(scope:scope)
        if ratingRequest?.scope != scope {
            rating=nil;recentRating=nil;ratingChecked=nil;ratingStale=false;recentStale=false
        }
        ratingRequest=request;readingRating=true
        defer {if ratingRequest==request {readingRating=false}}
        do {
            let result=try await SteamStore.reviews(seed.id,"all",0,"*",limit:1,gateway:gateway)
            guard !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) else {return}
            rating=result;ratingChecked=result.checked;ratingStale=false
        } catch {if !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) {ratingStale=true}}
        guard !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) else {return}
        do {
            let recent=try await SteamStore.reviews(seed.id,"all",1,"*",days:30,limit:1,gateway:gateway)
            guard !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) else {return}
            recentRating=recent;recentStale=false
        } catch {if !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) {recentStale=true}}
    }

    private func rate(_ page: OpinionPage?) -> String {
        guard let page, let count = page.count,let positive = page.positive,
              count > 0, positive >= 0,positive <= count else { return "—" }
        return (Double(positive)/Double(count)).formatted(.percent.precision(.fractionLength(0)))
    }

    @MainActor private func loadDetail() async {
        let scope=deckScope
        let request=ScopedRequest(scope:scope)
        if detailScope != scope { detail=nil;detailScope=scope;failed=false }
        detailRequest=request;detailLoading=true
        defer { if detailRequest==request { detailLoading=false } }
        do {
            let result = try await SteamStore.details(seed.id,region:region,gateway:gateway)
            guard !Task.isCancelled,request.accepts(detailRequest,scope:deckScope) else { return }
            guard result.id==seed.id else {throw SteamStore.Failure.invalid}
            detail=result;failed=false
            if !result.genres.isEmpty { receiveGenres?(result.genres) }
        } catch {
            guard !Task.isCancelled,request.accepts(detailRequest,scope:deckScope) else { return }
            failed=true
        }
    }

    @MainActor private func loadDeck() async {
        let scope=deckScope
        let request=ScopedRequest(scope:scope)
        if deckRequest?.scope != scope {deckReport=nil;deckFailed=false}
        deckRequest=request;deckLoading=true
        defer {if deckRequest==request {deckLoading=false}}
        do {
            let result=try await SteamStore.deck(seed.id,region:region,gateway:gateway)
            guard !Task.isCancelled,request.accepts(deckRequest,scope:deckScope) else {return}
            deckReport=result;deckFailed=false
        }catch {
            guard !Task.isCancelled,request.accepts(deckRequest,scope:deckScope) else {return}
            deckFailed=true
        }
    }

    private var deckStatus:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                LabeledContent("Steam Deck",value:visibleDeck?.label ?? (deckLoading ? "读取中":"未知"))
                if deckFailed {
                    Button {Task{await loadDeck()}} label:{Image(systemName:"arrow.clockwise")}
                        .buttonStyle(.borderless).accessibilityLabel("重试兼容报告").disabled(deckLoading)
                }
            }.font(.subheadline)
            if let checked=visibleDeck?.checked {
                Text("Steam 商店报告 · "+(deckFailed ? "上次成功 ":"更新于 ")+checked.formatted(date:.abbreviated,time:.shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }else if deckFailed {
                Text("兼容报告暂不可用，不代表不支持").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var automaticReviews: some View {
        if let cursor = reviewPages.next, reviewsLoadedScope==reviewScope, !reading, issue.isEmpty {
            let token = ticket
            let filter = reviewScope
            Color.clear.frame(height:1).id(token).onAppear {
                Task { @MainActor in
                    guard tab == "评测", token == ticket, filter == reviewScope, reviewsLoadedScope==filter, issue.isEmpty,
                          !reading, reviewPages.canRequest(cursor) else { return }
                    await loadReviews(append:true)
                }
            }.accessibilityHidden(true)
        }
    }

    @MainActor private func loadReviews(append:Bool = false) async {
        let filter=reviewScope
        guard !append || (reviewsLoadedScope==filter && !reading && reviewPages.next != nil) else { return }
        if reviewsLoadedScope != filter {page=OpinionPage();updated=nil;expanded.removeAll();reviewPages=PageWindow()}
        retryReviews = append
        let current = UUID()
        ticket = current
        let cursor = append ? reviewPages.next ?? "*" : "*"
        reading = true
        issue = ""
        defer { if ticket == current { reading = false } }
        do {
            let result = try await SteamStore.reviews(seed.id,language,order,cursor,reviewType:reviewType,gateway:gateway)
            guard current == ticket,reviewScope == filter,!Task.isCancelled else { return }
            var seen = Set(append ? page.entries.map(\.id) : [])
            let unique = result.entries.filter { seen.insert($0.id).inserted }
            if append {
                page.entries.append(contentsOf:unique)
                page.cursor = result.cursor
            } else {
                page = result

                page.entries = unique
                updated = result.checked
                expanded.removeAll()
            }
            reviewsLoadedScope=filter
            if !append { reviewPages = PageWindow() }
            reviewPages.receive(cursor,next:result.cursor.flatMap { $0.isEmpty ? nil : $0 },added:unique.count)
        } catch {
            guard ticket == current, reviewScope == filter, !Task.isCancelled else { return }
            issue = (error as? SteamStore.Failure) == .throttled ? "Steam 请求较多，请稍后再试" : "评测暂时无法加载"
        }
    }

    @MainActor private func refreshReviewsIfVisible() async {
        if tab=="评测" {await loadReviews()}
    }

    @State private var picture=0
    private var gallery:some View {
        let pictures=game.galleryPictures
        return VStack(spacing:7) {
            TabView(selection:$picture) {
                ForEach(pictures.indices,id:\.self) { i in
                    if i==0 {
                        GameCover(title:game.name,source:game.header,steam:game.id).tag(i)
                    } else {
                        StoreArt(address:pictures[i],ratio:1.78).tag(i)
                    }
                }
            }.tabViewStyle(.page(indexDisplayMode:.never)).aspectRatio(1.86,contentMode:.fit)
             .overlay(alignment:.topTrailing) {
                 Text("\(picture+1) / \(pictures.count)").font(.caption2.monospacedDigit().bold()).padding(6)
                     .foregroundStyle(.white).background(.black.opacity(0.6),in:Capsule()).padding(10)
             }
            if pictures.count>1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) {
                        LazyHStack(spacing:6) {
                            ForEach(pictures.indices,id:\.self) { i in
                                Button {picture=i} label:{
                                    StoreArt(address:pictures[i],ratio:1.8).frame(width:71).clipShape(.rect(cornerRadius:5))
                                        .overlay {RoundedRectangle(cornerRadius:5).stroke(picture==i ? accent:.clear,lineWidth:3)}
                                }.id(i).accessibilityLabel("图片 "+String(i+1))
                            }
                        }.padding(.vertical,2)
                    }.onChange(of:picture) {_,i in proxy.scrollTo(i,anchor:.center)}
                }
            }
        }.onChange(of:pictures){_,next in if picture>=next.count {picture=0}}
    }
    private var summary:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("玩家评测").font(.headline)
                Spacer()
                if reviewsLoadedScope==reviewScope,let updated { Text("读取于 "+updated.formatted(date:.omitted,time:.shortened)).font(.caption).foregroundStyle(.secondary) }
                Button {Task {await loadReviews()}} label:{Image(systemName:"arrow.clockwise")}.disabled(reading).accessibilityLabel("刷新评测")
            }
            HStack {
                Picker("语言",selection:$language) {
                    Text("全部语言").tag("all")
                    Text("简体中文").tag("schinese")
                }.labelsHidden()
                Spacer()
                Picker("排序",selection:$order) {
                    Text("有帮助").tag(0)
                    Text("最新").tag(1)
                }.pickerStyle(.segmented).frame(maxWidth:166)
            }
            Picker("评测类型",selection:$reviewType) {
                Text("全部").tag(0)
                Text("好评").tag(1)
                Text("差评").tag(2)
            }.pickerStyle(.segmented)
            if let count = visiblePage.count,count > 0,let likes = visiblePage.positive,likes >= 0,likes <= count {
                let ratio = Double(likes)/Double(count)
                HStack {
                    Text(ratio.formatted(.percent.precision(.fractionLength(1)))).font(.title.bold()).foregroundStyle(accent)
                    VStack(alignment:.leading) {
                        Text(visiblePage.label ?? "好评率").bold()
                        Text("\(count.formatted()) 条 Steam 购买评测").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ProgressView(value:ratio).tint(accent)
            }
        }
    }

    private func review(_ row:SteamOpinion) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(row.positive ? "推荐" : "不推荐",systemImage:row.positive ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    .font(.subheadline.bold()).foregroundStyle(row.positive ? accent : Color.orange)
                Spacer()
                if let value = row.created { Text(Date(timeIntervalSince1970:Double(value)),style:.date).font(.caption).foregroundStyle(.secondary) }
            }
            Text(verbatim:row.text).font(.subheadline).lineSpacing(4).lineLimit(expanded.contains(row.id) ? nil : 5).textSelection(.enabled)
            HStack {
                if let minutes = row.minutes { Text(String(format:"评测时 %.1f 小时",Double(minutes)/60)) }
                if let votes = row.helpful { Text("· \(votes) 人觉得有用") }
                Spacer()
                Button(expanded.contains(row.id) ? "收起" : "全文") {
                    if !expanded.insert(row.id).inserted { expanded.remove(row.id) }
                }
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
        }
    }

    private func infoPage<T:View>(_ title:String,@ViewBuilder content:()->T) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15,content:content).frame(maxWidth:.infinity,alignment:.leading).padding(16)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:title))
    }
    private func nextLabel(_ title:String,_ icon:String) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).foregroundStyle(accent).frame(width:24)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            Spacer()
            Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,13)
    }
    private func contentPanel<T:View>(@ViewBuilder content:()->T) -> some View {
        VStack(alignment:.leading,spacing:PlayLogUI.small,content:content)
            .modifier(PlayLogCard())
    }
    private var publicAchievementLink:some View {
        NavigationLink {
            SteamPublicAchievementsPage(appID:game.id)
        } label:{
            nextLabel(game.achievementTotal.map{"游戏成就 · \($0) 项"} ?? "游戏成就","trophy")
                .modifier(PlayLogCard(inset:PlayLogUI.small))
        }.buttonStyle(.plain).accessibilityIdentifier("detail.public.achievements")
    }
    private var externalLinks: some View {
        VStack(alignment:.leading,spacing:0) {
            NavigationLink {
                StoreCollectionScreen(parent:game,expansion:false,entries:entries,base:base,key:key,region:region)
            } label:{nextLabel("类似游戏","square.stack")}
            if !game.dlc.isEmpty {
                Divider()
                NavigationLink {
                    StoreCollectionScreen(parent:game,expansion:true,entries:entries,base:base,key:key,region:region)
                } label:{nextLabel("DLC 与扩展 · \(game.dlc.count) 项","square.on.square")}
            }
            Divider()
            Link(destination:URL(string:"https://steamdb.info/app/\(game.id)/")!) { nextLabel("SteamDB 更多数据","arrow.up.right") }
        }
    }
    private var overview: some View {
        VStack(alignment:.leading,spacing:14) {
            PlayLogDetailMetrics(values:[
                (visibleActivity?.countLabel ?? "—","当前在线 · Steam"),
                (rate(visibleRating),"Steam 总体好评率"),
                (rate(visibleRecentRating),"近30天评测好评率"),
                (visibleActivity?.peak24.map{$0.formatted()} ?? "—","24小时采样峰值")
            ])
            publicAchievementLink
            HStack {
                Text(visibleActivity?.freshness ?? (readingPlayers ? "正在读取在线人数" : playersFailed ? "在线人数暂不可用":"在线人数未读取")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("刷新") { Task { await loadPlayers();await loadRecent() } }.font(.caption).disabled(readingPlayers || readingRating)
            }
            VStack(alignment:.leading,spacing:2) {
                Text(visibleRatingChecked.map{(ratingStale ? "总体 · 上次成功 ":"总体 · 更新于 ")+$0.formatted(date:.omitted,time:.shortened)} ?? "总体评测暂未获取")
                Text(visibleRecentRating?.checked.map{(recentStale ? "近30天 · 上次成功 ":"近30天 · 更新于 ")+$0.formatted(date:.omitted,time:.shortened)} ?? "近30天评测暂未获取")
            }.font(.caption).foregroundStyle(.secondary)
            contentPanel {
                HStack {
                    PlayLogSectionHeading(title:"游戏简介")
                    Spacer()
                    NavigationLink("全文 ›") {
                        infoPage("游戏简介") { Text(verbatim:game.fullDescription.isEmpty ? (game.description.isEmpty ? "暂无简介" : game.description) : game.fullDescription).font(.body).lineSpacing(5).textSelection(.enabled) }
                    }.font(.subheadline)
                }
                Text(verbatim:game.description.isEmpty ? "Steam 暂未提供简介" : game.description).font(.subheadline).lineSpacing(4)
                Divider()
                ForEach(game.metadata.indices,id:\.self) { index in
                    LabeledContent(game.metadata[index].0,value:game.metadata[index].1).font(.subheadline)
                }
                if !game.systems.isEmpty { LabeledContent("支持系统",value:game.systems.joined(separator:" / ")).font(.subheadline) }
                if let coming=game.comingSoon { LabeledContent("发售状态",value:coming ? "即将推出" : "已发行").font(.subheadline) }
                LabeledContent("游戏模式",value:game.capabilities.isEmpty ? "Steam 未标注" : game.capabilities.joined(separator:" · ")).font(.subheadline)
                if game.productType=="dlc" {
                    LabeledContent("商品类型",value:"DLC / 扩展").font(.subheadline)
                    if let parent=game.parentAppID {
                        NavigationLink {
                            AnyView(SteamDetail(seed:StoreItem(id:parent,name:"本体游戏"),entries:entries,base:base,key:key,shopRegion:region))
                        } label:{nextLabel("查看本体游戏","gamecontroller")}
                    }
                }else{deckStatus}

            }
            contentPanel {
                VStack(spacing:0) {
                    NavigationLink {
                        infoPage("游戏特性") {
                            Text("游戏功能").font(.headline)
                            if game.features.isEmpty { Text("Steam 未提供特性").foregroundStyle(.secondary) }
                            ForEach(Array(game.features.enumerated()),id:\.offset) { _,value in
                                Label(value,systemImage:"checkmark.circle").font(.subheadline).foregroundStyle(.primary)
                            }
                            Divider()
                            Text("支持语言").font(.headline)
                            Text(verbatim:game.languages.isEmpty ? "Steam 未提供语言信息" : game.languages).font(.subheadline)
                            Text("商店未标注的功能不能据此判断一定不支持；在线多人也不代表单人必须联网。").font(.caption).foregroundStyle(.secondary)
                        }
                    } label: { nextLabel("游戏特性与语言","checkmark.seal") }
                    Divider()
                    NavigationLink {
                        infoPage("系统配置") {
                            if game.requirements.isEmpty { Text("Steam 暂未提供配置").foregroundStyle(.secondary) }
                            ForEach(game.requirements.indices,id:\.self) { index in
                                Text(game.requirements[index].0).font(.headline)
                                Text(verbatim:game.requirements[index].1).font(.subheadline).lineSpacing(3).textSelection(.enabled)
                                Divider()
                            }
                        }
                    } label: { nextLabel("系统配置","desktopcomputer") }
                    Divider()
                    NavigationLink { GameNewsView(id:game.id,base:base,key:key) } label: { nextLabel("游戏公告","newspaper") }
                    Divider()
                    externalLinks
                }
            }
        }
    }
    private var market: some View {
        VStack(alignment:.leading,spacing:PlayLogUI.standard) {
            publicAchievementLink
            contentPanel { MarketTrend(activity:visibleActivity,base:base);Button("刷新在线人数") { Task { await loadPlayers() } }.font(.subheadline).disabled(readingPlayers) }
            contentPanel {
                Text("其他指标").font(.headline)
                PlayLogDetailMetrics(values:[
                    (game.achievementTotal.map{$0.formatted()} ?? "—","Steam 成就数"),
                    (game.metacritic.map{"\($0)/100"} ?? "—","Metacritic"),
                    (visibleRating?.count.map{$0.formatted()} ?? "—","Steam 购买评测数"),
                    (rate(visibleRating),"Steam 好评率")
                ])
                if let checked=game.checked { Text("商店资料更新于 "+checked.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary) }
                externalLinks
            }
        }
    }

    private var personal: some View {
        VStack(alignment:.leading,spacing:16) {
            if owned.isEmpty && sessions.isEmpty {
                ContentUnavailableView("尚未入库",systemImage:"books.vertical",description:Text("登录 Steam 同步游戏库后，可在这里查看个人数据。"))
            } else {
                PlayLogDetailMetrics(values:[(duration(sessions),"PlayLog 记录"),(String(sessions.count),"游玩场次")])
                if let last = sessions.max(by:{ $0.end < $1.end }) {
                    LabeledContent("最近记录",value:Date(timeIntervalSince1970:Double(last.end)).formatted())
                }
                if !owned.isEmpty {
                    Text("Steam 平台游玩数据").font(.headline)
                    let index = personalScope == personalViewScope ? SteamActivityService.index(personalActivity) : [:]
                    ForEach(owned) { version in
                        SteamPlatformActivityCard(row:version,observation:index[version.account ?? ""]?[version.appId ?? ""])
                    }
                    if personalError && personalScope == personalViewScope {
                        Text("平台活动暂时无法刷新，可下拉重试。").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("平台累计与本地场次可能重叠，不直接相加。").font(.caption).foregroundStyle(.secondary)
                }
                let steam = owned.filter { ($0.account ?? "").range(of:"^[0-9]{17}$",options:.regularExpression) != nil }
                if let base,!steam.isEmpty { SteamAchievements(base:base,key:key,versions:steam) }
                if !sessions.isEmpty {
                    Text("最近游玩").font(.headline)
                    ForEach(Array(sessions.sorted { $0.end > $1.end }.prefix(10))) { row in
                        LabeledContent(row.date.formatted(date:.abbreviated,time:.shortened),value:duration([row])).font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder private var detailHeading: some View {
        if catalogPlatform != "Steam" {
            Label(catalogPlatform+" · Steam 公共资料",systemImage:"link").font(.caption).foregroundStyle(.secondary)
        }
        HStack(alignment:.firstTextBaseline) {
            Text(game.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer(minLength:PlayLogUI.tiny)
            if !owned.isEmpty { Label("已入库",systemImage:"checkmark.circle.fill").font(.caption.bold()).foregroundStyle(accent) }
        }
    }

    @ViewBuilder private var storeQuote: some View {
        contentPanel {
            HStack {
                Text("Steam · "+(SteamStore.regions[region] ?? region)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if detailLoading {ProgressView().controlSize(.small).accessibilityLabel("更新商店资料")}
                if failed && confirmedDetail != nil {Text("上次成功报价").font(.caption2).foregroundStyle(.secondary)}
            }
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.center,spacing:PlayLogUI.small) {
                    PriceLine(game:game,prominent:true)
                    Spacer(minLength:PlayLogUI.tight)
                    Link(destination:game.link) {Label("查看商店",systemImage:"arrow.up.right.square")}
                        .buttonStyle(.borderedProminent)
                }
                VStack(alignment:.leading,spacing:PlayLogUI.small) {
                    PriceLine(game:game,prominent:true)
                    Link(destination:game.link) {Label("查看商店",systemImage:"arrow.up.right.square")}
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder private var detailTags: some View {
        let tags = Array(((game.genres.isEmpty ? game.searchTags:game.genres)+game.capabilities).prefix(6))
        if !tags.isEmpty {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    ForEach(Array(tags.enumerated()),id:\.offset) { _,tag in
                        Text(tag).font(.caption.weight(.medium)).padding(.horizontal,9).padding(.vertical,5)
                            .background(Color.secondary.opacity(0.08),in:.rect(cornerRadius:6))
                    }
                }
            }
        }
    }

    @ViewBuilder private var detailSelection: some View {
        if failed { Button("商店资料读取失败 · 重试") { Task { await loadDetail() } } }
        Picker("游戏详情",selection:$tab) {
            ForEach(["概览","数据","评测","我的数据"],id:\.self) { Text($0).tag($0) }
        }.pickerStyle(.segmented)
        if tab == "概览" || tab == "数据" {
            PriceWatchPanel(game:game,region:region,base:base,key:key,confirmed:confirmedDetail != nil,compact:tab=="概览")
        }
        if tab == "概览" { overview }
        if tab == "数据" { market }
        if tab == "我的数据" { personal }
        if tab == "评测" { summary }
    }

    @ViewBuilder private var reviewRows: some View {
        if tab == "评测" {
            ForEach(Array(visiblePage.entries.enumerated()),id:\.element.id) { index,row in
                review(row).padding(.horizontal).overlay {
                    if index == max(0,visiblePage.entries.count-3) { automaticReviews }
                }
            }
            Group {
                if reading { ProgressView() }
                else if !issue.isEmpty { Button(issue+" · 重试") { Task { await loadReviews(append:retryReviews) } } }
                else if visiblePage.entries.isEmpty { Text("当前条件下暂无评测").foregroundStyle(.secondary) }
                else if reviewPages.next != nil { automaticReviews }
            }.frame(maxWidth:.infinity)
        }
    }

    private var detailScroll: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:visualStyle.gap) {
                gallery.clipShape(.rect(cornerRadius:visualStyle.radius)).padding(.horizontal,PlayLogUI.pageMargin)
                VStack(alignment:.leading,spacing:12) {
                    detailHeading
                    storeQuote
                    detailTags
                    detailSelection
                }.padding(.horizontal,PlayLogUI.pageMargin)
                reviewRows
            }.padding(.top,PlayLogUI.tight).padding(.bottom,PlayLogUI.section)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏详情"))
         .toolbar { ShareLink(item:game.link) }
    }

    var body: some View {
        detailScroll
         .task(id:deckScope) { await loadDetail() }
         .task(id:deckScope) {await loadDeck()}
         .task(id:pollingScope) {
            guard scene == .active else {return}
            while !Task.isCancelled {
                await loadRecent()
                do {try await Task.sleep(for:.seconds(600))} catch {break}
            }
         }
         .task(id:pollingScope) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                await loadPlayers()
                do { try await Task.sleep(for:.seconds(90)) } catch { break }
            }
         }
         .task(id:[tab]+reviewScope) {
            guard tab=="评测" else {return}
            await loadReviews()
         }
         .task(id:[tab]+personalViewScope) { if tab == "我的数据" { await loadPersonal() } }
         .refreshable {
            async let a: Void = refreshReviewsIfVisible()
            async let b: Void = loadDetail()
            async let c: Void = loadPlayers()
            async let d: Void = loadRecent()
            async let e: Void = loadDeck()
            _ = await (a,b,c,d,e)
            if tab == "我的数据" { await loadPersonal() }
         }
    }
}


/// Search is a separate route. Unknown years/ratings are not silently treated
/// as matching a filter; pagination exposes further results.
struct StoreSearchScreen:View {
    let entries:[Session]
    let base:URL?
    let key:String
    let region:String
    @State private var query=""
    @State private var localOnly = false
    @State private var year=0
    @State private var genre=""
    @State private var positive=0
    @State private var hits=[StoreSearch.Hit]()
    @State private var pages=PageWindow<Int>()
    @State private var loadedCriteria:[String]?
    @State private var retryMore=false
    @State private var loading=false
    @State private var issue=""
    @State private var ticket=UUID()
    @FocusState private var searching:Bool
    private var term:String? {StoreSearch.nonemptyQuery(query)}
    private var criteria: [String] {
        if localOnly { return ["owned", term ?? ""] }
        return ["store",term ?? "",String(year),genre,String(positive),region]
    }
    private var hasFilters:Bool {year != 0 || !genre.isEmpty || positive != 0}
    private var matching:[StoreSearch.Hit] {
        guard term != nil,loadedCriteria==criteria else {return []}
        return localOnly ? hits : hits.filter(matches)
    }
    private func matches(_ hit:StoreSearch.Hit)->Bool {
        (year==0 || hit.year==year) && (positive==0 || (hit.positivePercent ?? -1)>=positive)
    }
    @ViewBuilder private var automaticPage:some View {
        if let offset=pages.next,!loading,issue.isEmpty,!pages.paused,loadedCriteria==criteria {
            let token=ticket,scope=criteria
            Color.clear.frame(height:1).id(token).onAppear {
                Task { @MainActor in
                    guard token==ticket,scope==criteria,loadedCriteria==scope,!loading,
                          issue.isEmpty,pages.canRequest(offset) else {return}
                    await load(more:true)
                }
            }.accessibilityHidden(true)
        }
    }
    @MainActor private func load(more:Bool=false) async {
        guard let term else {
            ticket=UUID();loading=false;issue="";hits=[];loadedCriteria=nil;pages=PageWindow();retryMore=false
            return
        }
        if more {
            guard !loading,loadedCriteria==criteria,let offset=pages.next,pages.canRequest(offset) else {return}
        }
        let active=UUID(),scope=criteria
        let start=more ? pages.next ?? 0:0
        let tag=StoreSearch.genreTags[genre]
        ticket=active;loading=true;issue="";retryMore=more
        if !more {
            if loadedCriteria != scope {hits=[];loadedCriteria=nil}
            pages=PageWindow()
        }
        if localOnly {
            let snapshot = entries
            let search = Task.detached(priority: .userInitiated) {
                let products = snapshot.compactMap { row -> StoreSearch.Hit? in
                    guard let id = row.ownedSteamID else { return nil }
                    return StoreSearch.Hit(id: id, name: row.title, price: nil, image: row.cover)
                }
                return StoreSearch.localMatches(products, query: term)
            }
            let result = await withTaskCancellationHandler(operation: { await search.value },
                                                           onCancel: { search.cancel() })
            guard ticket == active, scope == criteria, !Task.isCancelled else { return }
            hits = result
            loadedCriteria = scope
            loading = false
            return
        }
        let deadline=Task { @MainActor in
            do {try await Task.sleep(for:.seconds(22))}catch{return}
            guard ticket==active,scope==criteria else {return}
            GameDiagnostics.shared.record(.storeFailed)
            ticket=UUID();loading=false;issue="搜索超时"
        }
        defer {deadline.cancel();if ticket==active {loading=false}}
        do {
            if !more {try await Task.sleep(for:.milliseconds(350))}
            try Task.checkCancellation()
            let result=try await StoreSearch.page(board:"热销",query:term,region:region,start:start,tag:tag)
            guard !Task.isCancelled,ticket==active,scope==criteria else {return}
            let previous=more ? hits : []
            var ids=Set(previous.map(\.id))
            let added=result.hits.filter{ids.insert($0.id).inserted}
            hits=previous+added
            loadedCriteria=scope
            pages.receive(start,next:result.next.flatMap{$0>start ? $0:nil},added:added.count,
                          visibleGrowth:added.contains(where:matches))
        }catch {
            guard !Task.isCancelled,ticket==active,scope==criteria else {return}
            GameDiagnostics.shared.record(.storeFailed)
            issue="暂时无法读取搜索结果"
        }
    }
    private var searchField:some View {
        HStack(spacing:PlayLogUI.tight) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(localOnly ? "游戏名称、别名或商品 ID" : "游戏名称或别名",text:$query).focused($searching)
                .submitLabel(.search).autocorrectionDisabled().accessibilityIdentifier("search.query")
                .onSubmit{searching=false}
            if !query.isEmpty {
                Button {query=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                    .accessibilityLabel("清除搜索").buttonStyle(.plain)
            }
        }.padding(PlayLogUI.small).frame(minHeight:PlayLogUI.touchTarget)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:.rect(cornerRadius:PlayLogUI.compactRadius))
    }
    private var filterBar:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:PlayLogUI.tight) {
                Menu {
                    Picker("发行年份",selection:$year) {
                        Text("不限").tag(0)
                        ForEach((1980...Calendar.current.component(.year,from:.now)).reversed(),id:\.self){Text(String($0)).tag($0)}
                    }
                } label:{Label(year==0 ? "年份":String(year),systemImage:"calendar")}
                    .accessibilityIdentifier("search.year")
                Menu {
                    Picker("游戏类型",selection:$genre) {
                        Text("不限").tag("")
                        ForEach(StoreSearch.genreTags.keys.sorted(),id:\.self){Text($0).tag($0)}
                    }
                } label:{Label(genre.isEmpty ? "类型":genre,systemImage:"square.grid.2x2")}
                    .accessibilityIdentifier("search.genre")
                Menu {
                    Picker("最低好评率",selection:$positive) {
                        Text("不限").tag(0)
                        ForEach([50,70,80,90,95],id:\.self){Text("\($0)%").tag($0)}
                    }
                } label:{Label(positive==0 ? "好评率":"≥ \(positive)%",systemImage:"hand.thumbsup")}
                    .accessibilityIdentifier("search.rating")
                if hasFilters {Button("清除"){year=0;genre="";positive=0}}
            }.font(.subheadline.weight(.medium)).buttonStyle(.bordered)
              .controlSize(.regular).frame(minHeight:PlayLogUI.touchTarget)
        }.accessibilityIdentifier("search.filters")
    }
    var body:some View {
        let ownedIDs=Set(entries.compactMap(\.ownedSteamID))
        VStack(spacing:PlayLogUI.tight) {
            VStack(alignment:.leading,spacing:PlayLogUI.tiny) {
                Picker("搜索范围", selection: $localOnly) {
                    Text("Steam 商店").tag(false)
                    Text("Steam 已入库").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("search.scope")
                searchField
                if !localOnly { filterBar }
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.top,PlayLogUI.tight)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:PlayLogUI.standard) {
                    if term==nil {
                        ContentUnavailableView("搜索游戏",systemImage:"magnifyingglass",description:Text("输入游戏名称或别名"))
                            .accessibilityIdentifier("search.empty")
                    }else {
                        ForEach(matching,id:\.id) { hit in
                            let item=SteamStore.searchItem(hit)
                            NavigationLink {
                                SteamDetail(seed:item,entries:entries,base:base,key:key,shopRegion:region)
                            } label: {
                                if localOnly {
                                    // A local query doesn't download covers or contact
                                    // the storefront. The detail link explicitly does.
                                    HStack(spacing: PlayLogUI.small) {
                                        Label(hit.name, systemImage: "gamecontroller")
                                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        Text("商店详情").font(.caption).foregroundStyle(.secondary)
                                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary)
                                    }.frame(minHeight: PlayLogUI.touchTarget).contentShape(Rectangle())
                                } else {
                                    DiscoverTile(item:item,row:true,isOwned:ownedIDs.contains(hit.id))
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("search.result")
                            Divider()
                        }
                        if loading {
                            HStack {
                                ProgressView("正在搜索")
                                Spacer()
                                Button("停止"){ticket=UUID();loading=false;issue="已停止搜索"}
                            }
                        }else if !issue.isEmpty {
                            Button(issue+" · 重试"){Task{await load(more:retryMore)}}
                        }else if pages.paused {
                            Button("继续查找符合筛选的游戏") {
                                pages.filtersChanged()
                                Task { await load(more: true) }
                            }
                            if hasFilters {Button("清除筛选"){year=0;genre="";positive=0}}
                        }else if pages.next != nil {automaticPage}
                        else if loadedCriteria==criteria && matching.isEmpty {
                            ContentUnavailableView(localOnly ? "已入库的 Steam 游戏中没有匹配项" : "没有匹配游戏",systemImage:"magnifyingglass")
                        }
                    }
                }.padding(PlayLogUI.pageMargin)
            }.scrollDismissesKeyboard(.interactively)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"搜索游戏"))
         .task(id:criteria){await load()}
         .onDisappear {ticket=UUID();loading=false}
    }
}

struct StoreCollectionScreen:View {
    let parent:StoreItem
    let expansion:Bool
    let entries:[Session]
    let base:URL?
    let key:String
    let region:String
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @State private var games=[StoreItem]()
    @State private var pages=PageWindow<Int>()
    @State private var firstPage=true
    @State private var finished=false
    @State private var ticket=UUID()
    @State private var loading=false
    @State private var issue=""
    private var title:String {expansion ? "DLC 与扩展":"类似游戏"}
    private var gateway:SteamStore.Gateway? {base.map{SteamStore.Gateway(base:$0,key:key,archive:archive,proof:proof)}}
    @MainActor private func load() async {
        guard !loading,!finished,(firstPage || pages.next.map({pages.canRequest($0)})==true) else {return}
        let cursor=firstPage ? 0 : pages.next ?? 0
        let active=UUID()
        ticket=active;loading=true;issue=""
        defer{if ticket==active {loading=false}}
        do {
            var incoming=[StoreItem]()
            var next:Int?
            if expansion {
                let ids=Array(Set(parent.dlc.filter{$0>0 && $0 != parent.id})).sorted()
                for id in ids.dropFirst(cursor).prefix(12) {
                    guard ticket==active else {return}
                    try Task.checkCancellation()
                    do {
                        let item=try await SteamStore.details(id,region:region,gateway:gateway)
                        try Task.checkCancellation()
                        incoming.append(item)
                    }catch {
                        try Task.checkCancellation()
                        // Keep the real product ID visible and navigable even when
                        // one DLC is unavailable in this region or the store fails.
                        incoming.append(StoreItem(id:id,name:"DLC · \(id) · 资料待加载"))
                    }
                }
                let end=cursor+incoming.count
                next=end<ids.count ? end:nil
            }else{
                guard let tag=StoreSearch.tag(parent.genres) else {
                    issue="未获取到可用于匹配的游戏类型";finished=true;return
                }
                let page=try await StoreSearch.page(board:"热销",query:"",region:region,start:cursor,tag:tag)
                try Task.checkCancellation()
                incoming=page.hits.map(SteamStore.searchItem)
                next=page.next
            }
            guard !Task.isCancelled,ticket==active else {return}
            var seen=Set(games.map(\.id));seen.insert(parent.id)
            let added=incoming.filter{seen.insert($0.id).inserted}
            games += added
            pages.receive(cursor,next:next.flatMap{$0>cursor ? $0:nil},added:added.count)
            firstPage=false;finished=pages.next==nil
        }catch{if !Task.isCancelled,ticket==active{issue="部分数据暂未加载，已保留结果"}}
    }
    @ViewBuilder private var automaticPage:some View {
        if let offset=pages.next,!loading,issue.isEmpty,!finished {
            let token=ticket
            Color.clear.frame(height:1).id(token).onAppear {
                Task { @MainActor in
                    guard token==ticket,!loading,issue.isEmpty,pages.canRequest(offset) else {return}
                    await load()
                }
            }.accessibilityHidden(true)
        }
    }
    var body:some View {
        let ownedIDs=Set(entries.compactMap(\.ownedSteamID))
        List {
            if !expansion {Text("按同类型的 Steam 游戏查找，并非官方推荐。").font(.caption).foregroundStyle(.secondary)}
            ForEach(games) {game in
                NavigationLink {
                    AnyView(SteamDetail(seed:game,entries:entries,base:base,key:key,shopRegion:region))
                } label:{DiscoverTile(item:game,row:true,isOwned:ownedIDs.contains(game.id))}
            }
            if loading {ProgressView()}
            else if !issue.isEmpty {Button(issue){Task{await load()}}.disabled(finished)}
            else if !finished {automaticPage}
            else if games.isEmpty {Text("暂无可显示的内容").foregroundStyle(.secondary)}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:title))
         .task{if firstPage {await load()}}
         .onDisappear {ticket=UUID();loading=false}
    }
}
