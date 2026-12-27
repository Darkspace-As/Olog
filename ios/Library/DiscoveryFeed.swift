import SwiftUI

enum DiscoveryFeed {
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

    static func recommended(_ groups: [String:[StoreItem]], owned: Set<Int>, genres: Set<String>, period: Int) -> [StoreItem] {
        let lists = sections.map { groups[$0] ?? [] }
        let pool = (0..<(lists.map(\.count).max() ?? 0)).flatMap { index in
            lists.compactMap { $0.indices.contains(index) ? $0[index] : nil }
        }
        var unique = Set<Int>()
        let available = pool.filter { unique.insert($0.id).inserted && !owned.contains($0.id) }
        let prioritized = (available.isEmpty ? merge(pool, with: [], board: "") : available).sorted {
            !genres.isDisjoint(with: $0.genres + $0.searchTags) && genres.isDisjoint(with: $1.genres + $1.searchTags)
        }
        let window = min(prioritized.count, 24)
        guard window > 0 else { return [] }
        let start = period % window
        var result = Array(prioritized[start..<window])
        result.append(contentsOf: prioritized.prefix(start))
        result.append(contentsOf: prioritized.dropFirst(window))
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
