import SwiftUI

struct GameContext {
    let rows: [Session]
    let base: URL?
    let key: String
    let archive: String?

    var scope: ActivityScope { ActivityScope(base: base, key: key, archive: archive) }
    func gateway(_ proof: Archive.Proof?) -> SteamStore.Gateway? {
        base.map { SteamStore.Gateway(base: $0, key: key, archive: archive, proof: proof) }
    }
}

// A reversible catalogue preference. Never turns a GOG purchase into a Steam copy.
struct GOGMatch:Codable,Hashable {
    let scope,account,product:String
    init?(_ row:Session,scope:String?) {
        guard let scope,!scope.isEmpty,row.platform=="GOG",row.kind=="library",row.deleted != true,
              let product=row.appId,!product.isEmpty else {return nil}
        self.scope=scope;account=row.account ?? "";self.product=product
    }
    static func links(_ data:Data)->[Self:Int] {
        ((try? JSONDecoder().decode([Self:Int].self,from:data)) ?? [:]).filter{ $0.value>0 && $0.value<=Int(UInt32.max) }
    }
    func setting(_ value:Int?,in data:Data)->Data {
        var values=Self.links(data)
        if !data.isEmpty && (try? JSONDecoder().decode([Self:Int].self,from:data)) == nil {return data}
        values[self]=value
        return (try? JSONEncoder().encode(values)) ?? data
    }
}

struct CataloguePage<Personal: View>: View {
    let versions: [Session]
    let context: GameContext
    @ViewBuilder let personal: () -> Personal
    @EnvironmentObject private var journal: PlayerJournalModel
    @Environment(\.playlogProof) private var proof
    @AppStorage("steamRegion") private var region = "cn"
    @State private var item: StoreItem?
    @State private var loading = true
    @State private var failed = false
    @State private var retry = 0
    @AppStorage("playlog.catalogue.gog.links.v1") private var matches=Data()
    private var matchKey:GOGMatch? {
        let keys=Set(versions.compactMap {GOGMatch($0,scope:context.base==nil ? "local":context.archive)})
        guard keys.count==1,!versions.contains(where:{$0.platform != "GOG"}) else {return nil}
        return keys.first
    }
    private var catalogueSearch:some View {
        StoreSearchScreen(entries:context.rows,base:context.base,key:context.key,region:region,
                          initialQuery:versions.first?.title ?? "",versions:versions,matchKey:matchKey)
    }
    var body: some View {
        Group {
            if let item {
                SteamDetail(seed: item, entries: context.rows, base: context.base, key: context.key,
                            catalogPlatform: versions.first?.platform ?? "Steam",catalogVersions:versions,
                            receiveGenres: { names in
                                if let row = versions.first { journal.rememberGenres(names, for: row, expected: context.scope) }
                            })
            } else if loading {
                GameLoadingLine("正在打开游戏详情")
            } else {
                List {
                    Section {
                        Text(versions.first?.title ?? "游戏详情").font(PlayLogUI.pageTitle)
                        Text(failed ? "暂时无法读取 Steam 资料" : "没有唯一匹配的 Steam 条目")
                            .foregroundStyle(.secondary)
                        if failed { Button("重试") { retry += 1 } }
                        NavigationLink {
                            catalogueSearch
                        } label: { Label("在 Steam 中搜索", systemImage: "magnifyingglass") }
                    }
                    personal()
                }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: "游戏详情"))
            }
        }.toolbar {
            if item != nil {
                ToolbarItem(placement: .topBarTrailing) { personal() }
                if let matchKey {
                    ToolbarItem(placement:.topBarTrailing) {
                        Menu {
                            NavigationLink {catalogueSearch} label:{Label("重新匹配",systemImage:"magnifyingglass")}
                            if GOGMatch.links(matches)[matchKey] != nil {
                                Button("解除资料关联",systemImage:"link.badge.minus") {
                                    matches=matchKey.setting(nil,in:matches)
                                    item=nil;failed=false;loading=false
                                }
                            }
                        } label:{Label("Steam 资料关联",systemImage:"link")}
                    }
                }
            }
        }.task(id: retry) { await resolve() }
    }

    // A public catalog result can drive the detail page, never the account, app ID or play ledger.
    @MainActor private func resolve() async {
        loading = true
        failed = false
        defer { loading = false }
        if let matchKey,let id=GOGMatch.links(matches)[matchKey] {
            item=StoreItem(id:id,name:versions.first?.title ?? "")
            return
        }
        let scope = context.base == nil ? "local" : context.archive ?? "unverified"
        let index = CatalogueVersionIndex((try? AccountLedger(scope: scope).read().accounts) ?? [])
        let ids = Set(versions.compactMap { index.steamID($0) })
        if ids.count == 1, let id = ids.first {
            item = StoreItem(id: id, name: versions.first?.title ?? "")
            return
        }
        guard ids.isEmpty, let row = versions.first,
              row.kind == "library" || LibrarySite(rawValue: row.platform) != nil || row.platform == "Amazon Games",
              let title = StoreSearch.nonemptyQuery(row.title) else { return }
        do {
            if let gateway = context.gateway(proof) {
                let hits = try await SteamStore.browse(title, region: region, gateway: gateway)["搜索"] ?? []
                let candidates = hits.map { StoreSearch.Hit(id: $0.id, name: $0.name, price: nil) }
                if let match = StoreSearch.exactMatch(title, hits: candidates) {
                    item = hits.first { $0.id == match.id }
                }
            } else if let match = try await StoreSearch.catalogueMatch(title) {
                item = SteamStore.searchItem(match)
            }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

struct HomeGameDetail: View {
    @Environment(\.computerLibrary) private var computers
    let row: Session
    let context: GameContext
    var ledger:GamePurchases?=nil
    var work:GameEditionSet?=nil
    @EnvironmentObject private var model: PlayerJournalModel
    var body: some View {
        if row.platform=="本地",let id=row.appId,id.hasPrefix("pc:"),
           let item=computers.games.first(where:{"pc:"+$0.id==id}) {
            ComputerDetail(item:item)
        } else {
            CataloguePage(versions: [row], context: context) {
                if ledger != nil || work != nil {
                    Menu {
                        if let ledger {
                            Text(ledger.source(row.id)+(ledger.amounts[row.id].map{" · 实付 "+computerMoney($0)} ?? ""))
                        }
                        if let work {
                            NavigationLink {ComputerTimeline(work:work)} label:{Label("游玩时间线",systemImage:"clock.arrow.circlepath")}
                        }
                        personalLink
                    } label:{Label("我的记录",systemImage:"person.crop.circle")}
                } else {personalLink}
            }
        }
    }
    private var personalLink:some View {
        NavigationLink {
            PersonalProfileEditor(row:row,profile:model.profile(PersonalIdentity(row)))
        } label:{Label("个人档案",systemImage:"person.crop.circle")}
    }
}

struct HomeCover: View {
    let row: Session
    var body: some View {
        GameCover(title: row.title, source: row.cover ?? "",
                  steam: row.platform == "Steam" ? Int(row.appId ?? "") : nil, shape: .wide)
            .aspectRatio(1.78, contentMode: .fit)
    }
}

struct HomeGameList: View {
    let title: String
    let games: [HomeGame]
    let context: GameContext
    @State private var query = ""
    var body: some View {
        let matches = query.isEmpty ? games : games.filter { $0.row.title.localizedCaseInsensitiveContains(query) }
        List {
            ForEach(Array(matches.enumerated()), id: \.offset) { _, game in
                NavigationLink {
                    HomeGameDetail(row: game.row, context: context)
                } label: {
                    HStack(spacing: 12) {
                        HomeCover(row: game.row).frame(width: 98).clipShape(.rect(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(game.row.title).font(PlayLogUI.sectionTitle)
                            Text(game.subtitle).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.searchable(text: $query, prompt: "搜索游戏")
            .overlay { if matches.isEmpty { GameStateView("暂无游戏", systemImage: "gamecontroller") } }
            .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: title))
    }
}

struct GameRail: View {
    let title: String
    let games: [HomeGame]
    let context: GameContext
    var empty = "暂无游玩记录"
    var random = false
    var large = false
    var poster = false
    var open:(@MainActor (PlayLogRootRoute)->Void)?=nil
    var picks:[HomeGame]?=nil
    @State private var order = [Int]()
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogLayout) private var layout

    @Environment(\.gameWidgetSize) private var density
    @State private var current:String?
    @State private var pickIndex=0
    private var preview: [HomeGame] {
        if random { return order.prefix(8).compactMap { games.indices.contains($0) ? games[$0] : nil } }
        return Array(games.prefix(8))
    }

    @ViewBuilder private func tile(_ game: HomeGame) -> some View {
        if poster,open != nil {
            PlayLogRootLink(coverZoom:true) {HomeGameDetail(row:game.row,context:context)} label:{
                VStack(alignment: .leading, spacing: 7) {
                    GameCover(title: game.row.title, source: game.row.cover ?? "",
                              steam: game.row.platform == "Steam" ? Int(game.row.appId ?? "") : nil, shape: .poster)
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                    Text(game.row.title).font(PlayLogUI.itemTitle).lineLimit(1)
                    Text(game.row.platform).font(PlayLogUI.noteFont).foregroundStyle(.secondary).lineLimit(1)
                }.frame(width: size.isAccessibilitySize ? 156 : (density=="大号" ? 136:(density=="紧凑" ? 86:106)))
                 .contentShape(Rectangle())
                 .accessibilityElement(children: .combine)
            }.buttonStyle(.plain).accessibilityIdentifier("home.library."+game.row.id)
        } else {
            PlayLogRootLink(coverZoom:true) { HomeGameDetail(row:game.row,context:context) } label:{
            HomeCover(row: game.row)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.row.title).font(PlayLogUI.itemTitle).lineLimit(2)
                        Text(game.subtitle).font(.caption.weight(.medium)).lineLimit(2)
                    }.foregroundStyle(.white).padding(12).padding(.top, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.89)], startPoint: .top, endPoint: .bottom))
                }.clipShape(.rect(cornerRadius: layout.radius))
                .frame(width: size.isAccessibilitySize ? 304 : (density=="紧凑" ? 175:(large || density=="大号" ? 278 : 222)))
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(game.row.title + "，" + game.subtitle)
            }.buttonStyle(.plain)
        }
    }

    private func hero(_ games:[HomeGame])->some View {
        let active=games.first{$0.id==current} ?? games.first
        let urls=active.map { game in
            GameImages.sources(game.row.cover ?? "",steam:game.row.platform=="Steam" ? Int(game.row.appId ?? ""):nil,shape:.hero)
        } ?? []
        return ScrollView(.horizontal,showsIndicators:false) {
            LazyHStack(spacing:0) {
                ForEach(games) { game in
                    PlayLogRootLink(coverZoom:true) { HomeGameDetail(row:game.row,context:context) } label:{
                        GameCover(title:game.row.title,source:game.row.cover ?? "",
                                  steam:game.row.platform=="Steam" ? Int(game.row.appId ?? ""):nil,shape:.hero)
                        .modifier(PlayLogDetailArtwork(title:game.row.title,subtitle:game.row.platform+" · "+game.subtitle))
                        .overlay(alignment:.topTrailing) {
                            if games.count>1,let i=games.firstIndex(where:{$0.id==game.id}) {
                                Text("\(i+1) / \(games.count)").font(.caption2.bold().monospacedDigit()).foregroundStyle(.white)
                                    .padding(8).background(.black.opacity(0.5),in:.capsule).padding(12)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).containerRelativeFrame(.horizontal)
                }
            }.scrollTargetLayout()
        }.scrollTargetBehavior(.paging).scrollPosition(id:$current,anchor:.center)
         .aspectRatio(size.isAccessibilitySize ? 1.1:(density=="大号" ? 1.55:2.05),contentMode:.fit)
         .artworkWash(Array(urls.prefix(1)))
    }
    private func suggestion(_ options:[HomeGame])->some View {
        let sample=options[pickIndex % options.count]
        return HStack {
            PlayLogRootLink(coverZoom:true) {HomeGameDetail(row:sample.row,context:context)} label:{
                HStack(spacing:12) {
                    HomeCover(row:sample.row).frame(width:86,height:48).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                    VStack(alignment:.leading,spacing:4) {
                        Text(sample.row.title).font(PlayLogUI.itemTitle).lineLimit(2)
                        Text(sample.subtitle).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if options.count>1 {
                Button("换一款",systemImage:"shuffle"){pickIndex=(pickIndex+1)%options.count}
                    .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44).buttonStyle(.borderless)
            }
        }.gameSelection(pickIndex)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let heading = size >= .xxLarge && picks != nil
                ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                : AnyLayout(HStackLayout(spacing:7))
            heading {
                PlayLogSectionHeading(title: title)
                if size < .xxLarge || picks == nil {Spacer(minLength:0)}
                if let picks,let open {
                    Button {
                        open(PlayLogRootRoute {HomeGameList(title:"今天玩什么",games:picks,context:context)})
                    } label: {
                        Label("今天玩什么",systemImage:"dice").font(.caption.weight(.semibold))
                            .padding(.horizontal,10).frame(minHeight:32)
                            .glassEffect(.regular.interactive(),in:.capsule)
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("today.picks")
                }
                if random && games.count > 1 {
                    Button { order = games.indices.shuffled() } label: {
                        Label("换一批", systemImage: "shuffle").labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }.buttonStyle(.borderless)
                }
                if games.count > 1 {
                    PlayLogRootLink {
                        HomeGameList(title: title, games: games, context: context)
                    } label: { Text("更多").font(PlayLogUI.itemTitle).frame(minHeight: 44) }
                    .buttonStyle(.borderless)
                }
            }
            if games.isEmpty {
                GameStateView(empty,systemImage:"gamecontroller").modifier(PlayLogCard(inset:0))
            } else if title==TodayModule.recent.title && density != "紧凑" {
                hero(RecentPlayPreview.spotlight(games))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(preview.enumerated()), id: \.offset) { _, game in tile(game) }
                    }.scrollTargetLayout()
                }.scrollTargetBehavior(.viewAligned)
            }
            if let picks,!picks.isEmpty,density != "紧凑" {suggestion(picks)}
        }.onChange(of: games.count, initial: true) { _, _ in
            if random { order = games.indices.shuffled() }
        }
    }
}

struct NewReleaseRail: View {
    let context: GameContext
    @Environment(\.playlogProof) private var proof
    @AppStorage("steamRegion") private var region = "cn"
    @State private var games = [HomeGame]()
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    var body: some View {
        Group {
            if loading { GameLoadingLine("正在读取 Steam 新品") }
            else if failed { Button("新游上架 · 重新加载") { attempt += 1 } }
            else { GameRail(title: "新游上架", games: games, context: context, empty: "当前地区暂无新品") }
        }.task(id: region + String(attempt)) {
            let target = region
            loading = true
            do {
                let items = try await SteamStore.browse("", region: target, gateway: context.gateway(proof))["新品"] ?? []
                guard !Task.isCancelled, target == region else { return }
                games = items.compactMap { item in
                    guard let game = RecordingChoice.publicSteam(id: item.id, title: item.name, cover: item.image) else { return nil }
                    return HomeGame(row: game.game, subtitle: item.price ?? "Steam")
                }
                failed = false
            } catch { if Task.isCancelled { return }; failed = true }
            loading = false
        }
    }
}

private extension RecentPlayPreview {
    static func spotlight(_ games:[HomeGame])->[HomeGame] {
        var seen=Set<PersonalIdentity>(), result=[HomeGame]()
        for item in games where seen.insert(PersonalIdentity(item.row)).inserted {
            result.append(item)
            if result.count==8 {break}
        }
        return result
    }
}
