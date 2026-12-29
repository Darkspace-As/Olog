import SwiftUI
import AVKit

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
            Text(original).strikethrough().foregroundStyle(.secondary).font(PlayLogUI.secondaryFont)
        }
        if let discount=game.displayDiscount {
            Text("−\(discount)%").font(.caption.weight(.semibold)).monospacedDigit()
                .padding(.horizontal,PlayLogUI.tight).padding(.vertical,PlayLogUI.tiny)
                .foregroundStyle(.white).background(Color(red:0.02,green:0.44,blue:0.32),in:.rect(cornerRadius:5))
        }
    }
    private var current: some View {
        Text(game.price ?? "价格未获取").font(prominent ? .title3.bold():PlayLogUI.itemTitle)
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

extension Session {
    var ownedSteamID: Int? {
        guard deleted != true, kind == "library", platform == "Steam",
              let appId, let id = Int(appId), String(id) == appId,
              (1...Int(UInt32.max)).contains(id) else { return nil }
        return id
    }
}

private struct OwnershipRequest:Equatable {
    let rows:[Session],groups:[GameGroup],links:Data,scope:String?
    func resolve()->[Int:[Session]] {
        guard let scope else {return [:]}
        let index=CatalogueVersionIndex((try? AccountLedger(scope:scope).read().accounts) ?? [])
        return DiscoveryFeed.versions(rows,scope:scope,links:links,groups:groups,index:index)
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
    @EnvironmentObject private var versionGroups:GameGroupsModel
    @AppStorage("playlog.catalogue.gog.links.v1") private var matches=Data()
    @State private var mappedVersions=[Int:[Session]]()
    @State private var ownershipSnapshot:OwnershipRequest?
    private var matchesForScope:[Int:[Session]] {
        ownershipSnapshot==ownershipRequest ? mappedVersions:[:]
    }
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
    @State private var artRetry=Date.distantPast
    @State private var boardTop = 0
    @State private var platform: LibrarySite = .steam
    private var context: GameContext { GameContext(rows: entries, base: base, key: key, archive: archive) }
    private var requestKey: [String] { [region] + StoreRequestScope.connection(base: base, key: key, archive: archive) }
    private var visibleGroups: [String:[StoreItem]] { resultsScope == requestKey ? groups : [:] }
    @State private var featuredID:Int?
    @State private var viewed=Set<Int>()
    @State private var online=[Int:Int]()
    // Capture at refresh so going back from detail never moves the carousel.
    @MainActor private func popularity(_ products:[StoreItem],scope:[String],token:UUID) async {
        let ids=products.prefix(6).map(\.id)
        guard base==nil,!ids.isEmpty else {return}
        var live=[Int:Int]()
        for offset in stride(from:0,to:ids.count,by:2) {
            guard !Task.isCancelled,ticket==token,requestKey==scope else {return}
            await withTaskGroup(of:(Int,Int?).self) { group in
                for id in ids.dropFirst(offset).prefix(2) {
                    group.addTask {(id,try? await SteamStore.players(id))}
                }
                for await (id,count) in group {live[id]=count}
            }
        }
        guard !Task.isCancelled,ticket==token,requestKey==scope else {return}
        // Apply new observations at the next refresh, not while reading a game.
        UserDefaults.standard.set(live.map{[$0.key,$0.value]},forKey:"playlog.discovery.players."+region)
    }
    private var picks: [StoreItem] {
        let preferred=journal.profiles.filter{$0.favorite || ($0.rating ?? 0)>=8 || $0.status=="在玩"}
        let favorites=preferred.flatMap {journal.metadata[$0.identity]?.genres ?? journal.catalogueGenres[$0.identity] ?? []}
        let genres = favorites.isEmpty ? journal.catalogueGenres.values.flatMap { $0 } + journal.metadata.values.flatMap(\.genres) : favorites
        let period = DiscoveryPreferences.period(date, weekly: weekly)
        return DiscoveryFeed.recommended(visibleGroups, owned: owned.union(matchesForScope.keys), genres: Set(genres), period: period,viewed:viewed,online:online)
    }

    @MainActor private func load(force: Bool = false) async {
        let scope = requestKey, shop = region, source = gateway
        if !force, resultsScope == scope, let lastUpdate, Date().timeIntervalSince(lastUpdate) < 900 { return }
        viewed=Set(UserDefaults.standard.array(forKey:"playlog.discovery.viewed."+region) as? [Int] ?? [])
        let cached=UserDefaults.standard.array(forKey:"playlog.discovery.players."+region) as? [[Int]] ?? []
        online=Dictionary(cached.filter{$0.count==2}.map{($0[0],$0[1])},uniquingKeysWith:max)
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
            if !received.isEmpty {
                lastUpdate = .now
                loading=false
                if received.contains("热销") {await popularity(Array(picks.prefix(6)),scope:scope,token:token)}
            }
            else { GameDiagnostics.shared.record(.storeFailed) }
        }
    }

    private func tile(_ item: StoreItem, row: Bool = false, chart: Bool = false, banner: Bool = false) -> some View {
        PlayLogRootLink(coverZoom:true) {
            SteamDetail(seed: item, entries: entries, base: base, key: key, shopRegion: region)
        } label: {
            if banner {
                DiscoverBanner(item: item).aspectRatio(textSize.isAccessibilitySize ? 1.05:1.58, contentMode: .fit)
            } else {
                DiscoverTile(item: item, row: row, isOwned: owned.contains(item.id), chart: chart,
                             otherStore:matchesForScope[item.id]?.first(where:{$0.platform != "Steam"})?.platform)
            }
        }.buttonStyle(.plain)
    }

    private func more(_ title: String, board: String? = nil, items: [StoreItem] = [], excluding:Set<Int>?=nil) -> some View {
        PlayLogRootLink {
            if let board {
                DiscoveryBoard(context: context, region: region, owned: owned, seeds: visibleGroups, board: .constant(board), platform: .constant(.steam), pageTitle: title)
                    .modifier(PlayLogPageChrome(title: title))
            } else {
                DiscoveryList(title:title,items:items,context:context,region:region,owned:owned,recommendationExclusions:excluding)
            }
        } label: {
            HStack(spacing: 3) { Text("更多"); Image(systemName: "chevron.right").font(PlayLogUI.noteFont) }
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
                    .background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityIdentifier("discover.section." + name)
            }
        }
    }

    private func grid(_ items: [StoreItem], promotion: Bool = false) -> some View {
        let single = (!promotion && visualStyle.verticalDiscover) || textSize.isAccessibilitySize
        let count = single ? 1 : (widthClass == .regular ? 3 : 2)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 11, alignment: .top), count: count)
        return VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Array(items.prefix(6))) { item in tile(item, row: single) }
            }
        }
    }

    private func section(_ name: String, board: String, promotion: Bool = false) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(name).font(PlayLogUI.sectionTitle)
                Spacer()
                more(name, board: board)
            }
            if let games = visibleGroups[board], !games.isEmpty {
                grid(games, promotion:promotion)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 70)
            } else {
                GameStateView("暂未取得数据"){retry+=1}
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
        let excluded=owned.union(matchesForScope.keys).union(choices.map(\.id))
        let banners = Array(choices.prefix(6))
        if !banners.isEmpty {
            VStack(spacing: 5) {
                HStack(spacing:9) {
                    PlayLogSectionHeading(title:"为你推荐")
                    if banners.count > 1 {
                        let current=featuredID.flatMap { id in banners.firstIndex{$0.id==id} } ?? 0
                        Text("\(current+1) / \(banners.count)").font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary).accessibilityLabel("第 \(current+1) 款，共 \(banners.count) 款")
                            .accessibilityIdentifier("discover.page")
                    }
                    Spacer(minLength:0)
                    more("为你推荐",items:choices,excluding:excluded)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(banners) { game in
                            tile(game, banner: true)
                                .containerRelativeFrame(.horizontal)
                                .accessibilityIdentifier("discover.hero."+String(game.id))
                        }
                    }.scrollTargetLayout()
                }.scrollTargetBehavior(.paging)
                 .scrollPosition(id:$featuredID,anchor:.center)
                 .aspectRatio(textSize.isAccessibilitySize ? 1.05:1.58, contentMode: .fit)
                 .id(region)
                 .onChange(of:region) {_,_ in featuredID=nil}
                 .onChange(of:banners.map(\.id)) {_,ids in
                     if let featuredID,!ids.contains(featuredID) {self.featuredID=ids.first}
                 }
            }
        }
        shortcuts
        if stale && !visibleGroups.isEmpty {
            Button("部分栏目仍为上次结果 · 重试") { retry += 1 }.font(PlayLogUI.secondaryFont).buttonStyle(.bordered)
        }
        if visibleGroups.isEmpty {
            if loading || resultsScope != requestKey {
                GameLoadingSurface(title:"读取商店")
            } else {
                GameStateView("商店暂时不可用",action:"重新加载"){retry+=1}
                if !owned.isEmpty {
                    Text("已入库").font(PlayLogUI.sectionTitle)
                    ForEach(ownedPreview) { item in tile(item, row: true) }
                }
            }
        } else {
            section("Steam 促销", board: "特惠", promotion: true)
            section("即将上线", board: "即将推出")
            chartSection
            section("新品", board: "新品")
            section("热销", board: "热销")
            let reviews = choices.filter { ($0.reviewCount ?? 0) > 0 && $0.comingSoon != true }
            let wall = Array((reviews.isEmpty ? choices : reviews).prefix(12))
            VStack(spacing: 5) {
                HStack { Text("安利墙").font(PlayLogUI.sectionTitle); Spacer(); more("安利墙", items: wall) }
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
            let remainder=Array(choices.dropFirst(banners.count))
            HStack {
                Text("为你推荐更多").font(PlayLogUI.sectionTitle)
                Spacer()
                more("为你推荐更多",items:remainder,excluding:excluded)
            }
            ForEach(Array(stride(from:0,to:remainder.count,by:6)),id:\.self) { index in
                grid(Array(remainder.dropFirst(index).prefix(6)))
            }
            RecommendationTail(region:region,excluding:excluded) {games in grid(games)}
                .id(ticket)
        }
    }

    private var ownershipRequest:OwnershipRequest {
        OwnershipRequest(rows:entries,groups:versionGroups.snapshot.groups,links:matches,scope:base==nil ? "local":archive)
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
                    Picker("发现",selection:$category) {
                        Text("推荐").tag("推荐")
                        Text("榜单").tag("榜单")
                    }.pickerStyle(.segmented).padding(.horizontal,14)
                    .onChange(of:category) {_,next in
                        if next=="榜单" {boardTop+=1}
                        else {proxy.scrollTo("discover.top",anchor:.top)}
                    }
                    if category == "推荐" {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 13) {
                                recommendations
                            }.padding(.horizontal, 14).padding(.bottom, 24).id("discover.top")
                        }.environment(\.artworkRetry,artRetry).refreshable { artRetry=Date();await load(force: true) }
                    } else {
                        DiscoveryBoard(context: context, region: region, owned: owned, seeds: visibleGroups, board: $board, platform: $platform, scrollSignal: boardTop)
                    }
                }
            }.background(visualStyle.surface(palette)).modifier(PlayLogPageChrome(title:"发现",root:true))
             .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    PlayLogRootLink(coverZoom:true) {
                        StoreSearchScreen(entries:entries,base:base,key:key,region:region)
                    } label: { Label("搜索游戏",systemImage:"magnifyingglass") }.accessibilityIdentifier("discover.search")
                }
                ToolbarItemGroup(placement:.topBarLeading) {
                    PlayLogRootLink {
                        PriceWatchShelf(base:base,key:key,entries:entries)
                    } label: { Image(systemName:"bell").accessibilityLabel("降价与发行提醒") }.accessibilityIdentifier("discover.wishlist")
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
             .task(id:ownershipRequest) {
                 let source=ownershipRequest
                 let ids=await Task.detached(priority:.utility) {source.resolve()}.value
                 guard !Task.isCancelled,source==ownershipRequest else {return}
                 mappedVersions=ids;ownershipSnapshot=source
             }
             .onChange(of: retry) { _, _ in artRetry=Date();Task { await load(force: true) } }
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
        Text("按收藏游戏最近一次 Steam 在线数据排序，不代表全站排行。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        if base == nil {
            GameStateView("尚未连接服务器",systemImage:"chart.line.uptrend.xyaxis",description:Text("连接个人服务器后可持续采集收藏游戏的在线人数。"))
        } else {
            if followLoading {GameLoadingLine("读取关注游戏").frame(maxWidth:.infinity)}
            if followIssue && followedScope==serverScope {
                GameStateView("暂时无法读取"){Task{await loadFollowed()}}.disabled(followLoading)
            }
            ForEach(visibleFollowed) { row in
                PlayLogRootLink {
                    SteamDetail(seed:StoreItem(id:row.appid,name:row.name,image:row.image),entries:entries,base:base,key:key,shopRegion:region)
                } label: {
                    HStack(spacing:12) {
                        StoreArt(address:row.image).frame(width:128).clipShape(.rect(cornerRadius:8))
                        VStack(alignment:.leading,spacing:4) {
                            Text(row.name).font(PlayLogUI.itemTitle).lineLimit(1).foregroundStyle(.primary)
                            Text((row.players.map{$0.formatted()} ?? "—")+" 在线").font(.subheadline.weight(.medium)).foregroundStyle(accent)
                            if row.stale { Text("暂未更新").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
                        }
                        Spacer()
                    }
                }.buttonStyle(.plain)
            }
            if visibleFollowed.isEmpty && !followIssue && !followLoading && followedScope==serverScope { Text("尚无关注游戏").font(PlayLogUI.bodyFont).foregroundStyle(.secondary) }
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

// Carry the account selection across the boundary between the personal and store pages.
struct DetailAccountScope {
    let platform:String
    let aliases:Set<String>
    init(platform:String,versions:[Session],account:BrowserProfile?) {
        self.platform=platform
        if let account {aliases=[account.alias]}
        else {aliases=Set(versions.filter{$0.platform==platform && $0.deleted != true}.map{$0.account ?? ""})}
    }
    func scoped(_ rows:[Session])->[Session] {
        guard !aliases.isEmpty else {return rows}
        return rows.filter{$0.platform==platform && $0.deleted != true && aliases.contains($0.account ?? "")}
    }
    func copies(_ rows:[Session],products:Set<String>)->[Session] {
        scoped(rows).filter { row in
            row.platform==platform && row.kind=="library" && row.deleted != true &&
            row.appId.map{products.contains($0)}==true
        }
    }
}

private final class DetailInput {
    let seed: StoreItem
    let entries: [Session]
    let base: URL?
    let key: String
    let shopRegion: String?
    let catalogPlatform: String
    let consoleOffer: ConsoleCatalog.Offer?
    let catalogVersions: [Session]
    let sourceAccount: BrowserProfile?
    let sourceProduct: Candidate?
    let receiveGenres: (([String]) -> Void)?
    init(_ seed: StoreItem, _ entries: [Session], _ base: URL?, _ key: String, _ region: String?,
         _ platform: String, _ offer: ConsoleCatalog.Offer?, _ versions: [Session],
         _ account: BrowserProfile?, _ product: Candidate?, _ callback: (([String]) -> Void)?) {
        self.seed = seed
        self.entries = DetailAccountScope(platform:platform,versions:versions,account:account).scoped(entries)
        self.base = base
        self.key = key
        shopRegion = region
        catalogPlatform = platform
        consoleOffer = offer
        catalogVersions = versions
        sourceAccount = account
        sourceProduct = product
        receiveGenres = callback
    }
}

@Observable private final class DetailPayload {
    var detail: StoreItem?
    var rating: OpinionPage?
    var recentRating: OpinionPage?
    var page = OpinionPage()
    var tracked: WatchedGame?
}

/// Build large sections in their own SwiftUI body rather than eagerly
/// building every secondary destination on the initial navigation stack.
private struct DetailSection<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct TrailerPlayer:View {
    let url:URL
    let active:Bool
    @State private var player:AVPlayer?
    @Environment(\.scenePhase) private var phase
    var body:some View {
        Group {
            if let player {VideoPlayer(player:player)}
            else {
                Button {let next=AVPlayer(url:url);player=next;next.play()} label:{
                    Label("播放预告片",systemImage:"play.circle.fill").font(PlayLogUI.sectionTitle).frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(Color(uiColor:.secondarySystemGroupedBackground))
                }.buttonStyle(.plain)
            }
        }.onChange(of:active){_,visible in if !visible {player?.pause()}}
         .onChange(of:phase){_,phase in if phase != .active {player?.pause()}}
         .onDisappear{player?.pause();player=nil}
    }
}

private struct DetailGallery: View {
    let title: String
    let appID: Int
    let photos:[String]
    let videos:[URL]
    private var pictures:[String] {photos+videos.map(\.absoluteString).filter{!photos.contains($0)}}
    @State private var selected: String?
    @State private var fullScreen=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var visible: String? {
        if let selected, pictures.contains(selected) { return selected }
        return pictures.first
    }
    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pictures, id: \.self) { address in
                        if let url=videos.first(where:{$0.absoluteString==address}) {
                            TrailerPlayer(url:url,active:visible==address && !fullScreen)
                                .containerRelativeFrame(.horizontal).aspectRatio(1.86,contentMode:.fit).id(address)
                        } else {
                        Button {selected=address;fullScreen=true} label:{
                            StoreArt(address:address,ratio:1.86)
                                .containerRelativeFrame(.horizontal).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("放大图片")
                            .id(address)
                        }
                    }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.paging).scrollPosition(id: $selected)
             .aspectRatio(1.86, contentMode: .fit)
             .clipShape(.rect(cornerRadius:PlayLogUI.featureRadius))
             .overlay(alignment: .topTrailing) {
                if let visible, let i = pictures.firstIndex(of: visible), pictures.count > 1 {
                    Text("\(i + 1) / \(pictures.count)").font(.caption2.bold().monospacedDigit())
                        .padding(7).foregroundStyle(.primary).background(Color(uiColor:.secondarySystemGroupedBackground).opacity(0.92),in:.capsule).padding(10).allowsHitTesting(false)
                }
             }
            if pictures.count > 1 {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(Array(pictures.enumerated()), id: \.element) { index, address in
                                Button {
                                    withAnimation(reduceMotion ? nil:GameMotion.selection) { selected = address }
                                } label: {
                                    Group {
                                        if videos.contains(where:{$0.absoluteString==address}) {
                                            Image(systemName:"play.circle.fill").frame(width:61,height:34).background(Color.secondary.opacity(0.12))
                                        } else {StoreArt(address:address,ratio:1.8).frame(width:61)}
                                    }
                                        .clipShape(.rect(cornerRadius: 7))
                                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(visible == address ? Color.accentColor : .clear, lineWidth: 2) }
                                }.id(address).accessibilityLabel(videos.contains(where:{$0.absoluteString==address}) ? "预告片":"图片 \(index + 1)")
                            }
                        }
                    }.onChange(of: visible) { _, url in if let url { reader.scrollTo(url, anchor: .center) } }
                }
            }
        }.onChange(of: pictures) { _, _ in selected = visible }
         .gameSelection(visible)
         .fullScreenCover(isPresented:$fullScreen) {
            NavigationStack {
                TabView(selection:Binding(get:{visible ?? ""},set:{selected=$0})) {
                    ForEach(pictures,id:\.self) { address in
                        Group {
                            if let url=videos.first(where:{$0.absoluteString==address}) {
                                TrailerPlayer(url:url,active:visible==address)
                            } else {PublicArtwork(url:URL(string:address),fit:true,resolution:.hero) {GamePrint(title:title)}}
                        }
                            .tag(address).accessibilityLabel(title)
                    }
                }.tabViewStyle(.page(indexDisplayMode:pictures.count>1 ? .always:.never))
                 .background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())
                 .toolbar {ToolbarItem(placement:.confirmationAction) {
                    Button("完成"){fullScreen=false}
                 }}
            }
         }
    }
}

struct SteamDetail: View {
    @EnvironmentObject private var versionGroups:GameGroupsModel
    @AppStorage("playlog.catalogue.gog.links.v1") private var libraryLinks=Data()
    @State private var matchedRequest:OwnershipRequest?
    @State private var matchedCopies=[Session]()
    private var libraryRequest:OwnershipRequest {
        OwnershipRequest(rows:entries,groups:versionGroups.snapshot.groups,links:libraryLinks,scope:base==nil ? "local":archive)
    }
    private var comparedCopies:[Session] {
        var products=Set<[String]>()
        let mapped=matchedRequest==libraryRequest ? matchedCopies:[]
        return (platformRows+mapped+entries.filter{$0.ownedSteamID==seed.id}).filter { row in
            guard row.deleted != true,let key=row.libraryProductKey else {return false}
            return products.insert(key).inserted
        }
    }
    @ViewBuilder private var versionsPanel:some View {
        let copies=comparedCopies
        if copies.count>1 || copies.contains(where:{$0.platform != catalogPlatform}) {
            VStack(alignment:.leading,spacing:10) {
                Text("已拥有的版本").font(PlayLogUI.sectionTitle)
                ForEach(copies) { copy in
                    let account=copy.account ?? ""
                    let label=account.count>12 ? "尾号 "+String(account.suffix(5)):account
                    LabeledContent([copy.platform,label].filter{!$0.isEmpty}.joined(separator:" · "),
                                   value:shelfHours(copy.minutes))
                        .font(.subheadline.monospacedDigit())
                }
            }.modifier(PlayLogCard())
        }
    }
    @Environment(\.playlogLayout) private var visualStyle
    @Environment(\.playlogPalette) private var palette
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    // Keep the navigation value small. The store payload, account snapshot and
    // nested SwiftUI state used to be copied into every destination on push.
    private let input: DetailInput
    init(seed: StoreItem, entries: [Session] = [], base: URL? = nil, key: String = "",
         shopRegion: String? = nil, catalogPlatform: String = "Steam",
         consoleOffer: ConsoleCatalog.Offer? = nil, catalogVersions: [Session] = [],
         sourceAccount: BrowserProfile? = nil, sourceProduct: Candidate? = nil,
         receiveGenres: (([String]) -> Void)? = nil) {
        input = DetailInput(seed, entries, base, key, shopRegion, catalogPlatform, consoleOffer,
                            catalogVersions, sourceAccount, sourceProduct, receiveGenres)
    }
    private var seed: StoreItem { input.seed }
    private var entries: [Session] { input.entries }
    private var base: URL? { input.base }
    private var key: String { input.key }
    private var shopRegion: String? { input.shopRegion }
    private var catalogPlatform: String { input.catalogPlatform }
    private var consoleOffer: ConsoleCatalog.Offer? { input.consoleOffer }
    private var catalogVersions: [Session] { input.catalogVersions }
    private var sourceAccount: BrowserProfile? { input.sourceAccount }
    private var sourceProduct: Candidate? { input.sourceProduct }
    private var receiveGenres: (([String]) -> Void)? { input.receiveGenres }
    @State private var payload = DetailPayload()
    @AppStorage("steamRegion") private var savedRegion = "cn"
    private var region: String { shopRegion ?? savedRegion }
    @Environment(\.scenePhase) private var scene
    @State private var tab = "概览"
    @State private var progressPlayer:BrowserProfile?
    @State private var progressRecord:Candidate?
    @State private var progressScope:[String]?
    @State private var reviewType = 0
    private var rating: OpinionPage? {
        get { payload.rating }
        nonmutating set { payload.rating = newValue }
    }
    private var recentRating: OpinionPage? {
        get { payload.recentRating }
        nonmutating set { payload.recentRating = newValue }
    }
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
    private var detail: StoreItem? {
        get { payload.detail }
        nonmutating set { payload.detail = newValue }
    }
    @State private var detailRequest: ScopedRequest?
    @State private var detailScope: [String]?
    @State private var detailLoading = false
    @State private var deckReport:SteamStore.DeckReport?
    @State private var deckFailed=false
    @State private var deckLoading=false
    @State private var deckRequest:ScopedRequest?
    private var deckScope:[String] {StoreRequestScope.game(seed.id,region:region,base:base,key:key,archive:archive)}
    private var pollingScope:[String] {deckScope+[String(describing:scene),section]}
    private var reviewScope:[String] {deckScope+[selection]}
    private var personalViewScope:[String] {deckScope+platformRows.sorted{$0.id<$1.id}.flatMap {[$0.id,$0.account ?? "",$0.appId ?? ""]}}
    private var visibleRating:OpinionPage? {ratingRequest?.scope==deckScope ? rating:nil}
    private var visibleRecentRating:OpinionPage? {ratingRequest?.scope==deckScope ? recentRating:nil}
    private var visibleActivity:MarketActivity? {playersRequest?.scope==deckScope ? activity:nil}
    private var visibleDeck:SteamStore.DeckReport? {deckRequest?.scope==deckScope ? deckReport:nil}
    private var visiblePage:OpinionPage {reviewsLoadedScope==reviewScope ? page:OpinionPage()}

    @State private var failed = false
    @State private var language = "all"
    @State private var order = 0
    private var page: OpinionPage {
        get { payload.page }
        nonmutating set { payload.page = newValue }
    }
    @State private var reviewPages = PageWindow<String>()
    @State private var reviewsLoadedScope:[String]?
    @State private var retryReviews = false
    @State private var reading = false
    @State private var issue = ""
    @State private var expanded = Set<String>()
    @State private var ticket = UUID()
    private var gateway: SteamStore.Gateway? {base.map {SteamStore.Gateway(base:$0,key:key,archive:archive,proof:proof)}}
    private var confirmedDetail: StoreItem? { detailScope == deckScope ? detail : nil }
    private var game:StoreItem {
        if let confirmedDetail { return confirmedDetail.activeQuote(at:.now) }
        // The seed may contain a quote from a previous region. Retain its
        // identity/artwork, but never present that quote as the current region.
        var preview = seed
        preview.saleEnd=nil;preview.price=nil;preview.original=nil;preview.amount=nil;preview.currency=nil;preview.discount=0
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
            let aliases=Set(owned.compactMap(\.account))
            personalActivity = value.filter {aliases.contains($0.uid)}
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
            rating=nil;recentRating=nil;ratingStale=false;recentStale=false
        }
        ratingRequest=request;readingRating=true
        defer {if ratingRequest==request {readingRating=false}}
        do {
            let result=try await SteamStore.reviews(seed.id,"all",0,"*",limit:1,gateway:gateway)
            guard !Task.isCancelled,request.accepts(ratingRequest,scope:deckScope) else {return}
            rating=result;ratingStale=false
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
            var result = try await SteamStore.details(seed.id,region:region,gateway:gateway)
            guard !Task.isCancelled,request.accepts(detailRequest,scope:deckScope) else { return }
            guard result.id==seed.id else {throw SteamStore.Failure.invalid}
            detail=result.activeQuote(at:.now);failed=false
            if !result.genres.isEmpty { receiveGenres?(result.genres) }
            // Do not borrow a sale window from a different market, currency or edition.
            if result.displayDiscount != nil,result.saleEnd==nil {
                if shopRegion==region {result.saleEnd=result.matchingExpiry(seed)}
                if result.saleEnd==nil,let groups=try? await SteamStore.browse("",region:region,gateway:gateway) {
                    result.saleEnd=groups["特惠"]?.compactMap{result.matchingExpiry($0)}.first
                }
                guard !Task.isCancelled,request.accepts(detailRequest,scope:deckScope) else {return}
                detail=result.activeQuote(at:.now)
            }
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
            }.font(PlayLogUI.bodyFont)
            if deckFailed {
                Text("兼容报告暂不可用，不代表不支持").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var automaticReviews: some View {
        if let cursor = reviewPages.next, reviewsLoadedScope==reviewScope, !reading, issue.isEmpty {
            let token = ticket
            let filter = reviewScope
            Color.clear.frame(height:1).id(token).onAppear {
                Task { @MainActor in
                    guard tab=="评测", section=="游戏", token == ticket, filter == reviewScope, reviewsLoadedScope==filter, issue.isEmpty,
                          !reading, reviewPages.canRequest(cursor) else { return }
                    await loadReviews(append:true)
                }
            }.accessibilityHidden(true)
        }
    }

    @MainActor private func loadReviews(append:Bool = false) async {
        let filter=reviewScope
        guard !append || (reviewsLoadedScope==filter && !reading && reviewPages.next != nil) else { return }
        if reviewsLoadedScope != filter {page=OpinionPage();expanded.removeAll();reviewPages=PageWindow()}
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
        if section=="游戏" && tab=="评测" {await loadReviews()}
    }

    private var gallery: some View {
        let movies=game.article.compactMap { block -> URL? in
            if case .video(let url)=block {return url}
            return nil
        }
        var seen=Set<URL>()
        return DetailGallery(title:game.name,appID:seed.id,photos:game.galleryPictures,videos:movies.filter{seen.insert($0).inserted})
    }
    private var summary:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("玩家评测").font(.title3.bold())
                Spacer()
                Button {Task {await loadReviews()}} label:{Image(systemName:"arrow.clockwise")}.disabled(reading).accessibilityLabel("刷新评测")
            }
            HStack {
                Picker("语言",selection:$language) {
                    Text("全部语言").tag("all")
                    Text("简体中文").tag("schinese")
                }.labelsHidden().pickerStyle(.menu)
                    .padding(.horizontal,6).background(Color.secondary.opacity(0.08),in:.rect(cornerRadius:9))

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
                        Text("\(count.formatted()) 条 Steam 购买评测").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }
                }
                ReviewBalance(total:count,positive:likes,compact:true)
            }
        }
    }

    private func review(_ row:SteamOpinion) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label(row.positive ? "推荐" : "不推荐",systemImage:row.positive ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    .font(PlayLogUI.itemTitle).foregroundStyle(row.positive ? accent : Color.orange)
                Spacer()
                if let value = row.created { Text(Date(timeIntervalSince1970:Double(value)),style:.date).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
            }
            Text(verbatim:row.text).font(PlayLogUI.bodyFont).lineSpacing(4).lineLimit(expanded.contains(row.id) ? nil : 5).textSelection(.enabled)
            HStack {
                if let minutes = row.minutes { Text(String(format:"评测时 %.1f 小时",Double(minutes)/60)) }
                if let votes = row.helpful { Text("· \(votes) 人觉得有用") }
                Spacer()
                Button(expanded.contains(row.id) ? "收起" : "全文") {
                    if !expanded.insert(row.id).inserted { expanded.remove(row.id) }
                }
            }.font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }.modifier(PlayLogCard())
    }

    private func infoPage<T:View>(_ title:String,@ViewBuilder content:()->T) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15,content:content).frame(maxWidth:.infinity,alignment:.leading).padding(16)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:title))
    }
    private func nextLabel(_ title:String,_ icon:String) -> some View {
        HStack(spacing:6) {
            Image(systemName:icon).foregroundStyle(.primary).frame(width:18)
            Text(title).font(.footnote.weight(.medium)).minimumScaleFactor(0.8).foregroundStyle(.primary)
            Spacer(minLength:0)
            Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }.padding(.vertical,PlayLogUI.standard)
    }
    private func contentPanel<T:View>(@ViewBuilder content:()->T) -> some View {
        VStack(alignment:.leading,spacing:PlayLogUI.small,content:content)
            .modifier(PlayLogCard())
    }
    @State private var section="游戏"
    @State private var copied=""
    @State private var english=""
    @State private var rank:Int?
    @State private var supplementScope:[String]?
    @State private var watchScope:[String]?
    private var tracked: WatchedGame? {
        get { payload.tracked }
        nonmutating set { payload.tracked = newValue }
    }
    @State private var refreshingStats=0
    private var watch:WatchedGame? {
        guard watchScope==deckScope,tracked?.region==region,tracked?.appid==game.id else {return nil}
        return tracked
    }
    private var context:GameContext {GameContext(rows:entries,base:base,key:key,archive:archive)}
    private var platformRows:[Session] {
        if catalogPlatform=="Steam" {return owned}
        let scope=DetailAccountScope(platform:catalogPlatform,versions:catalogVersions,account:sourceAccount)
        var products=Set(catalogVersions.filter{$0.platform==catalogPlatform}.compactMap(\.appId))
        if let sourceProduct {products.insert(sourceProduct.id)}
        return scope.copies(entries,products:products)
    }
    private var recordings:[Session] {
        if let sourceProduct,let sourceAccount {
            return AccountLibraryQuery.playRows(for:sourceProduct,profile:sourceAccount,source:entries)
        }
        if catalogPlatform=="Steam" {return sessions}
        let identity=GameIdentity(entries)
        let ids=Set(catalogVersions.filter{$0.platform==catalogPlatform}.compactMap{$0.appId})
        return entries.filter { row in
            row.countsAsPlay && row.platform==catalogPlatform && (identity.appID(row).map{ids.contains($0)}==true ||
                catalogVersions.contains{$0.id==row.id})
        }
    }
    private func titleButton(_ text:String,english:Bool)->some View {
        Button {
            UIPasteboard.general.string=text
            copied=text
        } label:{
            HStack(spacing:6) {
                Text(verbatim:text).font(english ? .footnote:.title3.bold())
                    .foregroundStyle(english ? Color.secondary:.primary).multilineTextAlignment(.leading)
                if copied==text {Image(systemName:"checkmark.circle.fill").font(PlayLogUI.secondaryFont).foregroundStyle(accent)}
            }.padding(.vertical,2).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("轻点复制游戏名")
    }
    private var detailHeading:some View {
        HStack(alignment:.top,spacing:6) {
            VStack(alignment:.leading,spacing:0) {
                titleButton(game.name,english:false).accessibilityAddTraits(.isHeader)
                if supplementScope==deckScope,!english.isEmpty,english != game.name {
                    titleButton(english,english:true)
                }
                if catalogPlatform != "Steam" {
                    Label(catalogPlatform+" · Steam 公共资料",systemImage:"link").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength:2)
            HStack(spacing:0) {
                NavigationLink {DetailBrowser(title:"Steam 商店",url:game.link.appending(queryItems:[URLQueryItem(name:"cc",value:region)]))} label:{
                    Image(systemName:"bag").font(PlayLogUI.itemTitle).frame(width:44,height:44)
                }.buttonStyle(.plain).accessibilityLabel("Steam 商店")
                PriceWatchPanel(game:game,region:region,base:base,key:key,confirmed:confirmedDetail != nil) {scope,row in
                    watchScope=scope;tracked=row
                }
            }.glassEffect(.regular, in:Capsule())
        }.task(id:copied) {
            guard !copied.isEmpty else {return}
            do {try await Task.sleep(for:.seconds(1.4));copied=""} catch {}
        }
    }
    private var ownershipLine:String? {
        let rows=platformRows
        let preview=catalogVersions.filter{$0.platform==catalogPlatform && $0.id.hasPrefix("account-view-")}
        guard !rows.isEmpty || sourceProduct != nil || !preview.isEmpty else {return nil}
        let names=Set((rows.isEmpty ? preview:rows).compactMap(\.account).filter{!$0.isEmpty})
        let name=sourceAccount?.alias ?? (names.count==1 ? names.first:nil)
        let label=name.map { owner in
            owner.range(of:"^[0-9]{17}$",options:.regularExpression)==nil ? owner : "尾号 "+String(owner.suffix(6))
        }
        let account=label ?? (names.count>1 ? "\(names.count) 个账号":"")
        return [catalogPlatform,account,rows.isEmpty ? "平台持有":"已入库"].filter{!$0.isEmpty}.joined(separator:" · ")
    }
    private var storeQuote:some View {
        VStack(alignment:.leading,spacing:4) {
            if let ownershipLine {
                Label(ownershipLine,systemImage:platformRows.isEmpty ? "person.crop.circle":"checkmark.circle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(accent)
                    .accessibilityIdentifier("detail.ownership")
            }
            let other=Set(comparedCopies.map(\.platform)).subtracting([catalogPlatform]).sorted()
            if !other.isEmpty {
                Label(other.joined(separator:"、")+" 已拥有",systemImage:"checkmark.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
            }
            if failed && confirmedDetail != nil {
                Text("上次成功报价").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
            NavigationLink {
                infoPage("价格记录"){
                    DetailPriceHistory(game:game,row:watch)
                    if let current=confirmedDetail,current.id==seed.id,current.productType==nil || current.productType=="game" {
                        PriceComparison(game:game,english:supplementScope==deckScope ? english:"",
                                        region:region,owned:Set(comparedCopies.map(\.platform)))
                    }
                }
            } label:{
                HStack(spacing:6) {
                    PriceLine(game:game,prominent:true)
                    Spacer(minLength:0)
                    if game.displayDiscount != nil,let end=game.saleEnd,end>0 {
                        DetailPriceClock(stamp:end){Task{await loadDetail()}}.id(end)
                    }
                    Image(systemName:"chevron.right").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }.frame(minHeight:36).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private func collection(_ facet:StoreSearch.Facet?=nil,dlc:Bool=false)->some View {
        StoreCollectionScreen(parent:game,expansion:dlc,entries:entries,base:base,key:key,region:region,facet:facet)
    }
    private func chip(_ text:String,_ facet:StoreSearch.Facet,primary:Bool=false)->some View {
        NavigationLink {collection(facet)} label:{
            Text(text).font(.caption.weight(.medium)).lineLimit(1).padding(.horizontal,9).padding(.vertical,6)
                .background((primary ? accent:Color.secondary).opacity(0.10),in:.rect(cornerRadius:7))
        }.buttonStyle(.plain).accessibilityHint("筛选"+facet.title)
    }
    private var detailTags:some View {
        let flags = zip(game.featureLabels, [StoreSearch.Facet.language, .multiplayer, .online]).filter{$0.0.hasPrefix("支持")}
        return ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:6) {
                ForEach(Array(flags.enumerated()), id: \.offset) { _, flag in
                    chip(flag.0, flag.1, primary: true)
                }
                ForEach(Array((game.genres.isEmpty ? game.searchTags:game.genres).enumerated()),id:\.offset) { _,name in
                    chip(name,.genre(name))
                }
            }
        }
    }
    private func metadata(_ name:String)->String {game.metadata.first{$0.0==name}?.1 ?? "—"}
    private func field(_ name:String,_ value:String,link:Bool=false)->some View {
        HStack(spacing:3) {
            VStack(alignment:.leading,spacing:3) {
                Text(name).font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                Text(verbatim:value).font(.caption.weight(.medium)).lineLimit(2).minimumScaleFactor(0.83)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength:0)
            if link {Image(systemName:"chevron.right").font(PlayLogUI.noteFont).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
    }
    @ViewBuilder private func filterField(_ name:String,_ values:[String],as facet:@escaping (String)->StoreSearch.Facet)->some View {
        if values.count==1,let first=values.first {
            NavigationLink {collection(facet(first))} label:{field(name,first,link:true)}
        } else if values.isEmpty {field(name,"—")}
        else {
            NavigationLink {
                List(Array(values.enumerated()),id:\.offset) { _,value in
                    NavigationLink(value){collection(facet(value))}
                }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:name))
            } label:{field(name,values.joined(separator:" · "),link:true)}
        }
    }
    private var facts:some View {
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],alignment:.leading,spacing:7) {
            field("发行日期",metadata("发行日期"))
            filterField("开发商",metadata("开发商").components(separatedBy:"、").filter{$0 != "—" && !$0.isEmpty},as:StoreSearch.Facet.developer)
            filterField("发行商",metadata("发行商").components(separatedBy:"、").filter{$0 != "—" && !$0.isEmpty},as:StoreSearch.Facet.publisher)
            filterField("类型",game.genres,as:StoreSearch.Facet.genre)
            field("系统",game.systems.isEmpty ? "—":game.systems.joined(separator:" / "))
            field("发售状态",game.comingSoon.map{$0 ? "即将推出":"已发行"} ?? "—")
        }.foregroundStyle(.primary).buttonStyle(.plain)
    }
    private var mediaLink:some View {
        NavigationLink {PressScores(game:game)} label:{
            HStack {
                Label("媒体评分",systemImage:"newspaper").font(PlayLogUI.itemTitle)
                Spacer()
                if let score=game.metacritic {
                    Text("Metacritic").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Text("\(score)").font(PlayLogUI.itemTitle).padding(6).background(Color.teal.opacity(0.15),in:.rect(cornerRadius:7))
                }
                Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.foregroundStyle(.primary).buttonStyle(.plain)
    }
    private var fullIntro:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:16) {
                facts.modifier(PlayLogCard())
                GameArticle(game:game)
                contentPanel {
                    NavigationLink {collection(dlc:true)} label:{nextLabel("DLC 扩展 · \(game.dlc.count)","square.stack")}.buttonStyle(.plain)
                    Divider()
                    mediaLink
                    if !game.press.isEmpty {Text(verbatim:game.press).font(PlayLogUI.bodyFont).lineSpacing(4).textSelection(.enabled)}
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏简介"))
    }
    private var featuresPage:some View {
        infoPage("特性与语言") {
            Text("游戏功能").font(PlayLogUI.sectionTitle)
            if game.features.isEmpty {Text("Steam 未标注特性").foregroundStyle(.secondary)}
            ForEach(Array(game.features.enumerated()),id:\.offset) { _,value in
                Label(value,systemImage:"checkmark.circle").font(PlayLogUI.bodyFont)
            }
            Divider()
            Text("支持语言").font(PlayLogUI.sectionTitle)
            Text(verbatim:game.languages.isEmpty ? "Steam 未提供语言信息":game.languages).font(PlayLogUI.bodyFont)
            if game.productType != "dlc" {Divider();deckStatus.task(id: deckScope) { await loadDeck() }}
        }
    }
    private var requirementsPage:some View {
        infoPage("系统配置") {
            if game.requirements.isEmpty {Text("Steam 暂未提供配置").foregroundStyle(.secondary)}
            ForEach(game.requirements.indices,id:\.self) { index in
                Text(game.requirements[index].0).font(PlayLogUI.sectionTitle)
                Text(verbatim:game.requirements[index].1).font(PlayLogUI.bodyFont).lineSpacing(3).textSelection(.enabled)
                Divider()
            }
        }
    }
    private func shortcut<Destination:View>(_ name:String,_ symbol:String,@ViewBuilder destination:()->Destination)->some View {
        NavigationLink(destination:destination()) {
            nextLabel(name,symbol).padding(.horizontal,10).background(Color.secondary.opacity(0.075),in:.rect(cornerRadius:8))
        }.foregroundStyle(.primary).buttonStyle(.plain)
    }
    private var shortcuts:some View {
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8) {
            shortcut("特性与语言","checkmark.seal"){featuresPage}
            shortcut("系统配置","desktopcomputer"){requirementsPage}
            shortcut("公告","newspaper"){GameNewsView(id:game.id,base:base,key:key)}
            shortcut("相似游戏","square.stack"){collection()}
            shortcut("DLC 扩展","square.on.square"){collection(dlc:true)}
            shortcut("SteamDB","globe"){DetailBrowser(title:"SteamDB",url:URL(string:"https://steamdb.info/app/\(game.id)/")!)}
        }
    }
    @MainActor private func loadProgress() async {
        let target=personalViewScope
        progressScope=target
        progressRecord=nil;progressPlayer=nil
        guard sourceProduct==nil,platformRows.count==1,let row=platformRows.first,
              let scope=base==nil ? "local" : archive, let alias=row.account,let product=row.appId else {return}
        let match=await Task.detached(priority:.utility) {
            let accounts=(try? AccountLedger(scope:scope).read().accounts) ?? []
            return accounts.first{$0.site.rawValue==row.platform && $0.alias==alias && $0.library.contains(where:{$0.id==product})}
        }.value
        guard !Task.isCancelled,personalViewScope==target else {return}
        progressPlayer=match
        progressRecord=match?.library.first{$0.id==product}
    }
    private var playMetric:(String,String) {
        let copies=platformRows
        if let minutes=sourceProduct?.minutes ?? copies.compactMap(\.minutes).max() {
            return (shelfHours(minutes),copies.count>1 ? "账号最长":"游玩时长")
        }
        let rows=recordings
        return (rows.isEmpty ? "—":duration(rows),"记录时长")
    }
    private var ratingMetric:(String,String) {
        (rate(visibleRating),ratingStale ? "上次好评率":"总体好评率")
    }
    private var activeMetric:(String,String) {
        (visibleActivity?.countLabel ?? "—",visibleActivity?.stale==true ? "上次在线":"当前在线")
    }
    private var highlights:[(String,String)] {
        let candidate=sourceProduct ?? (progressScope==personalViewScope ? progressRecord:nil)
        return DetailHighlights.choose(time:playMetric,achievement:DetailHighlights.progress(candidate),
                                       rating:ratingMetric,online:activeMetric,discount:game.displayDiscount)
    }
    private var indicators:[(String,String)] {
        let trackedLow=watch?.price?.currency==game.currency ? watch?.lowest?.label:nil
        let rankLabel=supplementScope==deckScope ? rank.map{"#\($0)"}:nil
        return [
            activeMetric,ratingMetric,
            (trackedLow ?? "—","追踪最低价"),(rankLabel ?? "—","地区热销"),
            (visibleActivity?.peak24.map{$0.formatted()} ?? "—","24h 采样峰值"),
            (rate(visibleRecentRating),recentStale ? "上次近月好评":"近 30 天好评"),
            (visibleRating?.count.map{$0.formatted()} ?? "—","购买评测"),
            playMetric
        ]
    }
    private var overview:some View {
        VStack(alignment:.leading,spacing:14) {
            contentPanel {
                NavigationLink {fullIntro} label:{
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            PlayLogSectionHeading(title:"游戏简介")
                            Spacer()
                            Text("全部").font(.caption.bold())
                            Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont)
                        }
                        Text(verbatim:game.description.isEmpty ? "Steam 暂未提供简介":game.description)
                            .font(PlayLogUI.bodyFont).lineSpacing(3).lineLimit(3)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
                DisclosureGroup {
                    detailTags
                    facts.padding(.top,6)
                } label:{
                    HStack {
                        Text("发行与平台").font(.subheadline.weight(.medium))
                        Spacer()
                        if metadata("发行日期") != "—" {
                            Text(metadata("发行日期")).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        }
                    }.frame(minHeight:40)
                }
                if game.productType=="dlc",let parent=game.parentAppID {
                    NavigationLink {
                        AnyView(SteamDetail(seed:StoreItem(id:parent,name:"本体游戏"),entries:entries,base:base,key:key,shopRegion:region))
                    } label:{nextLabel("查看本体游戏","gamecontroller")}.buttonStyle(.plain)
                }
                Divider()
                mediaLink
            }
            contentPanel {
                DisclosureGroup {
                    shortcuts.padding(.top,6)
                } label:{
                    Label("更多游戏资料",systemImage:"square.grid.2x2").font(.subheadline.weight(.medium)).frame(minHeight:40)
                }
            }
            RelatedGamesStrip(game:game,entries:entries,region:region,base:base,key:key)
        }
    }
    private var market:some View {
        VStack(alignment:.leading,spacing:14) {
            versionsPanel
            if let rating=visibleRating,let total=rating.count,total>0,let positive=rating.positive,
               (0...total).contains(positive) {
                Button {tab="评测"} label:{
                    ReviewBalance(total:total,positive:positive).modifier(PlayLogCard())
                }.buttonStyle(.plain).accessibilityLabel("好评 \(positive) 条，差评 \(total-positive) 条，查看评测")
            }
            let available=indicators.filter{$0.0 != "—" && !$0.0.isEmpty}
            if !available.isEmpty {
                DetailMetricGrid(values:available).accessibilityIdentifier("detail.allMetrics")
            }
            contentPanel {
                NavigationLink {
                    let local=progressScope==personalViewScope
                    let player=sourceAccount ?? (local ? progressPlayer:nil)
                    let product=sourceProduct ?? (local ? progressRecord:nil)
                    SteamPublicAchievementsPage(appID:game.id,initial:game.achievementSamples,gateway:gateway,
                                                title:game.name,account:catalogPlatform=="Steam" ? player:nil,
                                                version:catalogPlatform=="Steam" && platformRows.count==1 ? platformRows.first:nil,
                                                duration:playMetric.0=="—" ? nil:playMetric.0,
                                                earned:catalogPlatform=="Steam" ? product?.earned:nil,
                                                total:catalogPlatform=="Steam" ? (product?.total ?? game.achievementTotal):game.achievementTotal)
                } label:{
                    VStack(alignment:.leading,spacing:4) {
                        nextLabel(game.achievementTotal.map{"游戏成就 · \($0) 项"} ?? "游戏成就","trophy")
                        let currentProduct=sourceProduct ?? (progressScope==personalViewScope ? progressRecord:nil)
                        if catalogPlatform=="Steam",let value=DetailHighlights.progress(currentProduct) {
                            Label(value.0,systemImage:"checkmark.circle").foregroundStyle(accent).font(.caption.monospacedDigit())
                        } else if !game.achievementSamples.isEmpty {
                            HStack(spacing:8) {
                                ForEach(game.achievementSamples.prefix(5)) { row in
                                    AchievementIcon(row:row,appID:game.id,side:40)
                                }
                            }
                        }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("detail.public.achievements")
            }
            DetailPriceHistory(game:game,row:watch)
        }
    }
    @ViewBuilder private var detailSelection:some View {
        if failed {GameStateView("商店资料读取失败"){Task{await loadDetail()}}}
        Picker("游戏详情",selection:$tab) {
            ForEach(["概览","数据","评测"],id:\.self) {Text($0).tag($0)}
        }.pickerStyle(.segmented).gameSelection(tab)
        switch tab {
        case "概览": DetailSection { overview }
        case "数据": DetailSection { market }
        default:summary.modifier(PlayLogCard())
        }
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
                else if !issue.isEmpty { GameStateView(issue){Task{await loadReviews(append:retryReviews)}} }
                else if visiblePage.entries.isEmpty { GameStateView("当前条件下暂无评测",systemImage:"text.bubble") }
                else if reviewPages.next != nil { automaticReviews }
            }.frame(maxWidth:.infinity)
        }
    }

    private var gameScroll: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:visualStyle.gap) {
                gallery.padding(.horizontal,PlayLogUI.pageMargin)
                VStack(alignment:.leading,spacing:PlayLogUI.small) {
                    detailHeading
                    if let consoleOffer { ConsolePrice(site: catalogPlatform, offer: consoleOffer) }
                    storeQuote
                    if tab=="概览",!highlights.isEmpty {
                        DetailMetricGrid(values:highlights).accessibilityIdentifier("detail.highlights")
                    }
                    DetailSection { detailSelection }
                }.padding(.horizontal,PlayLogUI.pageMargin)
                reviewRows
            }.padding(.top,PlayLogUI.tight).padding(.bottom,PlayLogUI.section)
        }.modifier(PlayLogPageSurface())
    }

    private var personal:some View {
        GameStatistics(game:game,context:context,region:region,platform:catalogPlatform,
                       versions:platformRows,sessions:recordings,sourceAccount:sourceAccount,sourceProduct:sourceProduct,
                       activity:personalScope==personalViewScope ? personalActivity:[],
                       failed:personalError && personalScope==personalViewScope,refresh:refreshingStats)
            .id(personalViewScope+[catalogPlatform])
    }

    @MainActor private func loadSupplement() async {
        let scope=deckScope
        if supplementScope != scope {rank=nil;english="";supplementScope=scope}
        async let name=SteamStore.englishTitle(seed.id,region:region,gateway:gateway)
        async let chart=StoreSearch.page(board:"热销",query:"",region:region,start:0)
        let value=try? await name
        guard !Task.isCancelled,scope==deckScope else {return}
        if let value {english=value}
        let ranking=try? await chart
        guard !Task.isCancelled,scope==deckScope else {return}
        rank=ranking?.hits.firstIndex(where:{$0.id==seed.id}).map{$0+1}
    }

    private var detailPage:some View {
        Group {
            if section=="统计" { DetailSection { personal } }
            else { DetailSection { gameScroll } }
        }.modifier(PlayLogPageChrome(title:"游戏详情"))
         .toolbar {
            ToolbarItem(placement:.principal) {
                Picker("详情",selection:$section) {
                    Text("游戏").tag("游戏")
                    Text("统计").tag("统计")
                }.pickerStyle(.segmented).frame(width:158)
            }
            ToolbarItem(placement:.topBarTrailing) {
                ShareLink(item:game.link) {Image(systemName:"square.and.arrow.up").font(.system(size:15,weight:.medium))}
                    .accessibilityLabel("分享游戏")
            }
         }
    }

    private var activePage:some View {
        detailPage.task(id:deckScope) {await loadSupplement()}
         .task(id:deckScope) { await loadDetail() }

         .task(id:pollingScope) {
            guard scene == .active,section=="游戏" else {return}
            while !Task.isCancelled {
                await loadRecent()
                do {try await Task.sleep(for:.seconds(600))} catch {break}
            }
         }
         .task(id:pollingScope) {
            guard scene == .active,section=="游戏" else { return }
            while !Task.isCancelled {
                await loadPlayers()
                do { try await Task.sleep(for:.seconds(90)) } catch { break }
            }
         }
    }

    private var reviewTaskID:[String] { [section,tab]+reviewScope }
    private var activityTaskID:[String] { [section]+personalViewScope }

    var body:some View {
        activePage.task(id:reviewTaskID) {
            guard section=="游戏",tab=="评测",reviewsLoadedScope != reviewScope else {return}
            await loadReviews()
         }
         .onAppear {
            guard seed.id>0,base==nil else {return}
            let key="playlog.discovery.viewed."+region
            let ids=UserDefaults.standard.array(forKey:key) as? [Int] ?? []
            UserDefaults.standard.set([seed.id]+Array(ids.filter{$0 != seed.id}.prefix(39)),forKey:key)
         }
         .task(id:personalViewScope) {await loadProgress()}
         .task(id:libraryRequest) {
            let request=libraryRequest, product=seed.id
            let linked=await Task.detached(priority:.utility){request.resolve()[product] ?? []}.value
            guard !Task.isCancelled,request==libraryRequest,product==seed.id else {return}
            matchedCopies=linked;matchedRequest=request
         }
         .task(id:activityTaskID) { if section=="统计" && catalogPlatform=="Steam" { await loadPersonal() } }
         .refreshable { await refreshDetailPage() }
    }

    @MainActor private func refreshDetailPage() async {
        if section=="统计" {
            refreshingStats+=1
            if catalogPlatform=="Steam" {await loadPersonal()}
            return
        }
        async let a: Void = refreshReviewsIfVisible()
        async let b: Void = loadDetail()
        async let c: Void = loadPlayers()
        async let d: Void = loadRecent()
        async let e: Void = loadDeck()
        _ = await (a,b,c,d,e)
        await loadSupplement()
    }
}


/// Search is a separate route. Unknown years/ratings are not silently treated
/// as matching a filter; pagination exposes further results.
struct StoreSearchScreen:View {
    let entries:[Session]
    let base:URL?
    let key:String
    let region:String
    let versions:[Session]
    let initialTerm:String?
    let matchKey:GOGMatch?
    @AppStorage("playlog.catalogue.gog.links.v1") private var gogMatches=Data()
    @State private var query:String
    init(entries:[Session],base:URL?,key:String,region:String,initialQuery:String="",versions:[Session]=[],matchKey:GOGMatch?=nil) {
        self.matchKey=matchKey
        self.entries=entries
        self.base=base
        self.key=key
        self.region=region
        self.versions=versions
        initialTerm=StoreSearch.nonemptyQuery(initialQuery)
        _query=State(initialValue:initialTerm ?? "")
    }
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
            .glassEffect(.regular.interactive(),in:.capsule)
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
                        GameStateView("搜索游戏",systemImage:"magnifyingglass",description:Text("输入游戏名称或别名"))
                            .accessibilityIdentifier("search.empty")
                    }else {
                        ForEach(matching,id:\.id) { hit in
                            let item=SteamStore.searchItem(hit)
                            let origin = !localOnly && (term == initialTerm || matchKey != nil) ? versions : []
                            GameArtworkLink {
                                SteamDetail(seed:item,entries:entries,base:base,key:key,shopRegion:region,
                                            catalogPlatform:origin.first?.platform ?? "Steam",catalogVersions:origin)
                                        .onAppear {
                                            if !origin.isEmpty,let matchKey,GOGMatch.links(gogMatches)[matchKey] != item.id {
                                                gogMatches=matchKey.setting(item.id,in:gogMatches)
                                            }
                                        }
                            } label: {
                                if localOnly {
                                    // A local query doesn't download covers or contact
                                    // the storefront. The detail link explicitly does.
                                    HStack(spacing: PlayLogUI.small) {
                                        Label(hit.name, systemImage: "gamecontroller")
                                            .font(PlayLogUI.sectionTitle).fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        Text("商店详情").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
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
                                GameLoadingLine("正在搜索")
                                Spacer()
                                Button("停止"){ticket=UUID();loading=false;issue="已停止搜索"}
                            }
                        }else if !issue.isEmpty {
                            GameStateView(issue){Task{await load(more:retryMore)}}
                        }else if pages.paused {
                            Button("继续查找符合筛选的游戏") {
                                pages.filtersChanged()
                                Task { await load(more: true) }
                            }
                            if hasFilters {Button("清除筛选"){year=0;genre="";positive=0}}
                        }else if pages.next != nil {automaticPage}
                        else if loadedCriteria==criteria && matching.isEmpty {
                            GameStateView(localOnly ? "已入库的 Steam 游戏中没有匹配项" : "没有匹配游戏",systemImage:"magnifyingglass")
                        }
                    }
                }.padding(PlayLogUI.pageMargin)
            }.scrollDismissesKeyboard(.interactively)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"搜索游戏"))
         .task(id:criteria){
             if loadedCriteria != criteria || !issue.isEmpty {await load()}
         }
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
    var facet:StoreSearch.Facet?=nil
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @State private var games=[StoreItem]()
    @State private var pages=PageWindow<Int>()
    @State private var firstPage=true
    @State private var finished=false
    @State private var ticket=UUID()
    @State private var loading=false
    @State private var issue=""
    private var title:String {facet?.title ?? (expansion ? "DLC 与扩展":"相似游戏")}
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
            } else if let facet {
                let page=try await StoreSearch.page(board:"",query:"",region:region,start:cursor,facet:facet)
                try Task.checkCancellation()
                incoming=page.hits.map(SteamStore.searchItem)
                next=page.next
            }else{
                guard let tag=StoreSearch.tag(parent.genres+parent.searchTags) else {
                    issue="未获取到可用于匹配的游戏类型";finished=true;return
                }
                let page=try await StoreSearch.page(board:"热销",query:"",region:region,start:cursor,tag:tag)
                try Task.checkCancellation()
                incoming=page.hits.map(SteamStore.searchItem)
                next=page.next
            }
            guard !Task.isCancelled,ticket==active else {return}
            var seen=Set(games.map(\.id));if facet==nil {seen.insert(parent.id)}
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
            ForEach(games) {game in
                NavigationLink {
                    AnyView(SteamDetail(seed:game,entries:entries,base:base,key:key,shopRegion:region))
                } label:{DiscoverTile(item:game,row:true,isOwned:ownedIDs.contains(game.id))}
            }
            if loading {ProgressView()}
            else if !issue.isEmpty {Button(issue){Task{await load()}}.disabled(finished)}
            else if !finished {automaticPage}
            else if games.isEmpty {GameStateView("暂无可显示的内容",systemImage:"rectangle.stack")}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:title))
         .task{if firstPage {await load()}}
         .onDisappear {ticket=UUID();loading=false}
    }
}

private struct ReviewBalance:View {
    let total,positive:Int
    var compact=false
    @Environment(\.dynamicTypeSize) private var size
    var body:some View {
        let fraction=Double(positive)/Double(max(1,total))
        let axis=size.isAccessibilitySize ? AnyLayout(VStackLayout()):AnyLayout(HStackLayout(spacing:14))
        axis {
            if !compact {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.16),lineWidth:7)
                    Circle().trim(from:0,to:CGFloat(fraction)).stroke(Color.green,style:StrokeStyle(lineWidth:7,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                    Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(PlayLogUI.sectionTitle).gameNumber(positive).minimumScaleFactor(0.6).lineLimit(1)
                }.frame(width:72,height:72).padding(4)
            }
            VStack(spacing:6) {
                LabeledContent("好评",value:positive.formatted())
                ProgressView(value:fraction).tint(.green)
                LabeledContent("差评",value:(total-positive).formatted())
                ProgressView(value:1-fraction).tint(.orange)
            }.font(.subheadline.monospacedDigit())
        }
    }
}
