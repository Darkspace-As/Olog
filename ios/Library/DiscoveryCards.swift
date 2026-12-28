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
            Text(price).font(.subheadline.bold()).layoutPriority(2)
            if let original, original != price {
                Text(original).font(.caption2).strikethrough().foregroundStyle(.secondary).layoutPriority(-1)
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
    var otherStore:String?=nil
    var body: some View {
        let horizontal = row && !type.isAccessibilitySize
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        layout {
            GameCover(title: item.name, source: item.header, steam: item.id, resolution: horizontal ? .thumbnail : .display)
                .aspectRatio(1.85, contentMode: .fit)
                .frame(width: horizontal ? (width == .regular ? 170 : 128) : nil)
                .modifier(StoreCoverMarks(site:.steam,discount:nil))
                .overlay(alignment:.topTrailing) {
                    if !row,let remaining=item.remaining {StoreBadge(text:remaining).padding(5)}
                }
                .clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
            VStack(alignment: .leading, spacing: 4) {
                if !isOwned,let otherStore {
                    Label(otherStore+" 已拥有",systemImage:"checkmark.circle.fill")
                        .font(.caption2.bold()).foregroundStyle(Color.accentColor)
                }
                HStack(spacing: 4) {
                    Text(item.name).font(row ? .subheadline.weight(.semibold) : .footnote.weight(.semibold)).lineLimit(1)
                    if isOwned { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).font(.caption2).accessibilityLabel("已入库") }
                }
                HStack(spacing: 4) {
                    CompactQuote(price: item.quoteLabel, original: item.original, discount:item.displayDiscount)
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
    let item:StoreItem
    @Environment(\.artworkRetry) private var retry
    @Environment(\.playlogPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    @State private var picture:(id:Int,image:UIImage,wide:Bool)?

    private var sources:[URL] {
        let options=GameImages.sources(item.header,steam:item.id,shape:.hero)
        let landscapes=options.filter{$0.lastPathComponent=="library_hero.jpg"}
        let screens=item.shots.compactMap{URL(string:$0)}.filter { url in
            PublicArtworkSession.allows(url) && GameImages.steamID(url.absoluteString)==item.id
        }
        var seen=Set<URL>()
        return (landscapes + Array(screens.prefix(2)) + options).filter{PublicArtworkSession.allows($0) && seen.insert($0).inserted}
    }
    @MainActor private func load(_ paths:[URL]) async {
        var small:UIImage?
        for path in paths {
            guard !Task.isCancelled else {return}
            guard let image=try? await ArtworkPool.shared.fetch(path,retry:retry,resolution:.hero),
                  !Task.isCancelled,let bitmap=image.cgImage else {continue}
            if DiscoveryFeed.fitsBanner(width:bitmap.width,height:bitmap.height) {
                picture=(item.id,image,true)
                return
            }
            if bitmap.width>bitmap.height && bitmap.width>(small?.cgImage?.width ?? 0) {small=image}
        }
        if !Task.isCancelled,let small {picture=(item.id,small,false)}
    }
    var body:some View {
        let paths=sources
        LinearGradient(colors:palette.hero,startPoint:.topLeading,endPoint:.bottomTrailing)
            .overlay {
                if let picture,picture.id==item.id {
                    if picture.wide { Image(uiImage:picture.image).resizable().scaledToFill() }
                    else {
                        GeometryReader { box in
                            Image(uiImage:picture.image).resizable().scaledToFit()
                                .frame(width:min(box.size.width*0.68,picture.image.size.width),
                                       height:box.size.height*0.49)
                                .frame(maxWidth:.infinity,alignment:.center).padding(.top,10)
                        }
                    }
                } else {
                    PlatformMark(site:.steam,size:56).foregroundStyle(.white.opacity(0.25)).offset(y:-20)
                }
            }.clipped()
            .overlay(LinearGradient(colors:[.clear,.black.opacity(0.12),.black.opacity(0.92)],startPoint:.top,endPoint:.bottom))
            .overlay(alignment:.topTrailing) {
                if let remaining=item.remaining {StoreBadge(text:remaining).padding(12)}
            }.overlay(alignment:.bottomLeading) {
                VStack(alignment:.leading,spacing:5) {
                    Text(item.name).font(.headline.bold()).lineLimit(type.isAccessibilitySize ? 2:1)
                    HStack {
                        Text(item.tagLine).font(.caption).lineLimit(1)
                        Spacer(minLength:4)
                        CompactQuote(price:item.quoteLabel,original:item.original,discount:item.displayDiscount).layoutPriority(1)
                    }
                }.foregroundStyle(.white).environment(\.colorScheme,.dark).padding(PlayLogUI.pageMargin)
            }.clipShape(.rect(cornerRadius:PlayLogUI.featureRadius))
             .accessibilityElement(children:.combine)
             .task(id:paths.map(\.absoluteString)+[String(retry.timeIntervalSinceReferenceDate)]) {await load(paths)}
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
