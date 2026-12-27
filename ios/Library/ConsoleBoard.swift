import SwiftUI
import WebKit

enum ConsoleCatalog {
    static func url(_ site: LibrarySite, _ board: String) -> URL {
        let base: String
        let paths: [String:String]
        switch site {
        case .xbox:
            base = "https://www.xbox.com/en-US/"
            paths = ["热销":"games/browse/top-paid-games", "特惠":"promotions/sales/sales-and-specials",
                     "最新发布":"games/browse/new-games", "即将推出":"games/browse/DynamicChannel.GamesComingSoon"]
        case .nintendo:
            base = "https://www.nintendo.com/us/store/"
            paths = ["热销":"sales-and-deals/best-sellers/", "特惠":"sales-and-deals/",
                     "最新发布":"games/new-releases/", "即将推出":"games/coming-soon/"]
        default:
            base = "https://store.playstation.com/en-us/"
            paths = ["热销":"category/96291ca9-5394-4c46-a150-dacc0d178962/1", "特惠":"category/3f772501-f6f8-49b7-abac-874a88ca4897/1",
                     "最新发布":"pages/latest", "即将推出":"category/3bf499d7-7acf-4931-97dd-2667494ee2c9/1"]
        }
        return URL(string: base + (paths[board] ?? ""))!
    }
    static func valid(_ url: URL, source: URL) -> Bool {
        url.scheme == "https" && url.host == source.host && url.port == nil && url.user == nil && url.password == nil &&
        url.path.lowercased().hasPrefix("/" + source.pathComponents[1].lowercased() + "/")
    }
    struct Offer: Decodable, Identifiable {
        let title, href, image: String
        let cents, original, discount, start, end: Int?
        var id: String { href }
    }

    // Read product cards only, using the public, signed-out US storefront.
    // No app credentials, archive, owned titles or user input enter this script.
    static let script = #"""
    (() => {
      let rows = [], seen = new Set();
      const stamp = v => /^\d{10}$/.test(v || '') ? Number(v) : null;
      for (const a of document.querySelectorAll('a[href]')) {
        const u = new URL(a.href, location.href);
        if (u.origin !== location.origin || !/^\/(?:en-us\/(?:product|concept|games\/store)|us\/store\/products)\/[^/]+/i.test(u.pathname)) continue;
        if (seen.has(u.pathname)) continue;
        const img = a.querySelector('img');
        const name = a.querySelector('[data-qa$="#name"], [data-testid*="Title"], h2, h3, h4');
        const title = (name?.textContent || img?.alt || a.getAttribute('aria-label') || a.innerText?.split('\n')[0] || '').trim();
        if (!title || title.length > 220) continue;
        const t = (a.innerText || '').slice(0,1200);
        const values = [...t.matchAll(/\$\s*(\d{1,4}(?:\.\d{2})?)/g)].map(m=>Math.round(Number(m[1])*100));
        const pct = t.match(/(?:[-−]|save\s+)(\d{1,3})%|(\d{1,3})%\s*off/i);
        const off = pct ? Number(pct[1] || pct[2]) : null;
        const cents = values.length ? (off ? Math.min(...values) : values[0]) : /^(free|free to play)$/im.test(t) ? 0 : null;
        const old = values.length > 1 && off ? Math.max(...values) : null;
        const image = img?.currentSrc || img?.getAttribute('data-src') || img?.src || '';
        seen.add(u.pathname);
        rows.push({title,href:u.origin+u.pathname,image:image.length < 2048 ? image : '',cents,
                   original:old,discount:off>0 && off<=100 ? off : null,
                   start:stamp(a.dataset.saleStart),end:stamp(a.dataset.saleEnd)});
        if (rows.length >= 60) break;
      }
      return JSON.stringify(rows);
    })()
    """#
}

@MainActor private final class StorefrontReader: NSObject, WKNavigationDelegate {
    private let source: URL
    init(source: URL) { self.source = source }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame == true, let url = navigationAction.request.url,
              ConsoleCatalog.valid(url, source: source) else { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    func offers() async throws -> [ConsoleCatalog.Offer] {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        web.navigationDelegate = self
        defer { web.stopLoading(); web.navigationDelegate = nil }
        web.load(URLRequest(url: source, timeoutInterval: 13))
        var found = [ConsoleCatalog.Offer]()
        for _ in 0..<18 {
            try await Task.sleep(for: .milliseconds(750))
            guard let url = web.url, ConsoleCatalog.valid(url, source: source),
                  let raw = try? await web.callAsyncJavaScript("return ("+ConsoleCatalog.script+");", arguments:[:], in:nil, contentWorld:.defaultClient) as? String,
                  raw.utf8.count < 300_000 else { continue }
            let rows = try JSONDecoder().decode([ConsoleCatalog.Offer].self, from: Data(raw.utf8))
            found = rows.filter { row in
                guard let link = URL(string: row.href) else { return false }
                return ConsoleCatalog.valid(link, source: source)
            }
            if found.count >= 4 && !web.isLoading { break }
        }
        return found
    }
}

struct ConsoleBoard: View {
    let site: LibrarySite
    let board: String
    let entries: [Session]
    let filter: DiscoveryFilter
    let sale: SaleOrder
    @State private var cache = [URL:[ConsoleCatalog.Offer]]()
    @State private var busy = false
    @State private var ticket = UUID()
    @State private var failed = false
    @State private var refresh = 0
    private var source: URL { ConsoleCatalog.url(site, board) }
    private var rows: [ConsoleCatalog.Offer] {
        let owned = Set(entries.filter { $0.deleted != true && $0.kind == "library" && $0.platform == site.rawValue }
            .map { StoreSearch.catalogueTitleKey($0.title) })
        let offers = (cache[source] ?? []).filter { offer in
            if filter.hideOwned && owned.contains(StoreSearch.catalogueTitleKey(offer.title)) { return false }
            if board == "特惠" && offer.discount == nil { return false }
            return filter.allows(price: offer.cents, discount: offer.discount, region: "us", low: false)
        }
        guard board == "特惠" else { return offers }
        switch sale {
        case .standard: return offers
        case .newest: return offers.sorted { ($0.start ?? 0) > ($1.start ?? 0) }
        case .ending: return offers.sorted { ($0.end ?? Int.max) < ($1.end ?? Int.max) }
        case .deepest: return offers.sorted { ($0.discount ?? 0) > ($1.discount ?? 0) }
        }
    }
    var body: some View {
        let games = rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("美国商店 · USD").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Link("官方商店 ↗", destination: source).font(.caption.bold()).buttonStyle(.bordered)
                }.id("discover.top")
                if busy { ProgressView("读取 \(site.rawValue)").frame(maxWidth: .infinity) }
                if !busy && games.isEmpty {
                    ContentUnavailableView {
                        Label(cache[source] == nil ? "暂时无法读取商店" : "没有匹配的商品", systemImage: "storefront")
                    } description: {
                        Text("可在官方商店查看完整列表，也可以稍后重试。")
                    } actions: {
                        Button("重试") { refresh += 1 }.buttonStyle(.bordered)
                        Link("前往 \(site.rawValue)", destination: source).buttonStyle(.borderedProminent)
                    }
                } else if failed {
                    Text("更新失败，已保留上次结果").font(.caption)
                }
                if board == "特惠", sale == .newest || sale == .ending,
                   !games.isEmpty, !games.contains(where: { (sale == .newest ? $0.start : $0.end) != nil }) {
                    Text("商店未提供促销时间，暂按商店顺序显示").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(games) { offer in
                    if let link = URL(string: offer.href) {
                        Link(destination: link) {
                            HStack(spacing: 10) {
                                let image = URL(string: offer.image).flatMap { PublicArtworkSession.allows($0) ? $0 : nil }
                                GameCover(title: offer.title, source: image?.absoluteString ?? "", steam: nil, resolution: .thumbnail)
                                    .aspectRatio(2, contentMode: .fit).frame(width: 128)
                                    .modifier(StoreCoverMarks(site: site, discount: offer.discount))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(offer.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    CompactQuote(price: offer.cents.map { $0 == 0 ? "免费" : SteamStore.money($0, "USD") } ?? "查看报价",
                                                 original: offer.original.map { SteamStore.money($0, "USD") }, discount: nil)
                                    Text(site.rawValue + " · 美区").font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.id(source).task(id: source.absoluteString + String(refresh)) {
            let token = UUID(), current = source
            ticket = token
            failed = false
            busy = false
            guard cache[current] == nil || refresh > 0 else { return }
            busy = true
            defer { if token == ticket { busy = false } }
            let result = try? await StorefrontReader(source: current).offers()
            guard token == ticket, !Task.isCancelled else { return }
            if let result, !result.isEmpty { cache[current] = result }
            else { failed = true }
        }
    }
}
