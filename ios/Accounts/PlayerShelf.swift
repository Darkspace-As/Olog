import SwiftUI

extension LibrarySite {
    static func deckLeaders(_ ordered:[BrowserProfile])->[BrowserProfile] {
        var seen=Set<LibrarySite>()
        return ordered.filter {seen.insert($0.site).inserted}
    }
    var ink:Color {
        switch self {
        case .steam:return Color(red:0.05,green:0.49,blue:0.83)
        case .epic:return Color(red:0.42,green:0.35,blue:0.86)
        case .gog:return Color(red:0.73,green:0.23,blue:0.83)
        case .psn:return Color(red:0.12,green:0.29,blue:0.88)
        case .xbox:return Color(red:0.05,green:0.56,blue:0.32)
        case .nintendo:return Color(red:0.92,green:0.16,blue:0.22)
        }
    }
    var assetName: String? {
        switch self {
        case .steam: return "brand-steam"
        case .epic: return "brand-epicgames"
        case .gog: return "brand-gogdotcom"
        case .nintendo: return "brand-nintendoswitch"
        case .psn,.xbox: return nil
        }
    }
}

struct PlatformMark: View {
    let site: LibrarySite
    let size: CGFloat
    var body: some View {
        Group {
            if let asset = site.assetName {
                Image(asset).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName:site.symbol).resizable().scaledToFit()
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

/// Use the bundled brand resource when the platform is known. Manual/imported
/// platforms retain their original text and a neutral glyph.
struct PlatformCaption:View {
    let name:String
    var body:some View {
        HStack(spacing:5) {
            if let site=LibrarySite(rawValue:name) {PlatformMark(site:site,size:13)}
            else {Image(systemName:"gamecontroller").font(PlayLogUI.noteFont).accessibilityHidden(true)}
            Text(name).fixedSize(horizontal:false,vertical:true)
        }.font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
    }
}

extension Candidate {
    var hasEpicCover:Bool {
        catalogueID(for:.epic) != nil || GameImages.steamID(cover) != nil || Candidate.epicArtworkURL(cover) != nil ||
        (!cover.isEmpty && URL(string:cover).map(PublicArtworkSession.allows)==true)
    }
    func artworkSteamID(_ site:LibrarySite, source:String)->Int? {
        if site == .steam {return catalogueID(for:site)}
        return GameImages.steamID(source) ?? catalogueID(for:site)
    }
    func artwork(_ site:LibrarySite,_ shape:ArtShape = .wide,resolution:ArtworkResolution?=nil,placeholderTitle:Bool=true)->GameCover {
        let id=artworkSteamID(site,source:cover)
        let preferred=(site == .epic || site == .gog) && GameImages.steamID(cover)==nil ? validatedSteamArtwork:nil
        return GameCover(title:displayTitle,source:preferred ?? cover,steam:id,shape:shape,
                         extra:preferred == nil ? nil:URL(string:cover),resolution:resolution,placeholderTitle:placeholderTitle)
    }
    var timeLabel:String {
        guard let minutes,minutes>=0 else {return "未知"}
        if minutes<60 {return "\(minutes) 分"}
        return (Double(minutes)/60).formatted(.number.precision(.fractionLength(0...1)))+" h"
    }
    var trophyLabel:String {
        switch (earned,total) {
        case let (a?,b?):return "\(a) / \(b)"
        case let (a?,nil):return "已解锁 \(a)"
        case let (nil,b?):return "共 \(b) 项"
        default:return "未知"
        }
    }
}

struct AccountLibraryOverview {
    struct Diagnostics {
        let count:Int
        let retained,missingTime,missingArt,missingProgress:[Candidate]
        init(_ profile:BrowserProfile) {
            let games=profile.library.filter(AccountLibraryOverview.included)
            count=games.count
            let observed=profile.observedFields
            retained=games.filter{observed != nil && observed?[$0.id]==nil}
            missingTime=games.filter{TimeFilter.unknown.accepts($0)}
            missingArt=games.filter { game in
                guard game.catalogueID(for:profile.site)==nil,game.validatedSteamArtwork==nil else {return false}
                guard let url=URL(string:game.cover),url.scheme=="https",url.host != nil else {return true}
                return false
            }
            missingProgress=games.filter{!AccountLibraryOverview.validPair($0)}
        }
    }
    struct Bucket: Identifiable {
        let id: Int
        let label: String
        var count = 0
    }
    static func included(_ game: Candidate) -> Bool {
        game.productKind != "dlc" && game.productKind != "other"
    }
    enum TimeFilter: String, CaseIterable, Identifiable {
        case all = "全部", played = "已玩", unplayed = "零时长", unknown = "时长未知"
        var id: String { rawValue }
        func accepts(_ game: Candidate) -> Bool {
            switch self {
            case .all: return true
            case .played: return (game.minutes ?? 0) > 0
            case .unplayed: return game.minutes == 0
            case .unknown: return game.minutes == nil || (game.minutes ?? 0) < 0
            }
        }
    }
    static func validPair(_ game: Candidate) -> Bool {
        guard let earned=game.earned,let total=game.total else { return false }
        return earned >= 0 && total >= earned
    }
    enum AchievementFilter: String, CaseIterable, Identifiable {
        case all = "全部", perfect = "全成就", inProgress = "未完成", unknown = "进度未知"
        var id: String { rawValue }
        func accepts(_ game: Candidate) -> Bool {
            let completePair = AccountLibraryOverview.validPair(game)
            switch self {
            case .all: return game.earned != nil || game.total != nil
            case .perfect: return completePair && (game.total ?? 0) > 0 && game.earned == game.total
            case .inProgress:
                guard let earned = game.earned, let total = game.total else { return false }
                return total > 0 && earned >= 0 && earned < total
            case .unknown: return !completePair
            }
        }
    }
    let games: [Candidate]
    let buckets: [Bucket]
    let unknownTime: Int
    let knownEarned: Int?
    let earnedCoverage: Int
    let pairedCoverage: Int
    let pairedEarned: Int
    let pairedTotal: Int
    let perfect: Int
    var completion: Double? {
        pairedTotal > 0 ? Double(pairedEarned) / Double(pairedTotal) : nil
    }
    func achievements(_ filter: AchievementFilter = .all, query: String = "") -> [Candidate] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return games.filter {
            filter.accepts($0) && (term.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(term) || $0.title.localizedCaseInsensitiveContains(term))
        }.sorted {
            let a = $0.earned ?? -1, b = $1.earned ?? -1
            if a != b { return a > b }
            let name = $0.displayTitle.localizedStandardCompare($1.displayTitle)
            return name == .orderedSame ? $0.id < $1.id : name == .orderedAscending
        }
    }
    init(_ source: [Candidate]) {
        let games = source.filter(Self.included)
        self.games = games
        var bins = ["0h", "<1h", "1–3h", "3–10h", "10–30h", "30–100h", "100h+"].enumerated().map { Bucket(id: $0.offset, label: $0.element) }
        var missing = 0, earnedSum = 0, earnedCount = 0
        var pairCount = 0, pairEarned = 0, pairTotal = 0, perfectCount = 0
        for game in games {
            if let minutes = game.minutes, minutes >= 0 {
                let index: Int
                switch minutes {
                case 0: index = 0
                case 1..<60: index = 1
                case 60..<180: index = 2
                case 180..<600: index = 3
                case 600..<1800: index = 4
                case 1800..<6000: index = 5
                default: index = 6
                }
                bins[index].count += 1
            } else { missing += 1 }
            if let earned = game.earned, earned >= 0 {
                earnedSum += earned
                earnedCount += 1
                if let total = game.total, total >= earned {
                    pairCount += 1
                    pairEarned += earned
                    pairTotal += total
                    if total > 0 && total == earned { perfectCount += 1 }
                }
            }
        }
        buckets = bins
        unknownTime = missing
        knownEarned = earnedCount == 0 ? nil : earnedSum
        earnedCoverage = earnedCount
        pairedCoverage = pairCount
        pairedEarned = pairEarned
        pairedTotal = pairTotal
        perfect = perfectCount
    }
}

/// Public catalogue prices only. Cache product IDs, never account identifiers.
actor ReferencePrices {
    static let shared=ReferencePrices()
    private var prices=[Int:(Date,Int?)]()
    private var pending=[String:Task<[Int:Int],Error>]()
    func quotes(_ ids:[Int],refresh:Bool=false) async throws -> [Int:Int] {
        let missing=refresh ? ids:ids.filter{ (prices[$0]?.0 ?? .distantPast) < Date() }
        if !missing.isEmpty {
            let key=missing.map(String.init).joined(separator:",")
            let task:Task<[Int:Int],Error>
            if let found=pending[key] {task=found}
            else {
                task=Task {
                    let data=try await SteamStore.fetch("https://store.steampowered.com/api/appdetails",
                        ["appids":key,"cc":"cn","filters":"price_overview"])
                    var valid=[Int:Int]()
                    for id in missing {
                        guard let entry=data[String(id)] as? SteamStore.Object,entry["success"] as? Bool == true,
                              let row=entry["data"] as? SteamStore.Object,let price=row["price_overview"] as? SteamStore.Object,
                              price["currency"] as? String == "CNY",let cents=price["initial"] as? Int,
                              (0...100000000).contains(cents) else {continue}
                        valid[id]=cents
                    }
                    return valid
                }
                pending[key]=task
            }
            defer {pending[key]=nil}
            let values=try await task.value
            for id in missing {prices[id]=(Date().addingTimeInterval(21600),values[id])}
        }
        return Dictionary(uniqueKeysWithValues:ids.compactMap { id in prices[id]?.1.map{(id,$0)} })
    }
}

struct AccountValue {
    var prices=[String:Int]()
    var total:String {
        guard !prices.isEmpty else {return "未知"}
        return (Double(prices.values.reduce(0,+))/100).formatted(.number.precision(.fractionLength(0...2)))
    }
    var buckets:[AccountLibraryOverview.Bucket] {
        var result=["免费","<30","30–60","60–100","100–200","200–300","300+"].enumerated().map{AccountLibraryOverview.Bucket(id:$0.offset,label:$0.element)}
        for cents in prices.values {
            let i=[1,3000,6000,10000,20000,30000].filter{cents >= $0}.count
            result[i].count+=1
        }
        return result
    }
}

/// A price pass is committed as one snapshot. Rendering, tab changes and
/// foreground transitions do not reset it or publish intermediate subtotals.
struct AccountPriceInput:Equatable {
    struct Product:Equatable {
        let key:String
        let catalogue:Int?
        let saved:Int?
    }
    let player:UUID
    let site:LibrarySite
    let read:Date?
    let products:[Product]
    init(_ profile:BrowserProfile) {
        player=profile.id;site=profile.site;read=profile.lastRead
        products=profile.library.filter(AccountLibraryOverview.included).map {
            Product(key:$0.id,catalogue:$0.catalogueID(for:profile.site),saved:$0.listCNY)
        }
    }
    func resolve(previous:AccountValue?,refresh:Bool,committed:[Int:Int]=[:],
                 fetch:([Int]) async throws->[Int:Int]) async throws->AccountValue {
        var result=AccountValue()
        var pending=[Int:[String]]()
        for item in products {
            let replace=refresh && site == .steam
            let last=previous?.prices[item.key]
            result.prices[item.key]=replace ? (last ?? item.saved):(item.saved ?? last)
            if let id=item.catalogue,let cached=committed[id],site == .steam || item.saved==nil {
                result.prices[item.key]=cached
                if !refresh {continue}
            }
            if let id=item.catalogue,item.saved==nil || replace {
                pending[id,default:[]].append(item.key)
            }
        }
        let ids=pending.keys.sorted()
        for start in stride(from:0,to:ids.count,by:40) {
            try Task.checkCancellation()
            if start>0 {try await Task.sleep(for:.seconds(1))}
            let quotes=try await fetch(Array(ids[start..<min(start+40,ids.count)]))
            for (id,cents) in quotes {
                for key in pending[id] ?? [] {result.prices[key]=cents}
            }
        }
        try Task.checkCancellation()
        return result
    }
}

@MainActor final class AccountPriceBook {
    static let shared=AccountPriceBook(defaults:.standard)
    // Persist only public AppID quotes, never the account or its product list.
    private struct Quote:Codable {let cents:Int;let checked:Date}
    private let defaults:UserDefaults?
    private let key="playlog.catalogue.cny.v1"
    private var publicPrices=[Int:Quote]()
    init(defaults:UserDefaults?=nil) {
        self.defaults=defaults
        if let data=defaults?.data(forKey:key),data.count<2_000_000,
           let restored=try? JSONDecoder().decode([Int:Quote].self,from:data) {
            publicPrices=restored.filter{$0.key>0 && (0...100_000_000).contains($0.value.cents) && $0.value.checked<=Date()}
        }
    }
    func steamQuote(_ id:Int)->Int? {publicPrices[id]?.cents}
    func steamQuoteIsRecent(_ id:Int)->Bool {
        guard let checked=publicPrices[id]?.checked else {return false}
        return checked.timeIntervalSinceNow >= -21600
    }
    func rememberSteamQuotes(_ received:[Int:Int]) {
        let now=Date()
        if !received.isEmpty {
            for (id,cents) in received {publicPrices[id]=Quote(cents:cents,checked:now)}
            if publicPrices.count>10000 {
                publicPrices=Dictionary(uniqueKeysWithValues:publicPrices.sorted{$0.value.checked>$1.value.checked}.prefix(10000).map{($0.key,$0.value)})
            }
            if let defaults,let data=try? JSONEncoder().encode(publicPrices) {defaults.set(data,forKey:key)}
        }
    }
    private func current(_ input:AccountPriceInput)->[Int:Int] {
        var prices=[Int:Int]()
        for product in input.products {
            guard let id=product.catalogue,let quote=publicPrices[id],
                  quote.checked >= (input.read ?? .distantPast) else {continue}
            prices[id]=quote.cents
        }
        return prices
    }
    func displayed(_ input:AccountPriceInput)->AccountValue {
        if let saved=entries[input.player],saved.input.site==input.site {return saved.value}
        let known=current(input)
        var baseline=AccountValue()
        for item in input.products {
            let cached=item.catalogue.flatMap{known[$0]}
            baseline.prices[item.key]=input.site == .steam ? (cached ?? item.saved):(item.saved ?? cached)
        }
        return baseline
    }
    struct Entry {
        let input:AccountPriceInput
        let value:AccountValue
        let completed:Date
    }
    private(set) var entries=[UUID:Entry]()
    private var latest=[UUID:UUID]()
    func estimate(_ input:AccountPriceInput,refresh:Date) async throws->AccountValue {
        let old=entries[input.player]
        if let old,old.input==input,old.completed>=refresh {return old.value}
        let request=UUID()
        latest[input.player]=request
        let force=refresh>(old?.completed ?? .distantPast) || (old != nil && old?.input.read != input.read)
        var previous=AccountValue()
        if let old,old.input.site==input.site {
            let oldItems=Dictionary(uniqueKeysWithValues:old.input.products.map{($0.key,$0)})
            for product in input.products where oldItems[product.key]?.catalogue==product.catalogue {
                previous.prices[product.key]=old.value.prices[product.key]
            }
        }
        var received=[Int:Int]()
        let next=try await input.resolve(previous:previous,refresh:force,committed:current(input)) { ids in
            let batch=try await ReferencePrices.shared.quotes(ids,refresh:force)
            received.merge(batch){_,new in new}
            return batch
        }
        guard latest[input.player]==request,!Task.isCancelled else {throw CancellationError()}
        let now=Date()
        rememberSteamQuotes(received)
        entries[input.player]=Entry(input:input,value:next,completed:now)
        return next
    }
}

struct LoadAccountValue:ViewModifier {
    let profile:BrowserProfile
    @Binding var value:AccountValue
    var matching=false
    @Environment(\.gameAutomaticRefreshAllowed) private var allowed
    @Environment(\.scenePhase) private var scene
    @Environment(\.artworkRetry) private var refresh
    private struct Request:Equatable {
        let input:AccountPriceInput
        let refresh:Date
        let active:Bool
    }
    func body(content:Content)->some View {
        let active=allowed && scene == .active && !matching && profile.lastRead != nil &&
            profile.issue == nil && profile.accessIssue == nil &&
            (profile.transferID == nil || profile.observedFields != nil)
        let request=Request(input:AccountPriceInput(profile),refresh:refresh,active:active)
        return content.task(id:request) {
            let book=AccountPriceBook.shared
            value=book.displayed(request.input)
            guard active else {return}
            do {
                let next=try await book.estimate(request.input,refresh:request.refresh)
                if !Task.isCancelled {value=next}
            } catch { /* Keep the last committed value on cancellation or failure. */ }
        }
    }
}

struct AccountTimeDistribution: View {
    let overview:AccountLibraryOverview
    let value:AccountValue
    @State private var price=false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        let bins=price ? value.buckets:overview.buckets
        let peak=bins.map(\.count).max() ?? 0
        VStack(alignment:.leading,spacing:14) {
            let layout=type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout())
            layout {
                VStack(alignment:.leading,spacing:2) {
                    Text("游戏数分布").font(PlayLogUI.itemTitle)
                    Text("\(bins.reduce(0){$0+$1.count}) 款 · "+(price ? "人民币":"小时"))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !type.isAccessibilitySize {Spacer()}
                DashboardSwitch(second:$price,labels:["游戏时长","游戏价格"],name:"distribution")
                    .frame(maxWidth:type.isAccessibilitySize ? .infinity:180)
            }
            if peak==0 {
                Text(price ? "暂无人民币报价":"暂无游玩时长").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,minHeight:70)
            } else if type.isAccessibilitySize {
                ForEach(bins) {b in LabeledContent(b.label,value:b.count.formatted())}
            } else {
                HStack(alignment:.bottom,spacing:3) {
                    ForEach(bins) {b in
                        VStack(spacing:4) {
                            Text(b.count.formatted()).font(.caption2.monospacedDigit()).contentTransition(.numericText())
                            RoundedRectangle(cornerRadius:3).fill((price ? Color.mint:.orange).gradient)
                                .frame(maxWidth:24).frame(height:b.count==0 ? 0:max(2,96*CGFloat(b.count)/CGFloat(max(1,peak))))
                            Text(b.label).lineLimit(1).minimumScaleFactor(0.6).font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).accessibilityElement(children:.combine)
                    }
                }.frame(height:135,alignment:.bottom).background {
                    VStack(spacing:0) {ForEach(0..<4,id:\.self){_ in Spacer();Divider()}}.padding(.bottom,20)
                }
            }
        }.animation(reduced ? nil:GameMotion.selection,value:price)
        .padding(12).background(.white.opacity(0.06),in:.rect(cornerRadius:7))
    }
}

struct AccountAchievementSummary: View {
    let overview:AccountLibraryOverview
    let site:LibrarySite
    @Environment(\.dynamicTypeSize) private var type
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            let layout=type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout())
            layout {
                Text(site == .psn ? "我的奖杯":"我的成就").font(PlayLogUI.sectionTitle).accessibilityIdentifier("account.progress.heading")
                Text("解锁 "+(overview.knownEarned?.formatted() ?? "—")).font(PlayLogUI.secondaryFont)
                Text("完成度 "+(overview.completion.map{$0.formatted(.percent.precision(.fractionLength(1)))} ?? "—")).font(PlayLogUI.secondaryFont)
            }
            if let rate=overview.completion {ProgressView(value:rate).tint(.orange)}
            let best=Array(overview.achievements().filter{($0.earned ?? 0)>0}.prefix(6))
            if !best.isEmpty {
                HStack(spacing:5) {
                    ForEach(best) {game in
                        Color.clear.aspectRatio(1,contentMode:.fit)
                            .overlay{game.artwork(site,.poster,resolution:.thumbnail,placeholderTitle:false).scaledToFill()}
                            .overlay(alignment:.bottomTrailing) {
                                Text(String(game.earned ?? 0)).font(.caption2.bold()).padding(2)
                                    .foregroundStyle(.white).background(.black.opacity(0.75))
                            }.clipShape(.rect(cornerRadius:PlayLogUI.segmentRadius)).frame(maxWidth:60)
                            .accessibilityLabel(game.displayTitle+" "+game.trophyLabel)
                    }
                }
            }
        }
    }
}

/// Read-only platform counts; no invented individual achievement entries.
struct AccountAchievementList: View {
    let profile: BrowserProfile
    var local = false
    var update: ((Candidate) -> Bool)? = nil
    @State private var filter: AccountLibraryOverview.AchievementFilter = .all
    @State private var search = ""

    init(profile: BrowserProfile, local: Bool = false, update: ((Candidate) -> Bool)? = nil) {
        self.profile=profile;self.local=local;self.update=update
    }

    private func row(_ game: Candidate) -> some View {
        HStack(spacing: PlayLogUI.small) {
            game.artwork(profile.site, resolution: .thumbnail)
                .frame(width: 84, height: 48)
                .clipShape(.rect(cornerRadius: PlayLogUI.coverRadius))
            VStack(alignment: .leading, spacing: PlayLogUI.tiny) {
                Text(game.displayTitle).font(PlayLogUI.itemTitle)
                Text(game.trophyLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let earned = game.earned, let total = game.total, total > 0, earned >= 0, earned <= total {
                    ProgressView(value: Double(earned), total: Double(total))
                        .accessibilityLabel("个人成就完成度")
                }
            }
            Spacer(minLength: PlayLogUI.tiny)
            if AccountLibraryOverview.AchievementFilter.perfect.accepts(game) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.green)
                    .accessibilityLabel("全成就")
            }
        }.padding(.vertical, PlayLogUI.tiny)
    }

    var body: some View {
        let overview = AccountLibraryOverview(profile.library)
        let items = overview.achievements(filter, query: search)
        return List {
            Section {
                AccountAchievementSummary(overview: overview, site: profile.site)
                    .padding(.vertical, PlayLogUI.tight)
            }
            Section {
                Picker("进度筛选", selection: $filter) {
                    ForEach(AccountLibraryOverview.AchievementFilter.allCases) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
            }
            Section {
                if items.isEmpty {
                    Text("没有符合条件的游戏进度").foregroundStyle(.secondary)
                }
                ForEach(items) { game in
                    if let update {
                        NavigationLink {
                            PlayerGamePage(profile: profile, game: game, local: local, update: update)
                        } label: { row(game) }
                    } else {
                        row(game)
                    }
                }
            } header: {
                Text(items.isEmpty ? "游戏进度" : "游戏进度 · \(items.count) 款")
            }
        }.searchable(text: $search, prompt: "搜索游戏")
            .modifier(PlayLogListChrome())
            .environment(\.colorScheme,.dark).toolbarColorScheme(.dark,for:.navigationBar)
            .modifier(PlayLogPageChrome(title: profile.site == .psn ? "游戏奖杯进度" : "游戏成就进度"))
    }
}

/// Local durations are view data. Never write them into a provider candidate
/// or apply them to a different store, account, or ambiguous edition.
struct AccountPlayback {
    private(set) var fallback=[String:Int]()
    init(_ profile:BrowserProfile,rows:[Session]) {
        guard profile.site == .epic || profile.site == .gog else {return}
        let games=profile.library.filter(AccountLibraryOverview.included)
        let missing=Set(games.filter{$0.minutes==nil}.map(\.id))
        guard !missing.isEmpty else {return}
        let scoped=rows.filter{$0.deleted != true && $0.platform==profile.site.rawValue && $0.account==profile.alias}
        var products=[String:Set<String>]()
        let needsTitle=scoped.contains{$0.countsAsPlay && $0.appId?.isEmpty != false}
        if needsTitle {
            for game in profile.library {
                products[StoreSearch.catalogueTitleKey(game.title),default:[]].insert(game.id)
            }
        }
        for row in scoped {
            guard let id=row.appId,!id.isEmpty else {continue}
            if needsTitle {products[StoreSearch.catalogueTitleKey(row.title),default:[]].insert(id)}
            if row.kind=="library",missing.contains(id),let value=row.minutes,value>=0 {
                fallback[id]=max(value,fallback[id] ?? 0)
            }
        }
        var sessions=[String:[Session]]()
        for row in scoped where row.countsAsPlay {
            let id:String
            if let key=row.appId,!key.isEmpty {id=key}
            else {
                let title=StoreSearch.catalogueTitleKey(row.title)
                guard !title.isEmpty,let ids=products[title],ids.count==1,let key=ids.first else {continue}
                id=key
            }
            if missing.contains(id),fallback[id]==nil {sessions[id,default:[]].append(row)}
        }
        for (id,plays) in sessions {fallback[id]=playedSeconds(plays)/60}
    }
    func displayed(_ candidate:Candidate)->Candidate {
        var result=candidate
        if result.minutes==nil {result.minutes=fallback[result.id]}
        return result
    }
}

struct PlayerStats {
    let minutes:Int?,earned:Int?,perfect:Int,top:[Candidate]
    let count:Int,timeKnown:Int,achievementsKnown:Int,pairedCoverage:Int,eligibleForPerfect:Int
    init(_ source:[Candidate],site:LibrarySite? = nil) {
        let games=source.filter(AccountLibraryOverview.included)
        let overview=AccountLibraryOverview(games)
        let times=games.compactMap(\.minutes).filter{$0 >= 0}
        count=games.count;timeKnown=times.count;achievementsKnown=overview.earnedCoverage
        minutes=times.isEmpty ? nil:times.reduce(0,+)
        earned=overview.knownEarned
        perfect=overview.perfect
        pairedCoverage=overview.pairedCoverage
        eligibleForPerfect=games.filter{game in
            guard let earned=game.earned,let total=game.total else {return false}
            return total>0 && (0...total).contains(earned)
        }.count
        // Keep known platform metrics consistent with the account overview.
        // Keep unknown statistics unknown. Prefer usable artwork for the five
        // actual previews, even when another game has more recorded minutes.
        func hasArt(_ game:Candidate) -> Bool {
            !game.cover.isEmpty || (site == .steam && (Int(game.appId) ?? 0) > 0)
        }
        top = Array(games.sorted {
            let a = hasArt($0), b = hasArt($1)
            if a != b { return a }
            let x=$0.minutes ?? -1,y=$1.minutes ?? -1
            if x != y {return x > y}
            let name=$0.displayTitle.localizedStandardCompare($1.displayTitle)
            return name == .orderedSame ? $0.id < $1.id : name == .orderedAscending
        }.prefix(5))
    }
}
struct PlayerBanner:View {
    let profile:BrowserProfile
    let stats:PlayerStats
    @Environment(\.dynamicTypeSize) private var type
    let compact:Bool
    let recorded:Bool
    let fortnight:Int?
    let recentKnown:Int
    init(_ profile:BrowserProfile,compact:Bool=false,value:AccountValue?=nil,playback:AccountPlayback?=nil) {
        self.sharedValue=value
        self.profile=profile;self.compact=compact
        let recent=profile.library.filter(AccountLibraryOverview.included).compactMap(\.fortnight)
        fortnight=recent.isEmpty ? nil:recent.reduce(0,+)
        recentKnown=recent.count
        recorded=playback?.fallback.isEmpty==false
        stats=PlayerStats(playback.map{profile.library.map($0.displayed)} ?? profile.library,site:profile.site)
    }
    private func stat(_ value:String,_ caption:String)->some View {
        VStack(alignment:.leading,spacing:2){
            Text(value).font(PlayLogUI.valueFont).monospacedDigit().lineLimit(type.isAccessibilitySize ? nil:1).minimumScaleFactor(0.75)
            Text(caption).font(PlayLogUI.noteFont).opacity(0.77)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    @State private var estimate=AccountValue()
    var sharedValue:AccountValue?=nil
    private var tint:Color {
        switch profile.site {
        case .xbox:return Color(red:0.11,green:0.33,blue:0.14)
        case .steam:return Color(red:0.12,green:0.19,blue:0.33)
        case .psn:return Color(red:0.04,green:0.16,blue:0.32)
        case .epic:return Color(red:0.1,green:0.1,blue:0.13)
        default:return profile.site.ink
        }
    }
    private var identity:some View {
        HStack(spacing:9) {
            AccountBadge(profile:profile,size:compact ? 25:32,preferPlatform:compact)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:6) {
                    Text(compact ? profile.platformName:profile.bannerTitle).font(.subheadline.weight(.medium)).lineLimit(type.isAccessibilitySize ? nil:1)
                    if let level=profile.playerCard?.level {
                        Text((profile.site == .psn ? "★ ":"Lv.")+String(level)).font(.caption2.bold()).padding(3)
                            .overlay(RoundedRectangle(cornerRadius:3).stroke(.orange,lineWidth:1))
                    }
                }
                HStack(spacing:6) {
                    if !compact {
                        Text(profile.site.rawValue).bold()
                        if let state=profile.playerCard?.presence {Text(state)}
                        if let region=profile.declaredRegion {Text(region)}
                    }
                    if profile.issue != nil {Text(profile.readStatus).foregroundStyle(.orange)}
                }.font(PlayLogUI.noteFont).opacity(0.88)
            }
            Spacer(minLength:1)
            if compact {Image(systemName:"chevron.right").font(.caption.bold())}
            else if let d=profile.lastRead {
                Text("更新于 \(d.formatted(.relative(presentation:.numeric).locale(Locale(identifier:"zh_CN"))))").font(PlayLogUI.noteFont).opacity(0.8)
                    .accessibilityLabel("上次读取 "+d.formatted()).accessibilityIdentifier("account.synced")
            } else {
                Text(profile.readStatus).font(PlayLogUI.noteFont).accessibilityIdentifier("account.synced")
            }
        }
    }
    @ViewBuilder private var metrics:some View {
        let displayed=sharedValue ?? estimate
        let value=displayed.prices.isEmpty ? AccountPriceBook.shared.displayed(AccountPriceInput(profile)):displayed
        let xbox=profile.site == .xbox
        let four = !compact && (profile.site == .epic || xbox)
        let points=xbox ? profile.library.filter(AccountLibraryOverview.included).compactMap(\.points):[]
        if compact {
            let price=value.prices.isEmpty ? "—":"¥"+value.total
            let time=ProfileMetric.time(ProfileMetric.milliseconds(stats.minutes))
            let amount=profile.library.isEmpty && profile.lastRead==nil ? "—":stats.count.formatted()
            ShelfMetricStrip(values:[
                (!value.prices.isEmpty && value.prices.count<stats.count ? "部分估值":"参考估值",price),
                (stats.timeKnown>0 && stats.timeKnown<stats.count ? "已知时长":"总时长",time),
                ("游戏数量",amount)
            ])
        } else {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:type.isAccessibilitySize ? 1:(four ? 4:3)),alignment:.leading,spacing:8) {
            stat(value.total,value.prices.count<stats.count && !value.prices.isEmpty ? "部分估值 ¥":"账号价值 ¥")
            stat(stats.minutes.map{(Double($0)/60).formatted(.number.precision(.fractionLength(0...1)))} ?? "未知",stats.timeKnown>0 && stats.timeKnown<stats.count ? "已知时长 h":(recorded ? "游玩时长 h":"游戏时长 h"))
            stat(profile.library.isEmpty && profile.lastRead==nil ? "未知":stats.count.formatted(),"游戏数量")
            if four {
                if xbox {stat(points.isEmpty ? "未知":points.reduce(0,+).formatted(),"成就点数")}
                else {stat(stats.earned?.formatted() ?? "未知","成就数")}
            }
        }.padding(.vertical,2)
        }
    }
    @ViewBuilder private var social:some View {
        if profile.site == .psn {
            let tiers=profile.library.filter(AccountLibraryOverview.included).compactMap(\.trophyTiers).filter{$0.count==4}
            let colors:[Color]=[.cyan,.yellow,.gray,.orange]
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:type.isAccessibilitySize ? 2:4)) {
                ForEach(0..<4,id:\.self){i in
                    HStack(spacing:4) {
                        Image(systemName:"trophy.fill").foregroundStyle(colors[i])
                        Text(["白金","金","银","铜"][i]).font(PlayLogUI.noteFont)
                        Text(tiers.isEmpty ? "未知":tiers.map{$0[i]}.reduce(0,+).formatted())
                    }.lineLimit(1).minimumScaleFactor(0.7).accessibilityElement(children:.combine)
                }
            }.font(.caption.bold())
        } else if profile.site != .nintendo || profile.playerCard != nil {
            HStack(spacing:5) {
                if let count=profile.playerCard?.friendCount {
                    Text("好友 "+count.formatted()).font(PlayLogUI.noteFont).opacity(0.9)
                }
                if compact,let fortnight {
                    Text((recentKnown<stats.count ? "两周已知 " : "近两周 ")+ProfileMetric.time(ProfileMetric.milliseconds(fortnight)))
                        .font(PlayLogUI.secondaryFont.monospacedDigit()).opacity(0.88)
                }
                if profile.site == .steam,let code=profile.friendCode,!compact {
                    Spacer(minLength:2)
                    Button {UIPasteboard.general.string=code} label:{
                        Label("好友代码 "+code,systemImage:"doc.on.doc").font(PlayLogUI.secondaryFont).lineLimit(1)
                    }.buttonStyle(.plain).accessibilityIdentifier("account.friendCode")
                }
                ForEach(Array((profile.playerCard?.friends ?? []).prefix(type >= .xxLarge ? 0:(compact ? 3:4)).enumerated()),id:\.offset) { _,text in
                    if let url=PublicPlayerCard.imageURL(text) {
                        AsyncImage(url:url){image in image.resizable()} placeholder:{Color.white.opacity(0.12)}
                            .frame(width:20,height:20).clipShape(.rect(cornerRadius:3))
                    }
                }
                Spacer(minLength:0)

            }
        }
    }
    private var panel:some View {
        VStack(alignment:.leading,spacing:4) {
            identity
            metrics
            if !compact,let owner=profile.externalID {
                let id=owner.hasPrefix("profiles/") ? String(owner.dropFirst(9)):owner
                HStack {
                    Text(profile.site.rawValue+" ID").opacity(0.7)
                    Spacer()
                    Text(id).monospacedDigit().lineLimit(1).textSelection(.enabled)
                    Button {UIPasteboard.general.string=id} label:{Image(systemName:"doc.on.doc").frame(width:40,height:36)}
                        .accessibilityLabel("复制 ID").buttonStyle(.plain)
                }.font(PlayLogUI.secondaryFont)
            }
            if !compact,profile.site == .steam,profile.steamWishlistCount != nil || profile.steamCartCount != nil {
                HStack {
                    if let count=profile.steamWishlistCount {Label("心愿单 "+count.formatted(),systemImage:"heart")}
                    Spacer()
                    if let count=profile.steamCartCount {Label("购物车 "+count.formatted(),systemImage:"cart")}
                }.font(PlayLogUI.secondaryFont)
            }
            if profile.site == .psn || profile.playerCard != nil || (compact && fortnight != nil) || (!compact && profile.site != .nintendo) {
                social
            }
        }.padding(.horizontal,compact ? 16:12).padding(.vertical,compact ? 12:9)
        .frame(minHeight:compact && !type.isAccessibilitySize ? PlayLogUI.bannerHeight:nil)
        .foregroundStyle(.white)
        .background {
            ZStack {
                tint
                if let game=stats.top.first, !game.cover.isEmpty || game.catalogueID(for:profile.site) != nil {
                    game.artwork(profile.site,.hero).opacity(compact ? 0.50:0.34)
                } else {PlatformMark(site:profile.site,size:120).opacity(0.13).offset(x:86)}
                LinearGradient(colors:[tint.opacity(0.35),.black.opacity(0.64)],startPoint:.topTrailing,endPoint:.bottomLeading)
            }
        }.clipShape(.rect(cornerRadius:compact ? 0:PlayLogUI.cardRadius))
    }
    var body:some View {
        if sharedValue == nil {panel.modifier(LoadAccountValue(profile:profile,value:$estimate))}
        else {panel}
    }
}

/// The profile and its library share this single platform selector. Local
/// records remain reachable even when they have no linked platform account.
struct AccountDeck:View {
    let sites:[String]
    let platform:String
    let hasPlayers:Bool
    let select:(String)->Void
    let more:()->Void
    @Environment(\.playlogPalette) private var palette
    @Namespace private var rail
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func item(_ name:String)->some View {
        let active=platform==name
        let site=LibrarySite(rawValue:name)
        return Button {
            withAnimation(reduced ? nil:GameMotion.selection) {select(name)}
        } label:{
            Group {
                if let site { PlatformMark(site:site,size:17) }
                else {Text(name.isEmpty ? "其他":name).font(.caption.bold()).lineLimit(1).padding(.horizontal,6)}
            }
            .frame(minWidth:44,minHeight:30)
            .foregroundStyle(active ? Color.white:Color.white.opacity(0.68))
            .background {
                if active {
                    RoundedRectangle(cornerRadius:PlayLogUI.segmentRadius)
                        .fill(site?.ink ?? .white.opacity(0.18)).matchedGeometryEffect(id:"platform",in:rail)
                }
            }.frame(minHeight:44).contentShape(Rectangle())
        }.id(name).accessibilityLabel(name.isEmpty ? "其他":name)
            .accessibilityIdentifier(name=="全部" ? "profile.all":"library.platform."+name)
            .accessibilityAddTraits(active ? .isSelected:[])
    }
    var body:some View {
        HStack(spacing:PlayLogUI.tight) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:PlayLogUI.tight) { ForEach(sites,id:\.self) {item($0)} }.scrollTargetLayout()
                }.contentMargins(.horizontal,PlayLogUI.tight,for:.scrollContent).scrollTargetBehavior(.viewAligned)
                 .onChange(of:platform,initial:true) {_,value in
                     withAnimation(reduced ? nil:GameMotion.selection) {proxy.scrollTo(value,anchor:.center)}
                 }
            }
            if hasPlayers {
                Button(action:more) {
                    Label("更多",systemImage:"person.2.fill").font(.caption.bold()).foregroundStyle(.white)
                        .fixedSize().padding(.horizontal,9).frame(minWidth:52,minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("更多导入来源").accessibilityIdentifier("profile.accounts")
            }
        }.buttonStyle(.plain).padding(.horizontal,4)
            .frame(minHeight:44)
            .background(palette.hero[0])
    }
}

/// Both the account preview and the complete library use the same identity,
/// filtering and deterministic ordering; DLC and other products stay separate.
enum AccountLibraryQuery {
    static func playRows(for game:Candidate,profile:BrowserProfile,source:[Session])->[Session] {
        let scoped=source.filter{$0.deleted != true && $0.platform==profile.site.rawValue && $0.account==profile.alias}
        let title=StoreSearch.catalogueTitleKey(game.title)
        let needsFallback = !title.isEmpty && scoped.contains {row in
            row.countsAsPlay && row.appId?.isEmpty != false && StoreSearch.catalogueTitleKey(row.title)==title
        }
        var unique=false
        if needsFallback {
            var ids=Set(profile.library.filter{StoreSearch.catalogueTitleKey($0.title)==title}.map{ $0.id })
            for row in scoped where StoreSearch.catalogueTitleKey(row.title)==title {
                if let id=row.appId,!id.isEmpty {ids.insert(id)}
            }
            unique = ids==[game.id]
        }
        return scoped.filter {row in
            guard row.countsAsPlay else {return false}
            if let id=row.appId,!id.isEmpty {return id==game.id}
            return unique && StoreSearch.catalogueTitleKey(row.title)==title
        }.sorted {$0.end==$1.end ? $0.id<$1.id:$0.end>$1.end}
    }
    static func filtered(_ source:[Candidate],search:String,time:AccountLibraryOverview.TimeFilter)->[Candidate] {
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        return source.filter {
            AccountLibraryOverview.included($0) && time.accepts($0) &&
            (term.isEmpty || $0.id.caseInsensitiveCompare(term) == .orderedSame || StoreSearch.score($0.title,query:term)>0 || StoreSearch.score($0.displayTitle,query:term)>0)
        }
    }
    static func ordered(_ games:[Candidate],by order:String)->[Candidate] {
        games.sorted {
            let a=ShelfReading.value(order,minutes:$0.minutes,recent:$0.fortnight,game:$0)
            let b=ShelfReading.value(order,minutes:$1.minutes,recent:$1.fortnight,game:$1)
            if let before=ShelfReading.before(a,b,order) {return before}
            let name=$0.displayTitle.localizedStandardCompare($1.displayTitle)
            return name == .orderedSame ? $0.id<$1.id:name == .orderedAscending
        }
    }
}

struct AccountLibraryToolbar: View {
    let count:Int
    let total:Int
    @Binding var search:String
    @Binding var timeFilter:AccountLibraryOverview.TimeFilter
    @Binding var ordering:String
    @Binding var grid:Bool
    var selectGames:(() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var type
    private var filtering:Bool { !search.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || timeFilter != .all }
    @Environment(\.accessibilityReduceMotion) private var reduced
    let site:LibrarySite

    var body:some View {
        VStack(spacing:PlayLogUI.small) {
            HStack {
                Text("我的游戏").font(PlayLogUI.sectionTitle).accessibilityAddTraits(.isHeader)
                Text(filtering ? "\(count) / \(total)":"\(count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength:PlayLogUI.tiny)
                Menu {
                    Picker("游玩状态",selection:$timeFilter) {
                        ForEach(AccountLibraryOverview.TimeFilter.allCases){value in Text(value.rawValue).tag(value)}
                    }
                    Picker("排序",selection:$ordering) {
                        ForEach(["时长","成就","名称"],id:\.self){Text($0).tag($0)}
                        if !["时长","成就","名称"].contains(ordering) {Text(ordering).tag(ordering)}
                    }
                    if let selectGames {Button("选择入库",action:selectGames).accessibilityIdentifier("account.select")}
                    if filtering {Button("清除筛选"){search="";timeFilter = .all}}
                } label:{
                    HStack(spacing:3) {
                        Text(timeFilter == .all ? "全部时长":timeFilter.rawValue)
                        Image(systemName:"chevron.down").font(PlayLogUI.noteFont)
                    }.font(.caption.bold()).padding(.horizontal,10).frame(height:PlayLogUI.compactHeight).background(.primary.opacity(0.10),in:.rect(cornerRadius:PlayLogUI.controlRadius)).frame(minHeight:44)
                }.accessibilityIdentifier("account.timeFilter")
                if !type.isAccessibilitySize {
                    DashboardSwitch(second:$grid,labels:["列表","封面墙"],icons:["list.bullet","square.grid.2x2"],name:"display")
                        .frame(width:88)
                }
            }
            ShelfMetricControls(search:$search,order:$ordering,site:site,identifier:"account.library.search")
        }.buttonStyle(.borderless).animation(reduced ? nil:GameMotion.selection,value:grid)
    }
}

/// Browsing is a native pushed page; the account overview retains import and
/// batch editing controls. The shared grid preference and profile stay live.
struct AccountFullLibraryPage: View {
    @Binding var profile:BrowserProfile
    var playback:AccountPlayback?=nil
    @AppStorage("playlog.epic.showUncovered") private var includeMissing=true
    @Binding var grid:Bool
    let local:Bool
    let update:(Candidate)->Bool
    @State private var search=""
    @State private var ordering="时长"
    @State private var timeFilter:AccountLibraryOverview.TimeFilter = .all
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var widthClass

    var body:some View {
        let source=playback.map{profile.library.map($0.displayed)} ?? profile.library
        let games=source.filter {AccountLibraryOverview.included($0) && (profile.site != .epic || includeMissing || $0.hasEpicCover)}
        let items=AccountLibraryQuery.ordered(AccountLibraryQuery.filtered(games,search:search,time:timeFilter),by:ordering)
        let showingGrid=grid && !type.isAccessibilitySize
        let columns=GameShelfDensity.columns(grid:showingGrid,portrait:true,regular:widthClass == .regular,accessibility:type.isAccessibilitySize)
        return ScrollView {
            VStack(alignment:.leading,spacing:PlayLogUI.standard) {
                AccountLibraryToolbar(count:items.count,total:games.count,search:$search,timeFilter:$timeFilter,ordering:$ordering,grid:$grid,site:profile.site)
                if items.isEmpty {
                    GameStateView("没有匹配的游戏",systemImage:"magnifyingglass")
                } else {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:PlayLogUI.tight),count:columns),spacing:showingGrid ? PlayLogUI.tight:PlayLogUI.standard) {
                        ForEach(items){game in
                            GameArtworkLink {
                                PlayerGamePage(profile:profile,game:profile.library.first(where:{$0.id==game.id}) ?? game,local:local,update:update)
                            } label:{
                                AccountGameTile(game:game,site:profile.site,grid:showingGrid)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface())
            .modifier(PlayLogPageChrome(title:"全部游戏"))
            .accessibilityIdentifier("account.library.full")
    }
}

struct AccountGameTile:View {
    let game:Candidate
    let site:LibrarySite
    let grid:Bool
    var showAchievementBadge = true
    @Environment(\.playlogAccent) private var accent
    var body:some View {
        if grid {
            Color.clear.aspectRatio(0.69,contentMode:.fit).overlay {game.artwork(site,.poster)}
                .overlay(alignment:.bottomLeading) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(game.displayTitle).lineLimit(2).font(.caption.bold())
                        HStack(spacing:1) {
                            Text(game.timeLabel)
                            Spacer(minLength:0)
                            if let recent=game.fortnight {Text(shelfHours(recent)).opacity(0.82)}
                        }.font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        bar
                    }.foregroundStyle(.white).padding(8).padding(.top,24)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .background(LinearGradient(colors:[.clear,.black.opacity(0.94)],startPoint:.top,endPoint:.bottom))
                }.clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                .overlay(alignment: .topTrailing) {
                    if showAchievementBadge && (game.earned != nil || game.total != nil) {
                        Text(game.trophyLabel).font(.caption2.bold().monospacedDigit())
                            .padding(5).foregroundStyle(.white)
                            .background(.black.opacity(0.72), in: .rect(cornerRadius:PlayLogUI.controlRadius))
                            .padding(PlayLogUI.tiny)
                            .accessibilityLabel("个人成就 " + game.trophyLabel)
                    }
                }
        } else {
            HStack(spacing:PlayLogUI.small) {
                game.artwork(site,resolution:.thumbnail).frame(width:PlayLogUI.rowCoverWidth,height:PlayLogUI.rowCoverHeight).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                VStack(alignment:.leading,spacing:PlayLogUI.tight) {
                    Text(game.displayTitle).font(PlayLogUI.itemTitle).lineLimit(2)
                    ShelfNumbers(minutes:game.minutes,recent:game.fortnight,game:game,site:site)
                    bar
                }
            }
        }
    }
    @ViewBuilder private var bar:some View {
        ShelfProgress(game:game)
    }
}

/// Keep original-platform actions reachable without a second detour to the store.
struct PlayerGamePage:View {
    let profile:BrowserProfile
    let game:Candidate
    let local:Bool
    let update:(Candidate)->Bool
    @State private var resolved:StoreItem?
    @State private var readings=[Session]()
    @State private var loading=true

    private var original:some View {
        PlayerProductRecord(profile:profile,game:game,local:local,update:update)
    }
    var body:some View {
        Group {
            if let resolved {
                SteamDetail(seed:resolved,entries:readings,catalogPlatform:profile.site.rawValue,
                            sourceAccount:profile,sourceProduct:game)
                    .toolbar {
                        ToolbarItem(placement:.topBarTrailing) {
                            NavigationLink {original} label: {Label("平台档案",systemImage:"person.crop.circle")}
                        }
                    }
            } else if loading {GameLoadingLine("正在打开游戏详情")}
            else {original}
        }.task(id:game.id) {
            defer {loading=false}
            if local {
                readings=await Task.detached { (try? LocalJournal.read()) ?? [] }.value
            }
            if let id=game.catalogueID(for:profile.site) {
                resolved=StoreItem(id:id,name:game.displayTitle)
            } else if profile.site == .epic,game.canMatchBaseGame,
                      let match=try? await StoreSearch.catalogueMatch(game.title),!Task.isCancelled {
                resolved=SteamStore.searchItem(match)
            }
        }
    }
}

private struct PlayerProductRecord:View {
    let profile:BrowserProfile
    let game:Candidate
    let rows:[Session]
    let recordsAvailable:Bool
    let update:(Candidate)->Bool
    @Environment(\.playlogAccent) private var accent
    @State private var art:String
    @State private var picker=false
    init(profile:BrowserProfile,game:Candidate,local:Bool,update:@escaping (Candidate)->Bool) {
        self.profile=profile;self.game=game;self.update=update
        _art=State(initialValue:game.cover)
        let source=local ? (try? LocalJournal.read()):nil
        recordsAvailable=source != nil
        rows=AccountLibraryQuery.playRows(for:game,profile:profile,source:source ?? [])
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:PlayLogUI.standard) {
                GameCover(title:game.displayTitle,source:art,steam:game.artworkSteamID(profile.site,source:art),shape:.hero)
                    .aspectRatio(1.78,contentMode:.fit)
                    .modifier(PlayLogDetailArtwork(title:game.displayTitle,subtitle:profile.display+" · "+profile.alias))
                PlayLogDetailMetrics(values:[(game.timeLabel,"平台时长"),(recordsAvailable ? duration(rows):"—","本机记录"),(recordsAvailable ? "\(rows.count)":"—","游玩场次")])
                if game.earned != nil || game.total != nil {
                    VStack(alignment:.leading,spacing:PlayLogUI.tight) {
                        PlayLogSectionHeading(title:profile.site == .psn ? "奖杯进度":"成就进度")
                        Text(game.trophyLabel).font(PlayLogUI.pageTitle).monospacedDigit()
                        if let earned=game.earned,let total=game.total,total>0,earned>=0,earned<=total {
                            ProgressView(value:Double(earned),total:Double(total)).tint(accent)
                        }
                    }.modifier(PlayLogCard(inset:PlayLogUI.small))
                }
                if profile.site == .epic,let value=game.epicStoreURL,let url=Candidate.epicProductURL(value) {
                    Link(destination:url) {
                        HStack(spacing:10) {
                            PlatformMark(site:.epic,size:22)
                            Text("Epic 商店").font(PlayLogUI.itemTitle)
                            Spacer()
                            Image(systemName:"arrow.up.right.square")
                        }.modifier(PlayLogCard(inset:PlayLogUI.small))
                    }.buttonStyle(.plain)
                }
                if let id=game.catalogueID(for:profile.site) {
                    NavigationLink {
                        SteamDetail(seed:StoreItem(id:id,name:game.displayTitle),entries:rows,catalogPlatform:profile.site.rawValue,sourceAccount:profile,sourceProduct:game)
                    } label:{
                        HStack {
                            PlatformMark(site:.steam,size:22)
                            Text(profile.site == .steam ? "游戏资料、DLC 与评测":"Steam 公共资料、DLC 与评测").font(PlayLogUI.itemTitle)
                            Spacer()
                            Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont)
                        }.modifier(PlayLogCard(inset:PlayLogUI.small))
                    }.buttonStyle(.plain)
                    NavigationLink {
                        SteamPublicAchievementsPage(appID:id,title:game.displayTitle,account:profile.site == .steam ? profile:nil,
                                                    duration:game.minutes.map{shelfHours($0)},earned:profile.site == .steam ? game.earned:nil,
                                                    total:profile.site == .steam ? game.total:nil)
                    } label:{
                        PlayLogDisclosureRow(title:"全部成就",symbol:"trophy")
                    }.buttonStyle(.plain)
                } else {
                    Button {picker=true} label:{Label("从 Steam 匹配封面",systemImage:"photo.badge.plus")}.buttonStyle(.bordered)
                    
                }
                Divider()
                PlayLogSectionHeading(title:"最近游玩")
                if !recordsAvailable { Text("本机场次未读取").foregroundStyle(.secondary) }
                else if rows.isEmpty { Text("这个账号还没有记录本机场次。").foregroundStyle(.secondary) }
                ForEach(rows.prefix(RecentPlayPreview.limit)) { row in
                    LabeledContent(row.date.formatted(date:.abbreviated,time:.shortened),value:duration([row]))
                }
                if rows.count>RecentPlayPreview.limit {
                    NavigationLink {
                        List(rows) {row in
                            LabeledContent(row.date.formatted(date:.abbreviated,time:.shortened),value:duration([row]))
                        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"全部游玩记录"))
                    } label:{PlayLogDisclosureRow(title:"全部游玩记录",symbol:"clock.arrow.circlepath",detail:"\(rows.count) 场")}.buttonStyle(.plain)
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏详情"))
         .sheet(isPresented:$picker) {
            CoverMatch(title:game.title) { address in
                var changed=game;changed.cover=address
                if update(changed) {art=address;picker=false}
            }
         }
    }

}
private struct CoverMatch:View {
    @Environment(\.dismiss) private var dismiss
    @State private var query:String
    let pick:(String)->Void
    @State private var items:[StoreItem]=[]
    @State private var message=""
    @State private var busy=false
    init(title:String,pick:@escaping (String)->Void) {_query=State(initialValue:title);self.pick=pick}
    @State private var retry=0
    @MainActor private func search() async {
        items=[];message="";busy=false
        guard let term=StoreSearch.nonemptyQuery(query) else {return}
        busy=true
        do {
            try await Task.sleep(for:.milliseconds(300))
            let results=try await SteamStore.browse(term)
            guard !Task.isCancelled,term==StoreSearch.nonemptyQuery(query) else {return}
            items=results["搜索"] ?? []
            if items.isEmpty {message="没有匹配的封面"}
        } catch {
            guard !Task.isCancelled else {return}
            message="商店暂不可用"
        }
        busy=false
    }
    var body:some View {
        NavigationStack {
            List {
                TextField("搜索游戏名",text:$query).autocorrectionDisabled()
                if busy {ProgressView()}
                if !message.isEmpty {Button(message+" · 重试"){retry+=1}}
                ForEach(items) { item in
                    Button {pick(item.header)} label:{
                        HStack {
                            GameCover(title:item.name,source:item.header,steam:item.id).frame(width:116,height:56).clipShape(.rect(cornerRadius:7))
                            Text(item.name)
                        }
                    }.buttonStyle(.plain)
                }
            }.navigationTitle("匹配封面").navigationBarTitleDisplayMode(.inline)
                .task(id:[query,String(retry)]) {await search()}
                .toolbar {Button("取消"){dismiss()}}
        }
    }
}

struct NewPlayerHero:View {
    var body:some View {
        HStack(spacing:6) {
            VStack(alignment:.leading,spacing:10) {
                Text("导入来源").font(PlayLogUI.sectionTitle)
                Label("添加账号",systemImage:"plus.circle.fill")
                    .font(.caption.bold()).padding(.vertical,6).padding(.horizontal,10)
                    .background(.white.opacity(0.13),in:RoundedRectangle(cornerRadius:PlayLogUI.controlRadius))
            }.layoutPriority(1)
            Spacer(minLength:0)
            Color.clear.frame(maxWidth:100).frame(height:72).overlay {
                ZStack {
                    ForEach([120,164,208],id:\.self){width in
                        Circle().stroke(.white.opacity(0.17),lineWidth:1).frame(width:CGFloat(width))
                    }
                    Image(systemName:"gamecontroller.fill").resizable().scaledToFit()
                        .foregroundStyle(.white,.cyan).rotationEffect(.degrees(-22))
                        .shadow(color:.cyan.opacity(0.6),radius:12,y:8)
                    Image(systemName:"sparkle").foregroundStyle(.mint).offset(x:45,y:31)
                    Image(systemName:"sparkles").offset(x:-44,y:-42)
                }
            }
        }.foregroundStyle(.white).padding(20)
        .background(LinearGradient(colors:[Color(red:0.04,green:0.1,blue:0.21),Color(red:0.13,green:0.24,blue:0.50),.indigo],startPoint:.leading,endPoint:.bottomTrailing))
        .clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
    }
}
struct PlatformTile:View {
    let site:LibrarySite
    var remote=false
    private var subtitle:String {
        switch site {
        case .steam:return remote ? "授权读取":"登录游戏库"
        case .epic:return "读取购买记录"
        case .gog:return "公开库与时长"
        case .nintendo:return "手动录入与购买记录"
        case .psn:return "输入在线 ID"
        case .xbox:return "输入玩家代号"
        }
    }
    var body:some View {
        VStack(spacing:7) {
            PlatformMark(site:site,size:21).frame(width:34,height:34)
                .foregroundStyle(.white).background(site.ink,in:.rect(cornerRadius:PlayLogUI.compactRadius))
            Text(site == .nintendo ? "Switch" : site.rawValue)
                .font(.caption.weight(.semibold)).fixedSize(horizontal:false,vertical:true)
        }.padding(.vertical,11).frame(maxWidth:.infinity,minHeight:80)
            .glassEffect(.regular.interactive(),in:.rect(cornerRadius:PlayLogUI.cardRadius))
            .contentShape(Rectangle()).accessibilityHint(subtitle)
    }
}

enum CoverSuggestion {
    static func single(_ title:String,among items:[StoreItem])->StoreItem? {
        let key=StoreSearch.normalize(title)
        guard !key.isEmpty else {return nil}
        let hits=items.filter{$0.id>0 && StoreSearch.normalize($0.name)==key}
        return hits.count==1 ? hits.first:nil
    }
    static func applying(_ art:[String:String],to items:[Candidate])->[Candidate] {
        items.map { game in
            guard game.cover.isEmpty,let path=art[game.id],GameImages.steamID(path) != nil else {return game}
            var result=game;result.cover=path;return result
        }
    }
}

struct PlayerShortcut:View {
    let title,symbol:String
    let tint:Color
    @Environment(\.dynamicTypeSize) private var size
    var body:some View {
        let short=["成就与里程碑":"成就","降价与发行提醒":"提醒","设备与平台统计":"统计"][title] ?? title
        HStack(spacing:5) {
            Image(systemName:symbol).font(.body.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
            Text(short)
                .font(.subheadline.weight(.medium)).lineLimit(size.isAccessibilitySize ? nil:1).minimumScaleFactor(0.8)
        }.frame(minWidth:44,maxWidth:.infinity,minHeight:44)
         .contentShape(Rectangle())
         .accessibilityElement(children:.combine).accessibilityLabel(title)
    }
}

struct BattleCardSettings:View {
    let profile:BrowserProfile
    @AppStorage("playlog.cards.pins.v1") private var data=Data()
    @State private var query=""
    private var map:[UUID:[String]] {(try? JSONDecoder().decode([UUID:[String]].self,from:data)) ?? [:]}
    private func save(_ ids:[String]) {
        var next=map
        next[profile.id]=Array(ids.prefix(3))
        if let raw=try? JSONEncoder().encode(next) {data=raw}
    }
    private func label(_ game:Candidate)->some View {
        HStack {
            game.artwork(profile.site,resolution:.thumbnail).frame(width:72,height:42)
                .clipShape(.rect(cornerRadius:PlayLogUI.segmentRadius))
            VStack(alignment:.leading,spacing:3) {
                Text(game.displayTitle).font(PlayLogUI.itemTitle).lineLimit(2)
                Text(shelfHours(game.minutes)+"  ·  "+game.trophyLabel).foregroundStyle(.secondary)
                    .font(.caption.monospacedDigit())
            }
        }
    }
    var body:some View {
        let games=profile.library.filter(AccountLibraryOverview.included)
        let pinned=(map[profile.id] ?? []).compactMap{id in games.first{$0.id==id}}
        let ids=pinned.map(\.id)
        let available=AccountLibraryQuery.filtered(games,search:query,time:.all).filter{!ids.contains($0.id)}
        List {
            if !pinned.isEmpty {
                Section("已置顶 · \(pinned.count) / 3") {
                    ForEach(pinned) { game in
                        Button {save(ids.filter{$0 != game.id})} label:{
                            HStack {label(game);Spacer();Image(systemName:"minus.square").foregroundStyle(.red)}
                        }.buttonStyle(.plain).accessibilityHint("取消置顶")
                    }.onMove {from,to in
                        var next=ids
                        next.move(fromOffsets:from,toOffset:to)
                        save(next)
                    }
                }
            }
            Section(profile.site.rawValue+" · "+profile.bannerTitle) {
                ForEach(available) {game in
                    Button {save(ids+[game.id])} label:{
                        HStack {label(game);Spacer();Image(systemName:"plus.square").foregroundStyle(Color.accentColor)}
                    }.disabled(ids.count>=3).buttonStyle(.plain).accessibilityHint("置顶到战绩卡")
                }
            }
        }.searchable(text:$query,prompt:"搜索账号中的游戏")
            .toolbar{ToolbarItem(placement:.topBarTrailing){EditButton()}}
            .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"战绩卡管理"))
    }
}
