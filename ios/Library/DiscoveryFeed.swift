import SwiftUI

enum DiscoveryFeed {
    // Reject tiny capsules and tall posters before scaling into a wide page.
    static func fitsBanner(width:Int,height:Int)->Bool {
        guard width>=760,height>=300 else {return false}
        return (1.45...3.4).contains(Double(width)/Double(height))
    }

    static let sections = ["热销", "特惠", "新品", "即将推出"]
    static let charts = ["销量榜", "最受欢迎榜", "最受期待榜"]
    static let chartBoards = ["销量榜": "热销", "最受欢迎榜": "近期热门", "最受期待榜": "最受期待"]

    static func merge(_ rows: [StoreItem], with extra: [StoreItem], board: String) -> [StoreItem] {
        let byID = Dictionary(extra.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<Int>()
        return rows.compactMap { source -> StoreItem? in
            guard seen.insert(source.id).inserted else { return nil }
            var item = source
            if let other = byID[item.id] {
                if item.price == nil, let quote = other.price {
                    item.price = quote
                    item.amount = other.amount
                    item.currency = other.currency
                    item.original = other.original
                    item.discount = other.discount
                }
                let equalAmount = item.amount != nil && item.amount == other.amount
                let equalQuote = item.price != nil && item.price == other.price
                if equalQuote || equalAmount {
                    item.amount = item.amount ?? other.amount
                    item.currency = item.currency ?? other.currency
                    item.original = item.original ?? other.original
                    if item.discount == 0 { item.discount = other.discount }
                    item.saleStart = item.saleStart ?? other.saleStart
                    item.saleEnd = item.saleEnd ?? other.saleEnd
                }
                if item.searchTags.isEmpty { item.searchTags = other.searchTags }
                if item.genres.isEmpty { item.genres = other.genres }
                item.searchPositivePercent = item.searchPositivePercent ?? other.searchPositivePercent
                item.reviewCount = item.reviewCount ?? other.reviewCount
                item.productType = item.productType ?? other.productType
                item.parentAppID = item.parentAppID ?? other.parentAppID
                item.comingSoon = item.comingSoon ?? other.comingSoon
                item.releaseStamp = item.releaseStamp ?? other.releaseStamp
                item.releaseLabel = item.releaseLabel ?? other.releaseLabel
                item.searchYear = item.searchYear ?? other.searchYear
                item.image = item.image ?? other.image
            }
            if let stamp = item.releaseStamp, stamp > 0 {
                let date = Date(timeIntervalSince1970: TimeInterval(stamp))
                item.releaseLabel = item.releaseLabel ?? date.formatted(date: .abbreviated, time: .omitted)
                item.searchYear = item.searchYear ?? Calendar(identifier: .gregorian).component(.year, from: date)
                item.comingSoon = date > .now
            }
            if board == "即将推出" || board == "最受期待" { item.comingSoon = true }
            return item
        }
    }

    static func mapped(_ rows:[Session],scope:String,links:Data,groups:[GameGroup],index:CatalogueVersionIndex)->Set<Int> {
        Set(versions(rows,scope:scope,links:links,groups:groups,index:index).keys)
    }

    // Only a confirmed product link can transfer an ownership hint. A title
    // match by itself must never become a license or a personal play record.
    static func versions(_ rows:[Session],scope:String,links:Data,groups:[GameGroup],index:CatalogueVersionIndex)->[Int:[Session]] {
        let preferences=GOGMatch.links(links)
        var grouped=[GroupMember:Set<Int>]()
        for group in groups {
            let steam=Set(group.members.filter{$0.platform=="steam"}.compactMap{Candidate.steamProduct($0.appId)})
            guard steam.count==1 else {continue}
            for member in group.members {grouped[member,default:[]].formUnion(steam)}
        }
        var result=[Int:[Session]]()
        for row in rows where row.kind=="library" && row.deleted != true {
            guard let product=row.appId else {continue}
            let member=GroupMember(platform:row.platform.lowercased(),appId:product)
            var ids=grouped[member] ?? []
            if let key=GOGMatch(row,scope:scope),let id=preferences[key] {ids.insert(id)}
            if let id=index.steamID(row) {ids.insert(id)}
            if ids.count==1,let id=ids.first {result[id,default:[]].append(row)}
        }
        return result
    }

    static func recommended(_ groups: [String:[StoreItem]], owned: Set<Int>, genres: Set<String>, period: Int,
                            viewed:Set<Int>=[],online:[Int:Int]=[:]) -> [StoreItem] {
        var seen = Set<Int>()
        func eligible(_ item: StoreItem) -> Bool {
            guard item.id > 0, item.comingSoon != true, item.parentAppID == nil,
                  item.productType == nil || item.productType == "game",
                  (item.searchPositivePercent ?? 100) >= 70 else { return false }
            return seen.insert(item.id).inserted
        }
        // Keep storefront rank within each tier. Daily/weekly rotation is
        // restricted to the leading titles, never the whole mixed feed.
        let sellers = (groups["热销"] ?? []).filter(eligible)
        let fresh = sellers.filter { !owned.contains($0.id) }
        // Keep the storefront as the prior. Within the leading games let
        // broad positive feedback and verified concurrency refine the order.
        func score(_ index:Int,_ item:StoreItem)->Double {
            let reach=log10(Double(max(0,item.reviewCount ?? 0))+1)
            let live=log10(Double(max(0,online[item.id] ?? 0))+1)
            return Double(item.searchPositivePercent ?? 70)+reach*3+live*2-Double(index)*1.5
        }
        let ranked=fresh.enumerated().sorted { a,b in
            let x=score(a.offset,a.element),y=score(b.offset,b.element)
            return x==y ? a.offset<b.offset:x>y
        }.map(\.element)
        func acclaimed(_ item: StoreItem) -> Bool {
            (item.searchPositivePercent ?? 0) >= 80 && (item.reviewCount ?? 0) >= 1000
        }
        let strong = ranked.filter(acclaimed)
        let other = ranked.filter { !acclaimed($0) && $0.searchPositivePercent != nil }
        let unscored = ranked.filter { $0.searchPositivePercent == nil }
        let pool = strong.isEmpty ? other : strong
        let width = min(6, pool.count)
        let head = pool.prefix(width)
        func rotate(_ values:[StoreItem])->[StoreItem] {
            guard !values.isEmpty else {return []}
            let start=max(0,period) % values.count
            return Array(values.dropFirst(start))+Array(values.prefix(start))
        }
        let relevant=head.filter{!genres.isDisjoint(with:$0.genres + $0.searchTags)}
        let rest=head.filter{genres.isDisjoint(with:$0.genres + $0.searchTags)}
        var result=rotate(relevant)+rotate(rest)
        result.append(contentsOf: pool.dropFirst(width))
        if !strong.isEmpty { result.append(contentsOf: other) }
        if result.count < 6 {
            let backup = (groups["特惠"] ?? []) + (groups["新品"] ?? [])
            result.append(contentsOf: backup.filter { !owned.contains($0.id) && acclaimed($0) && eligible($0) })
        }
        // A single unowned title is preferable to padding with purchases.
        if result.isEmpty {
            let prefix=unscored.prefix(6)
            let offset=prefix.isEmpty ? 0 : period % prefix.count
            result=Array(prefix.dropFirst(offset))+Array(prefix.prefix(offset))+Array(unscored.dropFirst(6))
        } else {result.append(contentsOf:unscored)}
        guard !viewed.isEmpty else {return result}
        return result.filter{!viewed.contains($0.id)} + result.filter{viewed.contains($0.id)}
    }
}

/// The cached first page may already be in the hero. A page with no *visible* games
/// still advances, but a server repeating the same products must not spin forever.
struct RecommendationPages {
    private(set) var next:Int?=0
    private var pages=Set<[Int]>()
    private var seen=Set<Int>()
    private(set) var items=[StoreItem]()

    mutating func receive(start:Int,products:[StoreItem],following:Int?,excluding:Set<Int>) {
        guard start==next else {return}
        let ids=products.map(\.id)
        if !ids.isEmpty && !pages.insert(ids.sorted()).inserted {next=nil;return}
        let fresh=DiscoveryFeed.recommended(["热销":products],owned:excluding,genres:[],period:0)
        for item in fresh where seen.insert(item.id).inserted {items.append(item)}
        next=following.flatMap{$0>start ? $0:nil}
    }
}

struct RecommendationTail<Batch:View>:View {
    let region:String
    let excluding:Set<Int>
    @ViewBuilder let batch:([StoreItem])->Batch
    @State private var pages=RecommendationPages()
    @State private var failed=false
    @State private var visible=false

    @MainActor private func advance() async {
        guard visible,!failed,let cursor=pages.next else {return}
        do {
            // Give the footer a layout pass after appending. Cancel if it moved off screen.
            try await Task.sleep(for:.milliseconds(140))
            guard visible else {return}
            let response=try await StoreSearch.page(board:"热销",query:"",region:region,start:cursor)
            try Task.checkCancellation()
            pages.receive(start:cursor,products:response.hits.map(SteamStore.searchItem),
                          following:response.next,excluding:excluding)
        } catch {
            if !Task.isCancelled {failed=true}
        }
    }
    var body:some View {
        let games=pages.items.filter{!excluding.contains($0.id)}
        ForEach(Array(stride(from:0,to:games.count,by:6)),id:\.self) { index in
            batch(Array(games[index..<min(games.count,index+6)]))
        }
        if pages.next != nil {
            Group {
                if failed {
                    Button("继续加载推荐") {failed=false}.buttonStyle(.bordered)
                } else {
                    ProgressView().accessibilityLabel("加载更多推荐")
                }
            }.frame(maxWidth:.infinity,minHeight:44)
             .onScrollVisibilityChange(threshold:0.1) {visible=$0}
             .task(id:visible && !failed ? pages.next:nil) {await advance()}
        }
    }
}

struct DiscoveryList: View {
    let title: String
    let items: [StoreItem]
    let context: GameContext
    let region: String
    let owned: Set<Int>
    var recommendationExclusions:Set<Int>?=nil
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(items) { item in
                    NavigationLink {
                        SteamDetail(seed: item, entries: context.rows, base: context.base, key: context.key, shopRegion: region)
                    } label: {
                        if title == "安利墙" {
                            ReviewRow(item: item, context: context)
                        } else {
                            DiscoverTile(item: item, row: true, isOwned: owned.contains(item.id))
                        }
                    }.buttonStyle(.plain)
                }
                if let blocked=recommendationExclusions {
                    RecommendationTail(region:region,excluding:blocked) { games in
                        ForEach(games) {item in
                            NavigationLink {
                                SteamDetail(seed:item,entries:context.rows,base:context.base,key:context.key,shopRegion:region)
                            } label:{
                                DiscoverTile(item:item,row:true,isOwned:false)
                            }.buttonStyle(.plain)
                        }
                    }.id(region)
                }
            }.padding(.horizontal, 14)
        }.modifier(PlayLogPageChrome(title: title))
    }

    private struct ReviewRow: View {
        let item: StoreItem
        let context: GameContext
        @Environment(\.playlogProof) private var proof
        var body: some View { DiscoveryOpinion(item: item, gateway: context.gateway(proof)) }
    }
}
