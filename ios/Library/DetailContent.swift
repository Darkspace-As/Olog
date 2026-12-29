import SwiftUI
import WebKit

/// Only a URL validated by StoreArticle enters this script-free media document.
private struct InlineStoreMedia:UIViewRepresentable {
    let url:URL
    let movie:Bool
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript=false
        config.allowsInlineMediaPlayback=true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view=WKWebView(frame:.zero,configuration:config)
        view.scrollView.isScrollEnabled=false
        view.isOpaque=false
        view.backgroundColor = .clear
        let source=url.absoluteString.replacingOccurrences(of:"&",with:"&amp;")
            .replacingOccurrences(of:"\"",with:"&quot;").replacingOccurrences(of:"<",with:"&lt;")
        let tag=movie ? "<video controls playsinline preload=\"metadata\" src=\"\(source)\"></video>" : "<img loading=\"lazy\" src=\"\(source)\">"
        view.loadHTMLString("""
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';style-src 'unsafe-inline';img-src https://*.steamstatic.com https://*.steamusercontent.com;media-src https://*.steamstatic.com https://*.steamusercontent.com">
        <style>body{margin:0}img,video{object-fit:contain;width:100%;height:100%}</style>\(tag)
        """,baseURL:nil)
        return view
    }
    func updateUIView(_ uiView:WKWebView,context:Context) {}
    static func dismantleUIView(_ uiView:WKWebView,coordinator:()) {uiView.pauseAllMediaPlayback();uiView.stopLoading()}
}

struct GameArticle:View {
    let game:StoreItem
    var body:some View {
        LazyVStack(alignment:.leading,spacing:14) {
            if game.article.isEmpty {
                Text(verbatim:game.fullDescription.isEmpty ? (game.description.isEmpty ? "暂无简介":game.description):game.fullDescription)
                    .lineSpacing(5).textSelection(.enabled)
                ForEach(Array(game.shots.prefix(6).enumerated()),id:\.offset) { _,source in
                    if let url=StoreArticle.asset(source) {media(url,video:false)}
                }
            } else {
                ForEach(Array(game.article.enumerated()),id:\.offset) { _, block in
                    switch block {
                    case .text(let paragraph):Text(verbatim:paragraph).lineSpacing(5).textSelection(.enabled)
                    case .image(let url):media(url,video:false)
                    case .video(let url):media(url,video:true)
                    }
                }
            }
            NavigationLink {
                DetailBrowser(title:"Steam 商店",url:game.link)
            } label:{Label("Steam 原文与预告片",systemImage:"play.rectangle").font(PlayLogUI.itemTitle)}
                .buttonStyle(.plain)
        }
    }
    private func media(_ url:URL,video:Bool)->some View {
        Color.secondary.opacity(0.06).aspectRatio(16.0/9.0,contentMode:.fit)
            .overlay {
                if video || ["gif","webp"].contains(url.pathExtension.lowercased()) {
                    InlineStoreMedia(url:url,movie:video).id(url)
                } else {
                    PublicArtwork(url:url,fit:true,resolution:.hero) {Image(systemName:"photo").foregroundStyle(.secondary)}
                }
            }
            .clipShape(.rect(cornerRadius:8)).accessibilityLabel(video ? "游戏视频":"游戏介绍图")
    }
}

enum DetailHighlights {
    typealias Metric=(String,String)
    static func choose(time:Metric?,achievement:Metric?,rating:Metric,online:Metric,discount:Int?) -> [Metric] {
        let sale:Metric? = discount.flatMap { (1...100).contains($0) ? ("−\($0)%","当前折扣"):nil }
        let ordered:[Metric?]=[time,achievement,rating,online,sale]
        return Array(ordered.compactMap{$0}.filter{!$0.0.isEmpty && $0.0 != "—"}.prefix(3))
    }
    static func progress(_ game:Candidate?)->Metric? {
        guard let earned=game?.earned,let total=game?.total,total>0,earned>=0,earned<=total else {return nil}
        return ("\(earned) / \(total)","成就进度")
    }
}

struct DetailMetricGrid:View {
    let values:[(String,String)]
    @Environment(\.dynamicTypeSize) private var size
    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:size.isAccessibilitySize ? 1:max(1,min(values.count,4))),spacing:5) {
            ForEach(Array(values.enumerated()),id:\.offset) { _, metric in
                VStack(spacing:4) {
                    Text(metric.0).font(PlayLogUI.valueFont)
                        .lineLimit(1).minimumScaleFactor(0.68)
                    Text(metric.1).font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                        .lineLimit(size.isAccessibilitySize ? 2:1).minimumScaleFactor(0.74)
                }.padding(.vertical,PlayLogUI.tiny).padding(.horizontal,3).frame(maxWidth:.infinity)
                    .accessibilityElement(children:.combine)
            }
        }.modifier(PlayLogCard(inset:6))
    }
}

struct DetailPriceClock:View {
    let stamp:Int
    let onExpiry:()->Void
    static func remaining(_ stamp:Int,now:Date)->String {
        let seconds=stamp-Int(now.timeIntervalSince1970)
        guard seconds>0 else {return "优惠已结束"}
        if seconds<60 {return "剩余不足 1 分钟"}
        return "剩余 \(seconds/86400)天 \(seconds/3600%24)时 \(seconds/60%60)分"
    }
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) { tick in
            let expired=TimeInterval(stamp)<=tick.date.timeIntervalSince1970
            Text(Self.remaining(stamp,now:tick.date))
                .monospacedDigit().font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                .onChange(of:expired){_,done in if done {onExpiry()}}
        }
    }
}

/// Steam supplies a Metascore and, for some games, attributed press quotes.
/// Preserve the original rating scale and keep the full critic directory live.
struct PressScores:View {
    let game:StoreItem
    private var link:URL {
        if let url=game.criticURL {return url}
        return URL(string:"https://www.metacritic.com/search/")!.appendingPathComponent(game.name).appendingPathComponent("")
    }
    private var excerpts:[String] {
        game.press.components(separatedBy:"\n\n").compactMap(StoreSearch.nonemptyQuery)
    }
    var body:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:16) {
                HStack(alignment:.center,spacing:14) {
                    Text(game.metacritic.map{String($0)} ?? "—").font(.largeTitle.bold().monospacedDigit())
                        .frame(minWidth:68,minHeight:68).background(Color.teal.opacity(0.15),in:.rect(cornerRadius:8))
                    VStack(alignment:.leading,spacing:4) {
                        Text("Metacritic").font(.title3.bold())
                        Text(game.metacritic==nil ? "商店未提供综合分":"媒体综合评分 · 满分 100")
                            .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }
                }.modifier(PlayLogCard())
                NavigationLink {
                    DetailBrowser(title:"Metacritic",url:link)
                } label:{
                    HStack {
                        Text(game.criticURL==nil ? "在 Metacritic 搜索游戏":"查看各家媒体评分与原文")
                        Spacer()
                        Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont)
                    }.font(PlayLogUI.itemTitle).modifier(PlayLogCard())
                }.buttonStyle(.plain)
                if !excerpts.isEmpty {
                    Text("媒体评语").font(PlayLogUI.sectionTitle)
                    ForEach(Array(excerpts.enumerated()),id:\.offset) { _,excerpt in
                        let lines=excerpt.components(separatedBy:"\n").compactMap(StoreSearch.nonemptyQuery)
                        VStack(alignment:.leading,spacing:8) {
                            if lines.count>1,let byline=lines.last,byline.count<100 {
                                Text(verbatim:byline).font(PlayLogUI.itemTitle)
                                Text(verbatim:lines.dropLast().joined(separator:"\n")).font(PlayLogUI.bodyFont).lineSpacing(4)
                            } else {
                                Text(verbatim:excerpt).font(PlayLogUI.bodyFont).lineSpacing(4)
                            }
                        }.textSelection(.enabled).modifier(PlayLogCard())
                    }
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"媒体评分"))
    }
}

struct RelatedGamesStrip:View {
    let game:StoreItem
    let entries:[Session]
    let region:String
    let base:URL?
    let key:String
    @State private var items:[StoreItem]=[]
    @State private var loading=true
    @State private var failed=false
    @State private var attempt=0
    var body:some View {
        let ids=Set(entries.compactMap(\.ownedSteamID))
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("相似游戏").font(PlayLogUI.sectionTitle)
                Spacer()
                NavigationLink {
                    StoreCollectionScreen(parent:game,expansion:false,entries:entries,base:base,key:key,region:region)
                } label:{HStack(spacing:3){Text("全部");Image(systemName:"chevron.right")}.font(.caption.bold()).frame(minHeight:36)}
            }.buttonStyle(.plain)
            if items.isEmpty {
                if loading {ProgressView().frame(maxWidth:.infinity)}
                else if failed {Button("重新加载相似游戏"){attempt+=1}.buttonStyle(.bordered)}
                else {Text("暂无同类游戏").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
            } else {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(alignment:.top,spacing:10) {
                        ForEach(items) { item in
                            NavigationLink {
                                AnyView(SteamDetail(seed:item,entries:entries,base:base,key:key,shopRegion:region))
                            } label:{DiscoverTile(item:item,row:false,isOwned:ids.contains(item.id)).frame(width:152)}
                                .buttonStyle(.plain)
                        }
                    }.scrollTargetLayout()
                }.scrollTargetBehavior(.viewAligned)
            }
        }.task(id:[String(game.id),region,game.genres.joined(),String(attempt)]) {
            items=[];failed=false;loading=true
            defer {if !Task.isCancelled {loading=false}}
            guard let tag=StoreSearch.tag(game.genres+game.searchTags) else {return}
            do {
                let page=try await StoreSearch.page(board:"热销",query:"",region:region,start:0,tag:tag)
                try Task.checkCancellation()
                var seen:Set<Int>=[game.id]
                items=page.hits.filter{seen.insert($0.id).inserted}.prefix(8).map(SteamStore.searchItem)
            } catch {if !Task.isCancelled {failed=true}}
        }
    }
}
