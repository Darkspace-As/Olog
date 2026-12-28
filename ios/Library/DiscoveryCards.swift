import SwiftUI

struct StoreBadge: View {
    let text: String
    var color: Color = .black.opacity(0.74)
    var body: some View {
        Text(text).font(.caption2.bold()).monospacedDigit().lineLimit(1)
            .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 3)
            .background(color, in: RoundedRectangle(cornerRadius:PlayLogUI.compactRadius))
    }
}

struct StoreCoverMarks: ViewModifier {
    let site: LibrarySite
    let discount: Int?
    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            PlatformMark(site: site, size: 13).foregroundStyle(.white).padding(4)
                .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius:PlayLogUI.controlRadius))
        }.overlay(alignment: .topTrailing) {
            if let discount { StoreBadge(text: "−\(discount)%") }
        }.clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

struct CompactQuote: View {
    let price: String
    let original: String?
    let discount: Int?
    var body: some View {
        HStack(spacing: 4) {
            Text(price).font(.footnote.bold()).layoutPriority(1)
            if let original, original != price {
                Text(original).font(.caption2).strikethrough().foregroundStyle(.secondary)
            }
            if let discount { StoreBadge(text: "−\(discount)%", color: Color(red: 0.03, green: 0.45, blue: 0.32)).layoutPriority(1) }
        }.lineLimit(1).minimumScaleFactor(0.78).monospacedDigit()
    }
}

extension StoreItem {
    var quoteLabel: String {
        if let price, !price.isEmpty { return price }
        if discoveryAmount == 0 && comingSoon != true { return "免费" }
        if let releaseLabel, comingSoon == true { return releaseLabel + " 上线" }
        return comingSoon == true ? "待公布" : "暂未报价"
    }
    var tagLine: String {
        let tags = genres.isEmpty ? searchTags : genres
        if !tags.isEmpty { return tags.prefix(3).joined(separator: " · ") }
        return releaseLabel ?? searchYear.map { "\($0) 年" } ?? "Steam"
    }
}

struct DiscoverTile: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    let item: StoreItem
    let row: Bool
    let isOwned: Bool
    var chart = false
    var body: some View {
        let horizontal = row && !type.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        layout {
            GameCover(title: item.name, source: item.header, steam: item.id, resolution: horizontal ? .thumbnail : .display)
                .aspectRatio(2, contentMode: .fit)
                .frame(width: horizontal ? (width == .regular ? 170 : 128) : nil)
                .modifier(StoreCoverMarks(site: .steam, discount: row ? item.displayDiscount : nil))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.name).font(row ? .subheadline.weight(.semibold) : .footnote.weight(.semibold)).lineLimit(1)
                    if isOwned { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).font(.caption2).accessibilityLabel("已入库") }
                }
                HStack(spacing: 4) {
                    CompactQuote(price: item.quoteLabel, original: item.original, discount: row ? nil : item.displayDiscount)
                    if chart, let count = item.reviewCount {
                        Spacer(minLength: 1)
                        Text(count.formatted(.number.notation(.compactName)) + " 评价")
                            .font(.caption2.bold()).foregroundStyle(Color.accentColor)
                            .padding(4).background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius:PlayLogUI.controlRadius))
                            .accessibilityLabel("Steam \(count) 条评价").fixedSize()
                    }
                }
                if !chart {
                    HStack(spacing: 5) {
                        Text(item.tagLine).font(.caption2).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        if let positive = item.searchPositivePercent {
                            Text("好评 \(positive)%").font(.caption2.weight(.medium)).foregroundStyle(.secondary).layoutPriority(1)
                        }
                        if row, let remaining = item.remaining {
                            Text(remaining).font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor).layoutPriority(1)
                        }
                    }.lineLimit(1).minimumScaleFactor(0.8)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct DiscoverBanner: View {
    let item: StoreItem
    var body: some View {
        GameCover(title: item.name, source: item.header, steam: item.id, shape: .hero)
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.05), .black.opacity(0.94)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .topTrailing) {
                if let remaining = item.remaining { StoreBadge(text: remaining).padding(12) }
            }.overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.name).font(.headline.bold()).lineLimit(1)
                    HStack {
                        Text(item.tagLine).font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        CompactQuote(price: item.quoteLabel, original: item.original, discount: item.displayDiscount).layoutPriority(1)
                    }
                }.foregroundStyle(.white).environment(\.colorScheme, .dark).padding(14)
            }.clipShape(.rect(cornerRadius: PlayLogUI.featureRadius))
    }
}

struct DiscoveryOpinion: View {
    let item: StoreItem
    let gateway: SteamStore.Gateway?
    @State private var opinion: SteamOpinion?
    @State private var done = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GameCover(title: item.name, source: item.header, steam: item.id)
                .aspectRatio(2.14, contentMode: .fit).clipShape(.rect(cornerRadius:PlayLogUI.cardRadius))
            HStack {
                Text(item.name).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                if let rate = item.searchPositivePercent { Text("好评 \(rate)%").font(.caption.bold()).foregroundStyle(Color.accentColor) }
            }
            if let opinion {
                HStack {
                    Label(opinion.positive ? "玩家推荐" : "玩家不推荐", systemImage: opinion.positive ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    if let minutes = opinion.minutes { Text("游玩 \(minutes / 60) 小时") }
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(opinion.text).font(.footnote).lineLimit(3, reservesSpace: true).multilineTextAlignment(.leading)
            } else if done {
                Text("暂无可显示的 Steam 中文评测").font(.caption).foregroundStyle(.secondary)
            } else { ProgressView("读取 Steam 评测").font(.caption) }
        }.padding(10).background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 10))
        .task(id: item.id) {
            guard !done else { return }
            let result = try? await SteamStore.reviews(item.id, "schinese", 0, "*", limit: 3, gateway: gateway)
            guard !Task.isCancelled else { return }
            opinion = result?.entries.first { !$0.text.isEmpty }
            done = true
        }
    }
}
