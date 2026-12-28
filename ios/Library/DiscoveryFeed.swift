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

    static func recommended(_ groups: [String:[StoreItem]], owned: Set<Int>, genres: Set<String>, period: Int) -> [StoreItem] {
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
        let ranked = fresh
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
        return result
    }
}

struct DiscoveryList: View {
    let title: String
    let items: [StoreItem]
    let context: GameContext
    let region: String
    let owned: Set<Int>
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
