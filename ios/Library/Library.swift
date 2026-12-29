import SwiftUI

private func hours(_ seconds: Int) -> String {
    if seconds > 0 && seconds < 360 { return "<0.1h" }
    return String(format:"%.1fh",Double(seconds)/3600)
}

struct SteamGameActivity: Decodable, Equatable {
    let appId: String
    let minutes, recentMinutes, lastPlayed: Int?
}
struct SteamAccountActivity: Decodable, Equatable {
    let uid: String
    let synced, failed, automatic: Int
    let entries: [SteamGameActivity]
}
struct SteamObservation {
    let game: SteamGameActivity
    let synced, failed, automatic: Int
}
struct ActivityScope: Hashable {
    let base: URL?
    let key: String
    let archive: String?
}

enum SteamActivityService {
    static func read(base: URL,key: String,archive: String?,proof: Archive.Proof?,appId: Int? = nil) async throws -> [SteamAccountActivity] {
        var url = base.appending(path:"steam/activity")
        if let appId { url = url.appending(queryItems:[URLQueryItem(name:"appId",value:String(appId))]) }
        var request = URLRequest(url:url,timeoutInterval:20)
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        try Archive.protectVerified(&request,archive,proof)
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
        return try validated(JSONDecoder().decode([SteamAccountActivity].self,from:data))
    }
    static func validated(_ accounts:[SteamAccountActivity]) throws -> [SteamAccountActivity] {
        guard Set(accounts.map(\.uid)).count==accounts.count else{throw SyncProblem.rejected}
        for account in accounts {
            guard account.uid.range(of:"^[0-9]{17}$",options:.regularExpression) != nil,
                  Set(account.entries.map(\.appId)).count==account.entries.count else{throw SyncProblem.rejected}
            for game in account.entries {
                guard let id=UInt32(game.appId),id>0,
                      (0...100_000_000).contains(game.minutes ?? 0),
                      (0...100_000_000).contains(game.recentMinutes ?? 0),
                      (game.lastPlayed ?? 0)>=0 else{throw SyncProblem.rejected}
            }
        }
        return accounts
    }
    static func index(_ accounts:[SteamAccountActivity]) -> [String:[String:SteamObservation]] {
        var result = [String:[String:SteamObservation]]()
        for account in accounts {
            for game in account.entries {
                result[account.uid,default:[:]][game.appId] = SteamObservation(game:game,synced:account.synced,failed:account.failed,automatic:account.automatic)
            }
        }
        return result
    }
}

func shelfHours(_ minutes:Int?) -> String {
    guard let minutes,minutes>=0 else {return "未知"}
    if (1..<6).contains(minutes) {return "\(minutes)分"}
    return (Double(minutes)/60).formatted(.number.precision(.fractionLength(0...1)))+"h"
}
private func shelfColumns(_ site:LibrarySite?)->[String] {
    switch site {
    case .epic:return ["总时长","成就经验","成就数"]
    case .psn:return ["总时长","奖杯数","奖杯进度"]
    case .xbox:return ["总时长","成就点数","成就"]
    default:return ["总时长","两周时长","成就"]
    }
}
struct ShelfProgress:View {
    let order:String
    let value:Int?
    let peak:Int
    let game:Candidate?
    @Environment(\.playlogAccent) private var accent
    private var key:String {order.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))}
    private var color:Color {
        switch key {
        case "两周时长","平台近两周","记录近两周":return .teal
        case "成就","成就经验","成就点数","成就数","奖杯数","奖杯进度":return .yellow
        case "评分":return .orange
        default:return accent
        }
    }
    var body:some View {
        if let ratio=ShelfReading.fraction(order,value:value,peak:peak,game:game) {
            ProgressView(value:ratio).tint(color)
                .accessibilityLabel(key).accessibilityValue(ratio.formatted(.percent.precision(.fractionLength(0))))
        }
    }
}

struct ShelfNumbers:View {
    let minutes,recent:Int?
    let game:Candidate?
    let site:LibrarySite?
    @Environment(\.dynamicTypeSize) private var type
    var timeColumns=false
    private var mid:String {
        if timeColumns {return shelfHours(recent)}
        switch site {
        case .epic,.xbox:
            guard let v=game?.points else {return "未知"}
            return String(v)+(game?.maxPoints.map{"/\($0)"} ?? "")
        case .psn:return game?.earned?.formatted() ?? "未知"
        default:return shelfHours(recent)
        }
    }
    private var trailing:String {
        if site == .psn,let a=game?.earned,let b=game?.total,b>0 {return "\(100*a/b)%"}
        return game?.trophyLabel ?? "未知"
    }
    var body:some View {
        let middle=mid,last=trailing
        let columns=type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment:.leading,spacing:PlayLogUI.tiny))
            : AnyLayout(HStackLayout(spacing:PlayLogUI.tight))
        columns {
            Text(shelfHours(minutes)).frame(maxWidth:.infinity,alignment:.leading)
                .accessibilityLabel("总时长 "+shelfHours(minutes))
            if middle != "未知" || last != "未知" {
                Text(middle).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,alignment:type.isAccessibilitySize ? .leading:.center)
                Text(last).frame(maxWidth:.infinity,alignment:type.isAccessibilitySize ? .leading:.trailing)
            }
        }.font(PlayLogUI.columnFont).lineLimit(type.isAccessibilitySize ? nil:1).minimumScaleFactor(0.78)
         .accessibilityElement(children:.combine)
    }
}

struct ShelfMetricControls:View {
    @Binding var search:String
    @Binding var order:String
    let site:LibrarySite?
    let identifier:String
    var shelf=false
    var wishes=false
    var ratings=false
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var focused:Bool
    private var field:some View {
        HStack(spacing:4) {
            Image(systemName:"magnifyingglass")
            TextField("搜索",text:$search).focused($focused).autocorrectionDisabled()
                .accessibilityIdentifier(identifier).submitLabel(.search)
            if !search.isEmpty {
                Button {search=""} label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("清空搜索")
            }
        }.font(PlayLogUI.secondaryFont).padding(.horizontal,7).frame(minHeight:30)
            .background(Color.secondary.opacity(0.11),in:.rect(cornerRadius:PlayLogUI.segmentRadius)).frame(minHeight:44).onTapGesture{focused=true}
    }
    private var accountSorts:some View {
        ForEach(shelfColumns(site),id:\.self) { label in
            let active=order==label || order==label+"↑" || (order=="时长" && label=="总时长")
            Button {order = active && !order.hasSuffix("↑") ? label+"↑":label} label:{
                HStack(spacing:2) {
                    Text(label)
                    Image(systemName:active && order.hasSuffix("↑") ? "arrowtriangle.up.fill":"arrowtriangle.down.fill").font(.system(size:7))
                }.font(.caption.weight(active ? .bold:.regular)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(active ? Color.primary:Color.secondary)
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.trailing).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(active ? (order.hasSuffix("↑") ? "升序":"降序"):"")
        }
    }
    private var key:String {order.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))}
    private func choose(_ value:String) {
        order = key==value && !order.hasSuffix("↑") ? value+"↑":value
    }
    private var ascending:Bool {key=="名称" ? !order.hasSuffix("↑"):order.hasSuffix("↑")}
    private func heading(_ title:String,_ selected:Bool)->some View {
        HStack(spacing:1) {
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
            if selected {Image(systemName:ascending ? "chevron.up":"chevron.down").font(.system(size:8,weight:.bold))}
        }.font(.caption.weight(selected ? .bold:.medium)).foregroundStyle(selected ? Color.primary:.secondary)
         .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
    }
    private func menu(_ title:String,_ options:[String])->some View {
        Menu {
            ForEach(options,id:\.self) { value in
                Button {choose(value)} label:{
                    if key==value {Label(value,systemImage:ascending ? "arrow.up":"arrow.down")}
                    else {Text(value)}
                }
            }
        } label:{heading(title,options.contains(key))}
            .accessibilityLabel(title).accessibilityValue(options.contains(key) ? order:"")
            .accessibilityIdentifier("library.sort."+title)
    }
    @ViewBuilder private var sorts:some View {
        if !shelf {accountSorts}
        else {
            if wishes {
                Button {choose("名称")} label:{heading("名称",key=="名称")}
                menu("价格",["价格","最低价"])
                Button {choose("添加时间")} label:{heading("添加时间",key=="添加时间")}
            } else {
                menu("名称",["名称","最近活动"])
                let columns=shelfColumns(site)
                menu("总时长",["总时长","平台时长","记录时长"])
                menu("两周时长",["两周时长","平台近两周","记录近两周"])
                let extra=columns.filter{!["总时长","两周时长","成就"].contains($0)}
                if ratings || !extra.isEmpty {
                    menu(ratings ? "评分":"成就",(ratings ? ["评分","成就"]:["成就"])+extra)
                } else {
                    Button {if key != "成就" {order="成就"}} label:{heading("成就",key=="成就")}
                        .accessibilityIdentifier("library.sort.成就")
                }
            }
        }
    }
    var body:some View {
        if type.isAccessibilitySize || (shelf && type >= .xxLarge) {
            VStack(spacing:0) {
                field
                LazyVGrid(columns:[GridItem(.adaptive(minimum:98))],spacing:0) {sorts}
            }
        } else {
            HStack(spacing:2) {
                field.frame(maxWidth:focused ? .infinity:(shelf ? 74:119))
                if focused {Button("完成"){focused=false}.font(PlayLogUI.bodyFont)}
                else {sorts}
            }
        }
    }
}

enum ShelfReading {
    static func value(_ order:String,minutes:Int?,recent:Int?,game:Candidate?)->Int? {
        switch order.trimmingCharacters(in:CharacterSet(charactersIn:"↑")) {
        case "总时长","时长":return minutes
        case "两周时长":return recent
        case "成就经验","成就点数":return game?.points
        case "成就","成就数","奖杯数":return game?.earned
        case "奖杯进度":
            if let a=game?.earned,let b=game?.total,b>0 {return a*100000/b}
            return nil
        default:return nil
        }
    }
    // Each sort has its own scale. Counts and percentages are distinct.
    static func fraction(_ order:String,value:Int?,peak:Int,game:Candidate?)->Double? {
        let key=order.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))
        let numerator,denominator:Int
        switch key {
        case "最近活动","名称":return nil
        case "成就","奖杯进度":
            guard let a=game?.earned,let b=game?.total else {return nil}
            numerator=a;denominator=b
        case "评分":numerator=value ?? -1;denominator=10
        case "成就经验","成就点数":numerator=value ?? -1;denominator=game?.maxPoints ?? peak
        default:numerator=value ?? -1;denominator=peak
        }
        guard numerator>=0,denominator>0 else {return nil}
        return min(1,Double(numerator)/Double(denominator))
    }
    static func before(_ a:Int?,_ b:Int?,_ order:String)->Bool? {
        guard a != b else {return nil}
        guard let a else {return false}
        guard let b else {return true}
        return order.hasSuffix("↑") ? a<b:a>b
    }
}

/// Display-only links. Never add an entitlement, join records, or borrow time.
struct ShelfArtIndex {
    let links:[GOGMatch:Int]
    let scope:String?
    private var local=[String:Set<Int>]()
    init(rows:[Session],links:[GOGMatch:Int]=[:],scope:String?=nil) {
        self.links=links;self.scope=scope
        for row in rows where row.platform=="Steam" && row.kind=="library" && row.deleted != true {
            guard let product=row.appId,let id=Candidate.steamProduct(product) else {continue}
            let key=StoreSearch.catalogueTitleKey(row.title)
            if !key.isEmpty {local[key,default:[]].insert(id)}
        }
    }
    func art(_ row:Session,catalogue:CatalogueVersionIndex)->(Int,String?)? {
        guard !catalogue.hasCustomCover(row) else {return nil}
        if let key=GOGMatch(row,scope:scope),let id=links[key] {return (id,nil)}
        if let match=catalogue.steamArt(row) {return match}
        guard row.platform=="Epic" || row.platform=="GOG",row.kind=="library",
              catalogue.record(row)?.canMatchBaseGame != false,
              let choices=local[StoreSearch.catalogueTitleKey(row.title)],choices.count==1,
              let id=choices.first else {return nil}
        return (id,nil)
    }
}

struct ShelfGame: Identifiable {
    let record:Candidate?
    var rating:Int?
    var fullTime:Int? {platformMinutes ?? (sessions.isEmpty ? nil:total/60)}
    var twoWeeks:Int? {platformRecent ?? record?.fortnight ?? (sessions.isEmpty ? nil:recent/60)}
    func durationColumns(_ order:String)->(total:Int?,recent:Int?) {
        let value=order.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))
        let recorded=value=="记录时长" || value=="记录近两周"
        let platform=value=="平台时长" || value=="平台近两周"
        if recorded {return (sessions.isEmpty ? nil:total/60,sessions.isEmpty ? nil:recent/60)}
        if platform {return (platformMinutes,platformRecent ?? record?.fortnight)}
        return (fullTime,twoWeeks)
    }
    func metric(_ order:String)->Int? {
        switch order.trimmingCharacters(in:CharacterSet(charactersIn:"↑")) {
        case "记录时长":return sessions.isEmpty ? nil:total
        case "记录近两周":return sessions.isEmpty ? nil:recent
        case "平台时长":return platformMinutes
        case "平台近两周":return platformRecent ?? record?.fortnight
        case "最近活动":return last>0 ? last:nil
        case "评分":return rating
        default:return ShelfReading.value(order,minutes:fullTime,recent:twoWeeks,game:record)
        }
    }
    let id: String
    let title: String
    let versions, sessions: [Session]
    let recent, total: Int
    let activity: [String:SteamObservation]
    let platformRecent:Int?,platformLast:Int?
    let knownPlatformMinutes:[Int]
    let platformMinutes:Int?
    var preferredTime: String { platformMinutes.map { (knownPlatformMinutes.count > 1 ? "平台最长 " : "平台 ")+hours($0*60) } ?? (sessions.isEmpty ? "已入库" : "记录 "+hours(total)) }
    let cover: URL?
    let steamArtID:Int?
    let searchArtwork:String?
    let providerArt:URL?
    let platforms: String
    var last: Int { max(sessions.first?.end ?? 0,platformLast ?? 0) }
    var medals: [Session] {
        sessions.filter { !($0.achievement ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    }
    init(_ identity: String,_ items: [Session],_ since: Int, title: String? = nil, activity: [String:SteamObservation] = [:], catalogue:CatalogueVersionIndex = CatalogueVersionIndex([]), art:ShelfArtIndex=ShelfArtIndex(rows:[])) {
        id = identity
        self.title = title ?? items.first(where:{ $0.kind == "library" })?.title ?? items.first?.title ?? ""
        versions = items.filter { $0.kind == "library" }
        self.activity = activity
        let linked=items.filter{$0.kind=="library"}.compactMap{catalogue.record($0)}
        record=linked.count==1 ? linked.first:nil
        platformRecent=activity.values.compactMap{$0.game.recentMinutes}.max()
        platformLast=activity.values.compactMap{$0.game.lastPlayed}.max()
        let known=items.filter{$0.kind=="library"}.compactMap{row -> Int? in
            if let minutes=activity[row.id]?.game.minutes {return minutes}
            return row.minutes ?? catalogue.record(row)?.minutes
        }
        knownPlatformMinutes=known;platformMinutes=known.max()
        let plays = items.filter { $0.kind != "library" }.sorted { $0.end > $1.end }
        sessions = plays
        recent = playedSeconds(plays,since:since)
        total = playedSeconds(plays)
        platforms = Set(items.map(\.platform)).sorted().joined(separator:" · ")
        let addresses=(versions+plays).compactMap(\.cover)+linked.map(\.cover)
        let source=addresses.first { $0.hasPrefix("https://") }.flatMap { URL(string:$0) }
        let matches=(versions+plays).compactMap { art.art($0,catalogue:catalogue) }
        let unique=Set(matches.map { $0.0 })
        steamArtID=unique.count==1 ? unique.first:nil
        if art.scope=="local",unique.isEmpty,versions.count==1,let row=versions.first,catalogue.allowsCoverSearch(row) {
            searchArtwork=row.title
        } else {searchArtwork=nil}
        let versioned=unique.count==1 ? matches.compactMap { $0.1 }.first.flatMap { URL(string:$0) }:nil
        cover=versioned ?? source
        providerArt=versioned == nil ? nil:source
    }
}

enum WishSelection {
    static let filters=["全部","有价格","即将推出","暂无价格"]
    static func apply(_ items:[WatchedGame],query:String,filter:String,order:String)->[WatchedGame] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let key=order.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))
        return items.filter { row in
            guard term.isEmpty || row.name.localizedCaseInsensitiveContains(term) || String(row.appid)==term else {return false}
            switch filter {
            case "有价格":return row.price != nil
            case "即将推出":return row.comingSoon==true
            case "暂无价格":return row.price==nil
            default:return true
            }
        }.sorted { a,b in
            if key=="价格" || key=="最低价" {
                // Amounts are comparable within one store currency only.
                let ca=a.price?.currency ?? a.region,cb=b.price?.currency ?? b.region
                let x=key=="价格" ? a.price?.amount:a.lowest?.amount
                let y=key=="价格" ? b.price?.amount:b.lowest?.amount
                if x != nil,y != nil,ca != cb {return ca<cb}
                if let before=ShelfReading.before(x,y,order) {return before}
            }
            if key=="添加时间",a.added != b.added {return order.hasSuffix("↑") ? a.added<b.added:a.added>b.added}
            let cmp=a.name.localizedStandardCompare(b.name)
            if cmp == .orderedSame {return a.id<b.id}
            return order=="名称↑" ? cmp == .orderedDescending:cmp == .orderedAscending
        }
    }
}

private struct SteamWishList:View {
    let ids:[Int]
    let base:URL?
    let key:String
    let entries:[Session]
    @State private var titles=[Int:String]()
    var body:some View {
        List(ids,id:\.self) { id in
            let name=titles[id] ?? "Steam · \(id)"
            NavigationLink {
                SteamDetail(seed:StoreItem(id:id,name:name),entries:entries,base:base,key:key)
            } label:{
                HStack(spacing:10) {
                    GameCover(title:name,steam:id)
                        .frame(width:108,height:52).clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
                    Text(name).font(PlayLogUI.itemTitle).lineLimit(2)
                }
            }.task(id:id) {
                guard titles[id]==nil else {return}
                if let game=try? await SteamStore.details(id),!Task.isCancelled {titles[id]=game.name}
            }
        }.modifier(PlayLogPageChrome(title:"Steam 心愿单"))
    }
}

struct ShelfWishes:View {
    let order,filter:String
    let base:URL?
    let key:String
    let entries:[Session]
    let query:String
    let steam:BrowserProfile?
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @State private var items:[WatchedGame]?
    @State private var failed=false
    @State private var retry=0
    @State private var loaded:ActivityScope?
    private var scope:ActivityScope {ActivityScope(base:base,key:key,archive:archive)}
    var body:some View {
        LazyVStack(spacing:10) {
            if let steam,let count=steam.steamWishlistCount {
                if let ids=steam.steamWishlistIDs,!ids.isEmpty {
                    PlayLogRootLink {
                        SteamWishList(ids:ids,base:base,key:key,entries:entries)
                    } label:{
                        HStack {
                            Label("Steam 心愿单",systemImage:"heart")
                            Spacer()
                            Text("\(count) 款").monospacedDigit()
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.font(.subheadline.weight(.medium)).frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(PlayLogCard(inset:10))
                } else {
                    HStack {
                        Text("Steam 心愿单")
                        Spacer()
                        Text(count==0 ? "0 款":"\(count) 款 · 仅同步数量")
                    }.font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                }
            }
            Text("OneLog 心愿单").font(PlayLogUI.itemTitle).frame(maxWidth:.infinity,alignment:.leading)
            if failed && loaded==scope {Button("读取心愿单失败，重试"){retry+=1}}
            else if let items,loaded==scope {
                let matches=WishSelection.apply(items,query:query,filter:filter,order:order)
                if matches.isEmpty {GameStateView(items.isEmpty ? "心愿单为空":"没有匹配的游戏",systemImage:"bookmark")}
                ForEach(matches) {item in
                    PlayLogRootLink {
                        SteamDetail(seed:StoreItem(id:item.appid,name:item.name,image:item.image),entries:entries,base:base,key:key,shopRegion:item.region)
                    } label:{
                        HStack(spacing:10) {
                            GameCover(title:item.name,source:item.image,steam:item.appid)
                                .frame(width:112,height:54).clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
                            VStack(alignment:.leading,spacing:5) {
                                Text(item.name).font(PlayLogUI.itemTitle).lineLimit(2)
                                Text((SteamStore.regions[item.region] ?? item.region)+"  "+(item.price?.label ?? "—"))
                                    .font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }.buttonStyle(.plain)
                }
            } else {ProgressView()}
        }.padding(.horizontal,PlayLogUI.pageMargin).task(id:scope) {await load()}.task(id:retry) {if retry>0 {await load()}}
    }
    @MainActor private func load() async {
        let target=scope
        failed=false
        do {
            let data=try await PriceWatchClient(archive:archive,proof:proof,base:base,key:key).list(refresh:false)
            guard !Task.isCancelled,target==scope else {return}
            items=data;loaded=target
        } catch {if !Task.isCancelled,target==scope {failed=true;loaded=target}}
    }
}

/// Only visible games without an identified Steam image need a public search.
private actor ShelfCoverSearch {
    static let shared=ShelfCoverSearch()
    private struct Cached {let hit:StoreSearch.Hit?;let date:Date}
    private var results=[String:Cached]()
    private var running=0
    func find(_ title:String,retry:Date) async throws->StoreSearch.Hit? {
        let key=StoreSearch.catalogueTitleKey(title)
        guard !key.isEmpty else {return nil}
        while running>=2 {try await Task.sleep(for:.milliseconds(110))}
        if let cached=results[key],cached.date>=retry {return cached.hit}
        try Task.checkCancellation()
        running+=1
        defer {running-=1}
        let hit=try await StoreSearch.catalogueMatch(title)
        try Task.checkCancellation()
        if results.count>=1000,let oldest=results.min(by:{$0.value.date<$1.value.date}) {results[oldest.key]=nil}
        results[key]=Cached(hit:hit,date:.now)
        return hit
    }
}

private struct Artwork: View {
    let game: ShelfGame
    let portrait: Bool
    var fallback: URL? = nil
    var hero=false
    @Environment(\.gameAutomaticRefreshAllowed) private var allowed
    @Environment(\.scenePhase) private var scene
    @Environment(\.artworkRetry) private var retry
    @State private var matched:(title:String,hit:StoreSearch.Hit)?
    var body:some View {
        let query=fallback==nil && game.steamArtID==nil ? game.searchArtwork:nil
        let hit=matched?.title==query ? matched?.hit:nil
        let primary=fallback?.absoluteString ?? hit?.image ?? game.cover?.absoluteString ?? ""
        let id=fallback==nil ? game.steamArtID ?? hit?.id:nil
        let canLoad=allowed && scene == .active && query != nil
        GameCover(title:game.title,source:primary,steam:id,shape:hero ? .hero : (portrait ? .poster:.wide),
                  extra:fallback == nil && hit==nil ? game.providerArt:game.cover)
            .aspectRatio(portrait ? 0.72 : 1.82,contentMode:.fit)
            .task(id:[query ?? "",String(canLoad),String(retry.timeIntervalSinceReferenceDate)]) {
                guard canLoad,let query else {return}
                do {
                    try await Task.sleep(for:.milliseconds(280))
                    if let result=try await ShelfCoverSearch.shared.find(query,retry:retry),!Task.isCancelled {
                        matched=(query,result)
                    }
                } catch { /* Keep the provider image. */ }
            }
    }
}

// Snapshot every input to grouping, statistics and sorting together. A toolbar
// presentation or cover load must not rebuild the entire library on the UI thread.
struct ShelfQuery:Equatable {
    let entries:[Session]
    let groups:[GameGroup]
    let profiles:[PersonalProfile]
    let observations:[SteamAccountActivity]
    let platform,account,order,search,progressFilter,collectionFilter:String
    let day:Date
    var catalogue=CatalogueVersionIndex([])
    var segment="拥有游戏"
    var links=[GOGMatch:Int]()
    var linkScope:String?=nil

    private func displayTitle(_ key:String,_ rows:[Session],identity:GameIdentity)->String {
        // Preserve the user's custom version group title and never apply a
        // translated name across an unmatched product or account.
        if !key.hasPrefix("group:") {
            let names=Set(rows.compactMap{catalogue.displayTitle($0)})
            if names.count==1,let name=names.first {return name}
        }
        return identity.title(rows)
    }
    func result()->ShelfResult {
        let choices=Set(entries.compactMap{row -> [String]? in
            guard row.deleted != true,(platform=="全部" || row.platform==platform),let alias=row.account,!alias.isEmpty else{return nil}
            return [row.platform,alias]
        }).sorted{ lhs,rhs in lhs[0]==rhs[0] ? lhs[1]<rhs[1]:lhs[0]<rhs[0] }
        let options=Set(choices.map{$0[1]}).sorted()
        // The all-platform selector must never treat an alias as a globally
        // unique account. Account selection from that view sets its platform.
        // A linked account may still be awaiting import. Never show another
        // account's games under that banner just because its own list is empty.
        let selected=platform=="全部" ? "" : account
        let games=sortedGames(selected)
        let plays=games.flatMap(\.sessions).filter(\.countsAsPlay)
        var result=ShelfResult(source:self,aliases:options,accountChoices:choices,games:games,seconds:playedSeconds(plays),count:plays.count)
        for game in games {
            result.longest=max(result.longest,game.metric(order) ?? 0)
            if let minutes=game.platformMinutes {
                result.platformMinutes=(result.platformMinutes ?? 0)+minutes
            }
            let copies=game.versions.compactMap{catalogue.record($0)}
            if let count=copies.compactMap(\.earned).max() {result.earned=(result.earned ?? 0)+count}
            if copies.contains(where:AccountLibraryOverview.AchievementFilter.perfect.accepts) {result.perfect+=1}
        }
        return result
    }
    func sortedGames(_ alias: String) -> [ShelfGame] {
        let calendar = Calendar.current
        let since = calendar.date(byAdding:.day,value:-13,to:day) ?? .now
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let filtered = entries.filter {
            $0.deleted != true && (platform == "全部" || $0.platform == platform) &&
            (alias.isEmpty || $0.account == alias)
        }
        let identity = GameIdentity(entries,links:groups)
        let personalIndex=Dictionary(profiles.map{($0.identity,$0)},uniquingKeysWith:{first,_ in first})
        let grouped = identity.groups(filtered).filter { group,rows in
            if Task.isCancelled {return false}
            let matchedProfiles = Set(rows.map{PersonalIdentity($0)}).map{personalIndex[$0] ?? PersonalProfile(identity:$0)}
            if segment=="我的评分", !matchedProfiles.contains(where:{$0.rating != nil}) {return false}
            if segment=="完美通关", !rows.contains(where:{row in
                guard let game=catalogue.record(row) else {return false}
                return AccountLibraryOverview.AchievementFilter.perfect.accepts(game)
            }) {return false}
            let match = matchedProfiles.contains { p in
                (progressFilter.isEmpty || (progressFilter=="收藏" ? p.favorite : p.status==progressFilter)) &&
                (collectionFilter.isEmpty || p.collections.contains(collectionFilter))
            }
            return match && (term.isEmpty || displayTitle(group,rows,identity:identity).localizedCaseInsensitiveContains(term) ||
                identity.title(rows).localizedCaseInsensitiveContains(term) || rows.contains {
                    ($0.title+" "+$0.platform).localizedCaseInsensitiveContains(term) ||
                    StoreSearch.score($0.title,query:term)>0 ||
                    StoreSearch.score(catalogue.displayTitle($0) ?? "",query:term)>0 ||
                    ($0.appId ?? "").caseInsensitiveCompare(term) == .orderedSame
                })

        }
        let index = SteamActivityService.index(observations)
        let art=ShelfArtIndex(rows:entries,links:links,scope:linkScope)
        return grouped.map { pair in
            var activity = [String:SteamObservation]()
            for row in pair.value where row.kind == "library" && row.platform == "Steam" {
                if let uid = row.account,let appId = row.appId,let value = index[uid]?[appId] { activity[row.id] = value }
            }
            var item=ShelfGame(pair.key,pair.value,Int(since.timeIntervalSince1970),title:displayTitle(pair.key,pair.value,identity:identity),activity:activity,catalogue:catalogue,art:art)
            item.rating=pair.value.compactMap{personalIndex[PersonalIdentity($0)]?.rating}.max()
            return item
        }.sorted { a,b in
            if let earlier=ShelfReading.before(a.metric(order),b.metric(order),order) {return earlier}
            let comparison=a.title.localizedStandardCompare(b.title)
            if comparison == .orderedSame {return a.id<b.id}
            return order=="名称↑" ? comparison == .orderedDescending:comparison == .orderedAscending
        }
    }
}

struct ShelfResult {
    static func preview(_ items:[ShelfGame])->[ShelfGame] {
        var seen=Set<String>()
        var games=[ShelfGame]()
        // A lazy Collection can evaluate the predicate repeatedly while walking
        // its indices. Keep deduplication out of that predicate.
        for game in items {
            if seen.insert(game.title).inserted {games.append(game)}
            if games.count==3 {break}
        }
        return games
    }
    let source:ShelfQuery
    let aliases:[String]
    let accountChoices:[[String]]
    let games:[ShelfGame]
    let seconds,count:Int
    var platformMinutes:Int?
    var earned:Int?
    var perfect=0
    var longest:Int=0
}

/// Explicit portrait cover walls use three columns on phones; cinematic
/// wide artwork and larger accessibility text retain readable layouts.
enum GameShelfDensity {
    static func columns(grid: Bool, portrait: Bool, regular: Bool, accessibility: Bool) -> Int {
        guard grid, !accessibility else { return 1 }
        if regular { return portrait ? 4 : 3 }
        return portrait ? 3 : 2
    }
}

/// Resolve one duration and one list price per displayed work, independently of
/// the search field, the current sort and the selected progress filter.
struct ShelfOverview {
    let platform:String
    let games:Int
    let timed:Int
    let minutes:Int?
    let priced:Int
    let cents:Int?
    let art:ShelfGame?
    struct Share:Identifiable {
        let id:String
        let minutes:Int
    }
    let shares:[Share]
    // Attribute exactly the minutes used by the shelf total. An explicitly
    // merged work contributes its longest version once, even on tied accounts.
    static func breakdown(_ result:ShelfResult)->[Share] {
        var sums=[String:Int]()
        for game in result.games {
            guard let time=game.fullTime,time>0 else {continue}
            let name:String
            if game.platformMinutes != nil {
                let platforms=game.versions.compactMap { row -> String? in
                    let value=game.activity[row.id]?.game.minutes ?? row.minutes ?? result.source.catalogue.record(row)?.minutes
                    return value==time ? row.platform:nil
                }
                name=platforms.min() ?? "其他"
            } else {
                let sites=Set(game.sessions.filter(\.countsAsPlay).map(\.platform))
                name=sites.count==1 ? sites.first ?? "记录":"跨平台记录"
            }
            sums[name.isEmpty ? "其他":name,default:0]+=time
        }
        return sums.map{Share(id:$0.key,minutes:$0.value)}.sorted {
            $0.minutes==$1.minutes ? $0.id<$1.id:$0.minutes>$1.minutes
        }
    }
    init(_ result:ShelfResult,quotes:[String:Int]) {
        platform=result.source.platform
        shares=platform=="全部" ? Self.breakdown(result):[]
        games=result.games.count
        let times=result.games.compactMap(\.fullTime)
        timed=times.count
        minutes=times.isEmpty ? nil:times.reduce(0,+)
        let values=result.games.compactMap { game in
            game.versions.compactMap { row in
                quotes[row.id] ?? result.source.catalogue.record(row)?.listCNY
            }.max()
        }
        priced=values.count
        cents=values.isEmpty ? nil:values.reduce(0,+)
        art=result.games.first{$0.cover != nil || $0.steamArtID != nil}
    }
}

private struct ShelfDurationStrip:View {
    let parts:[ShelfOverview.Share]
    let total:Int
    private func tint(_ name:String)->Color {
        if let site=LibrarySite(rawValue:name) {return site.ink}
        return .gray
    }
    var body:some View {
        VStack(spacing:6) {
            GeometryReader { area in
                HStack(spacing:0) {
                    ForEach(parts) { part in
                        tint(part.id).overlay(.white.opacity(0.2))
                            .frame(width:area.size.width*CGFloat(part.minutes)/CGFloat(max(1,total)))
                    }
                }.clipShape(Capsule())
            }.frame(height:5).accessibilityHidden(true)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:PlayLogUI.standard) {
                    ForEach(parts) { part in
                        let percent=(Double(part.minutes)/Double(max(1,total))).formatted(.percent.precision(.fractionLength(0...1)))
                        HStack(spacing:4) {
                            if let site=LibrarySite(rawValue:part.id) {
                                PlatformMark(site:site,size:13).padding(3).background(tint(part.id),in:.rect(cornerRadius:4))
                            } else {Text(part.id)}
                            Text(shelfHours(part.minutes))
                            Text(percent).opacity(0.8)
                        }.font(PlayLogUI.noteFont.monospacedDigit()).fixedSize()
                         .accessibilityElement(children:.ignore).accessibilityLabel(part.id+" "+shelfHours(part.minutes)+" "+percent)
                    }
                }
            }
        }.accessibilityIdentifier("profile.durationShares")
    }
}

private struct ShelfFeature:View {
    let result:ShelfOverview?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.playlogPalette) private var palette
    private func metric(_ value:String,_ title:String)->some View {
        VStack(alignment:.leading,spacing:2) {
            Text(value).font(PlayLogUI.valueFont)
                .monospacedDigit().lineLimit(size.isAccessibilitySize ? nil:1).minimumScaleFactor(0.75)
            Text(title).font(PlayLogUI.noteFont).opacity(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View {
        let count=result?.games ?? 0
        let cost=result?.cents.map{(Double($0)/100).formatted(.number.precision(.fractionLength(0...2)))}
        let time=result?.minutes.map{(Double($0)/60).formatted(.number.precision(.fractionLength(0...1)))}
        VStack(spacing:PlayLogUI.small) {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:size.isAccessibilitySize ? 2:3),alignment:.leading,spacing:8) {
            metric(cost ?? "未知",cost != nil && result?.priced != count ? "部分估值 ¥":"游戏价值 ¥")
            metric(time ?? "未知",time != nil && result?.timed != count ? "已知时长 h":"游玩时长 h")
            metric(result?.games.formatted() ?? "未知","游戏数量")
        }
        if let result,let minutes=result.minutes,minutes>0,!result.shares.isEmpty {
            ShelfDurationStrip(parts:result.shares,total:minutes)
        }
        }.padding(PlayLogUI.standard)
         .frame(minHeight:size.isAccessibilitySize ? nil:PlayLogUI.bannerHeight)
         .foregroundStyle(.white)
         .background {
             // A scaled-to-fill poster must never dictate the size of the
             // background or overdraw the account controls after reuse.
             palette.hero[0].overlay {
                 if let art=result?.art {
                     GameCover(title:art.title,source:art.cover?.absoluteString ?? "",steam:art.steamArtID,
                               shape:.hero,extra:art.providerArt).opacity(0.37)
                 }
             }.overlay(Color.black.opacity(0.28)).clipped().allowsHitTesting(false)
         }
    }
}

/// One platform and account selection drives the banner, filters and visible games.
struct ShelfSelection: Hashable {
    let platform:String
    let account:String
    static let all=ShelfSelection(platform:"全部",account:"")
    init(platform:String,account:String="") {
        self.platform=platform
        self.account=platform=="全部" ? "":account
    }
    init(_ profile:BrowserProfile) {
        self.init(platform:profile.site.rawValue,account:profile.alias)
    }
    static func visibleRows(_ rows:[Session],hiding accounts:[BrowserProfile])->[Session] {
        let hidden=Set(accounts.map {ShelfSelection($0)})
        return rows.filter { row in
            guard row.deleted != true else {return false}
            guard !hidden.isEmpty,let alias=row.account else {return true}
            return !hidden.contains(ShelfSelection(platform:row.platform,account:alias))
        }
    }
    func player(in profiles:[BrowserProfile])->BrowserProfile? {
        guard !account.isEmpty else {return nil}
        return profiles.first{$0.site.rawValue==platform && $0.alias==account}
    }
}

/// Per-view memory only. The enclosing profile resets it when archives change.
struct ShelfPositionMemory {
    private var orders=[ShelfSelection:String]()
    private var offsets=[ShelfSelection:Double]()
    mutating func remember(_ order:String,for key:ShelfSelection) {orders[key]=order}
    mutating func remember(_ offset:Double,for key:ShelfSelection) {offsets[key]=max(0,offset)}
    func order(for key:ShelfSelection)->String {orders[key] ?? "总时长"}
    func offset(for key:ShelfSelection)->Double {offsets[key] ?? 0}
    mutating func clearOffsets() {offsets.removeAll()}
    mutating func remove(_ key:ShelfSelection) {orders[key]=nil;offsets[key]=nil}
}

struct GameShelf<Header: View, Settings: View>: View {
    @AppStorage("playlog.epic.showUncovered") private var includeMissing=true
    @AppStorage("playlog.catalogue.gog.links.v1") private var linkData=Data()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var nextActivity:ContinuousClock.Instant?
    @Environment(\.playlogLayout) private var layout
    @Environment(\.playlogPalette) private var palette
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    let entries: [Session]
    let allEntries: [Session]
    let base: URL?
    let key: String
    let record: (Session) -> Void
    let open: (Session) -> Void
    let players:[BrowserProfile]
    let hasPlayers:Bool
    let catalogue:CatalogueVersionIndex
    @ViewBuilder let header: () -> Header
    @ViewBuilder let settings: () -> Settings
    let openAccount:(UUID?)->Void
    let reloadRemote:(String?) async -> [Session]?
    let reloadAccounts:() async -> Void
    @EnvironmentObject private var versionGroups: GameGroupsModel
    @EnvironmentObject private var personal: PlayerJournalModel
    @Environment(\.playlogAccent) private var accent
    @State private var progressFilter = ""
    private let collectionFilter = ""
    @State private var search = ""
    @AppStorage("playlog.cards.pins.v1") private var pins=Data()
    @State private var chosen:ShelfSelection?
    @State private var memory=ShelfPositionMemory()
    @State private var position=ScrollPosition(edge:.top)
    @State private var restore:ShelfSelection?
    @State private var order = "总时长"
    @State private var segment="拥有游戏"
    @State private var wishSearch=""
    @State private var wishOrder="添加时间"
    @State private var wishFilter="全部"
    private var selection:ShelfSelection {chosen ?? players.first.map{ShelfSelection($0)} ?? .all}
    private var platform:String {selection.platform}
    private var account:String {selection.account}
    private var activeAccount:BrowserProfile? {selection.player(in:players)}
    private func selectPlatform(_ name:String,alias:String="") {
        let next=ShelfSelection(platform:name,account:alias)
        guard next != selection else {jumpToAccount();return}
        memory.remember(order,for:selection)
        chosen=next
        order=memory.order(for:next)
        restore=next
    }
    private func jumpToAccount() {
        restore=nil
        withAnimation(reduceMotion ? nil:.snappy) {position.scrollTo(edge:.top)}
    }
    private func selectPrimary(_ name:String) {
        let primary=players.first{$0.site.rawValue==name}
        selectPlatform(name,alias:primary?.alias ?? "")
    }
    @State private var observations = [SteamAccountActivity]()
    @State private var observationScope: ActivityScope?
    @State private var observationError = false
    @State private var observationRequest = UUID()
    private var scope: ActivityScope { ActivityScope(base:base,key:key,archive:archive) }
    @State private var snapshot:ShelfResult?
    @State private var overview:ShelfOverview?
    @State private var overviewRefresh=Date.distantPast
    @Environment(\.gameAutomaticRefreshAllowed) private var allowsRefresh
    private struct OverviewRequest:Equatable {
        let query:ShelfQuery?
        let refresh:Date
    }
    @State private var retryArt=Date.distantPast

    @MainActor private func refreshActivity(_ target: ActivityScope) async {
        guard scope==target,!Task.isCancelled else {return}
        if observationScope != target {
            observations = []; observationError = false; observationScope = target
        }
        guard let base = target.base else { return }
        let generation = UUID()
        observationRequest = generation
        do {
            let values = try await SteamActivityService.read(base:base,key:target.key,archive:target.archive,proof:proof)
            guard !Task.isCancelled,scope==target,observationScope == target,observationRequest == generation else { return }
            observations = values
            observationError = false
        } catch {
            if !Task.isCancelled,scope==target,observationScope == target,observationRequest == generation { observationError = true }
        }
    }
    @AppStorage("shelfPresentation") private var presentation = "automatic"
    private var effectivePresentation:String {
        ShelfPresentationPreference.resolved(presentation,legacyGrid:UserDefaults.standard.object(forKey:"shelfGrid") as? Bool)
    }
    private var grid:Bool {
        if type.isAccessibilitySize {return false}
        if effectivePresentation == "grid" {return true}
        if effectivePresentation == "list" || effectivePresentation == "tree" {return false}
        return layout.defaultGrid && segment=="拥有游戏"
    }
    private var presentationTitle:String {
        switch effectivePresentation {
        case "list": return "列表"
        case "grid": return "封面墙"
        case "tree": return "平台树"
        default: return "自动"
        }
    }
    private func presentationAction(_ value:String,_ title:String,_ icon:String) -> some View {
        Button {
            presentation=ShelfPresentationPreference.choose(value)
        } label: {
            Label(title,systemImage:effectivePresentation == value ? "checkmark" : icon)
        }
        .accessibilityIdentifier("library.presentation."+value)
    }
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var widthClass
    private func metadataCover(_ game:ShelfGame) -> URL? {
        for row in game.versions+game.sessions {if let cover=personal.metadata[PersonalIdentity(row)]?.cover,!cover.isEmpty,let url=URL(string:cover) {return url}}
        return nil
    }
    @ViewBuilder private func platformBadge(_ game:ShelfGame)->some View {
        if platform=="全部" || (account.isEmpty && (snapshot?.aliases.count ?? 0)>1) {
            let names=Set((game.versions+game.sessions).compactMap(\.account).filter{!$0.isEmpty})
            HStack(spacing:3) {
                let sites=Set((game.versions+game.sessions).map(\.platform)).sorted()
                ForEach(sites.prefix(3),id:\.self) { source in
                    if let site=LibrarySite(rawValue:source) {PlatformMark(site:site,size:14)}
                    else {Text(source).lineLimit(1)}
                }
                if sites.count>3 {Text("+\(sites.count-3)")}
                if sites.count==1 && !account.isEmpty && names.count==1 {
                    Text(names.first ?? "").lineLimit(1).minimumScaleFactor(0.7)
                }
            }.font(.caption2.bold()).padding(.horizontal,4).padding(.vertical,2)
                .foregroundStyle(.white).background(.black.opacity(0.74),in:.rect(cornerRadius:3))
                .accessibilityLabel(game.platforms+" "+names.sorted().joined(separator:" "))
        }
    }
    private func gameLink(_ game:ShelfGame)->some View {
            PlayLogRootLink(coverZoom:true) {
                CataloguePage(versions: game.versions + game.sessions,
                              context: GameContext(rows: entries, base: base, key: key, archive: archive)) {
                    NavigationLink {
                        GameProfile(game:game,base:base,key:key,record:record,open:open,allEntries:entries)
                    } label: { Label("游戏档案", systemImage: "person.crop.circle") }
                }
            } label: {
                if grid {
                    VStack(alignment:.leading,spacing:5) {
                        Artwork(game:game,portrait:layout != .cinema,fallback:metadataCover(game))
                            .overlay(alignment:.bottomLeading) {
                                Text(segment=="我的评分" ? "★ "+String(game.rating ?? 0)+" / 10":game.preferredTime)
                                    .font(.caption.bold()).foregroundStyle(.white).padding(7)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .background(LinearGradient(colors:[.clear,.black.opacity(0.8)],startPoint:.top,endPoint:.bottom))
                            }.clipShape(RoundedRectangle(cornerRadius:layout.radius/2))
                        Text(game.title).font(.caption.weight(.semibold)).lineLimit(1)
                        PlatformCaption(name:game.platforms).lineLimit(1)
                    }.padding(PlayLogUI.tiny).frame(maxWidth:.infinity,alignment:.leading)
                } else {
                    HStack(alignment:.center,spacing:PlayLogUI.small) {
                        Artwork(game:game,portrait:false,fallback:metadataCover(game))
                            .frame(width:type.isAccessibilitySize ? 74:PlayLogUI.rowCoverWidth,height:PlayLogUI.rowCoverHeight)
                            .overlay(alignment:.topLeading){platformBadge(game)}
                            .clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
                        VStack(alignment:.leading,spacing:4) {
                            HStack(spacing:4) {
                                Text(game.title).font(PlayLogUI.itemTitle).lineLimit(type.isAccessibilitySize ? nil:1)
                                if segment=="我的评分",let rating=game.rating {
                                    Label("\(rating)",systemImage:"star.fill").font(.caption.bold()).foregroundStyle(.orange)
                                }
                            }
                            let times=game.durationColumns(order)
                            ShelfNumbers(minutes:times.total,recent:times.recent,game:game.record,site:LibrarySite(rawValue:platform),timeColumns:true)
                            if order.hasPrefix("最近活动"),game.last>0 {
                                Text(Date(timeIntervalSince1970:Double(game.last)),format:.dateTime.year().month().day().hour().minute())
                                    .font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                            } else {
                                ShelfProgress(order:order,value:game.metric(order),peak:snapshot?.longest ?? 0,game:game.record).frame(height:4)
                            }
                        }
                    }.padding(.vertical,PlayLogUI.tiny).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }
            }.buttonStyle(.plain)
             .contextMenu {
                 if game.versions.count>1 {
                     ForEach(game.versions) { version in
                         PlayLogRootLink {
                             HomeGameDetail(row:version,context:GameContext(rows:entries,base:base,key:key,archive:archive))
                         } label:{Text(version.platform+" · "+(version.account ?? "本机")+" · "+shelfHours(version.minutes))}
                     }
                 }
                 if let id=activeAccount?.id,let item=game.record {
                     PinGameAction(player:id,game:item.id,pins:$pins)
                 }
             }
    }

    @MainActor private func loadOverview() async {
        guard let summary=overviewInput else {return}
        let book=AccountPriceBook.shared
        let source=players.filter{platform=="全部" || $0.site.rawValue==platform}
        if overviewRefresh != .distantPast,scene == .active,allowsRefresh {
            for player in source {
                guard !Task.isCancelled else {return}
                guard player.lastRead != nil,player.issue==nil,player.accessIssue==nil,
                      player.transferID==nil || player.observedFields != nil else {continue}
                _=try? await book.estimate(AccountPriceInput(player),refresh:overviewRefresh)
            }
        }
        guard !Task.isCancelled else {return}
        var prices=[ShelfSelection:[String:Int]]()
        for player in source {
            prices[ShelfSelection(player)]=book.displayed(AccountPriceInput(player)).prices
        }
        let values=prices
        let worker=Task.detached(priority:.userInitiated) {
            var quotes=[String:Int]()
            for row in summary.entries where row.kind=="library" && row.deleted != true {
                guard let product=row.appId,let alias=row.account else {continue}
                let key=ShelfSelection(platform:row.platform,account:alias)
                quotes[row.id]=values[key]?[product]
            }
            return ShelfOverview(summary.result(),quotes:quotes)
        }
        let next=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
        if !Task.isCancelled {overview=next}
    }
    private var overviewInput:ShelfQuery? {
        guard activeAccount==nil else {return nil}
        return ShelfQuery(entries:entries,groups:versionGroups.snapshot.groups,profiles:[],
                          observations:observationScope==scope ? observations:[],platform:platform,
                          account:account,order:"总时长",search:"",progressFilter:"",collectionFilter:"",
                          day:Calendar.current.startOfDay(for:.now),catalogue:catalogue,links:GOGMatch.links(linkData),linkScope:base==nil ? "local":archive)
    }

    private var platforms:[String] {
        let list=LibrarySite.deckLeaders(players).map{$0.site.rawValue}
        let available=Set(entries.map(\.platform)+list)
        let known=list+LibrarySite.allCases.map(\.rawValue).filter{available.contains($0) && !list.contains($0)}
        return ["全部"]+known+available.subtracting(known).subtracting(["全部"]).sorted()
    }
    @ViewBuilder private func accountHeader() -> some View {
        if platforms.count>1 || hasPlayers || !entries.isEmpty {
            VStack(spacing:0) {
                AccountDeck(sites:platforms,platform:platform,hasPlayers:hasPlayers,
                            select:selectPrimary,more:{openAccount(nil)})
                    .zIndex(1)
                if let player=activeAccount {
                    playerBanner(player)
                } else if !entries.isEmpty {
                    ShelfFeature(result:overview?.platform==platform ? overview:nil).accessibilityIdentifier("profile.summary")
                }
            }.background(palette.hero[0]).clipShape(.rect(cornerRadius:PlayLogUI.cardRadius))
             .gameSelection(selection)
             .padding(.horizontal,PlayLogUI.pageMargin)
            if let player=activeAccount {
                PlayerHighlights(player:player,context:GameContext(rows:entries,base:base,key:key,archive:archive),pins:$pins)
                    .padding(.horizontal,PlayLogUI.pageMargin).id(player.id)
            }
        }
    }
    private func playerBanner(_ player:BrowserProfile)->some View {
        let sites=LibrarySite.deckLeaders(players).map{$0.site.rawValue}
        return VStack(spacing:8) {
            Button {openAccount(player.id)} label:{
                PlayerBanner(player,compact:true,playback:AccountPlayback(player,rows:entries)).frame(maxWidth:.infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("player."+player.site.rawValue)
             .simultaneousGesture(DragGesture(minimumDistance:36).onEnded { value in
                 guard abs(value.translation.width)>abs(value.translation.height),
                       let index=sites.firstIndex(of:player.site.rawValue) else {return}
                 let next=index+(value.translation.width<0 ? 1 : -1)
                 if sites.indices.contains(next) {
                     withAnimation(reduceMotion ? nil:.snappy) {selectPrimary(sites[next])}
                 }
             })
        }.id(player.id)
    }

    private func direction(_ sorting:Binding<String>)->some View {
        let field=sorting.wrappedValue.trimmingCharacters(in:CharacterSet(charactersIn:"↑"))
        let normal=field=="名称"
        let ascending=Binding(get:{sorting.wrappedValue.hasSuffix("↑") != normal},set:{value in
            sorting.wrappedValue=field+(value != normal ? "↑":"")
        })
        return Picker("排序方向",selection:ascending) {
            Label("升序",systemImage:"arrow.up").tag(true)
            Label("降序",systemImage:"arrow.down").tag(false)
        }.pickerStyle(.inline)
    }
    private var libraryFilter:some View {
        Menu {
            direction($order)
            Divider()
            Picker("游戏进度",selection:$progressFilter) {
                Text("全部进度").tag("")
                ForEach(PersonalProfile.statuses+["收藏"],id:\.self){Text($0).tag($0)}
            }.pickerStyle(.inline)
        } label:{filterLabel(!progressFilter.isEmpty)}
            .accessibilityIdentifier("library.filters").accessibilityValue(progressFilter)
    }

    private func filterLabel(_ active:Bool)->some View {
        Image(systemName:active ? "line.3.horizontal.decrease.circle.fill":"line.3.horizontal.decrease")
            .font(.body.weight(.medium)).frame(width:44,height:44).contentShape(Rectangle())
            .accessibilityLabel("筛选")
    }
    private var wishFilters:some View {
        Menu {
            direction($wishOrder)
            Divider()
            Picker("心愿单",selection:$wishFilter) {
                ForEach(WishSelection.filters,id:\.self) {Text($0).tag($0)}
            }.pickerStyle(.inline)
        } label:{filterLabel(wishFilter != "全部")}
         .accessibilityIdentifier("library.filters").accessibilityValue(wishFilter)
    }
    private var actions:some View {
                Menu {
                    presentationAction("automatic","自动","rectangle.grid.2x2")
                    presentationAction("list","列表","list.bullet")
                    presentationAction("grid","封面墙","square.grid.2x2")
                    presentationAction("tree","平台树","list.bullet.indent")
                } label: {
                    Label("游戏库布局",systemImage:"rectangle.grid.2x2")
                }.accessibilityLabel("游戏库布局").accessibilityValue(presentationTitle)
                 .accessibilityIdentifier("library.presentation")

    }

    private var controls:some View {
        VStack(alignment:.leading,spacing:5) {
            ShelfCategories(selection:$segment,site:LibrarySite(rawValue:platform))
            HStack(spacing:1) {
                if segment=="心愿单" {
                    ShelfMetricControls(search:$wishSearch,order:$wishOrder,site:nil,identifier:"library.wishSearch",shelf:true,wishes:true)
                    wishFilters
                } else {
                    ShelfMetricControls(search:$search,order:$order,site:LibrarySite(rawValue:platform),identifier:"library.search",shelf:true,ratings:segment=="我的评分")
                    libraryFilter
                }
            }.buttonStyle(.plain)
        }.padding(.horizontal,PlayLogUI.pageMargin)
    }

    var body:some View {
        let input=ShelfQuery(entries:entries,groups:versionGroups.snapshot.groups,profiles:personal.profiles,
                             observations:observationScope==scope ? observations : [],platform:platform,
                             account:account,order:order,search:search,progressFilter:progressFilter,
                             collectionFilter:collectionFilter,day:Calendar.current.startOfDay(for:.now),
                             catalogue:catalogue,segment:segment,links:GOGMatch.links(linkData),linkScope:base==nil ? "local":archive)
        let ready=snapshot?.source==input ? snapshot : nil
        let unfiltered=ready?.games ?? []
        let games=includeMissing ? unfiltered:unfiltered.filter { row in
            row.platforms != "Epic" || row.record?.hasEpicCover==true || row.cover != nil || row.steamArtID != nil || row.providerArt != nil
        }
        let columns = GameShelfDensity.columns(grid:grid,portrait:layout != .cinema,regular:widthClass == .regular,accessibility:type.isAccessibilitySize)
        ScrollView {
            VStack(spacing:PlayLogUI.tight) {
                accountHeader()
                header()
                controls
                LazyVStack(spacing:PlayLogUI.tight) {
                    shelfContent(games:games,ready:ready,columns:columns)
                }
            }
        }
         .scrollPosition($position)
         .onScrollPhaseChange { _,phase,context in
             if phase == .idle,restore==nil,position.isPositionedByUser {
                 let geometry=context.geometry
                 memory.remember(Double(geometry.contentOffset.y+geometry.contentInsets.top),for:selection)
             }
         }
         .onChange(of:[search,wishSearch,progressFilter,collectionFilter,segment,presentation]) {_,_ in
             memory.clearOffsets()
         }
         .environment(\.artworkRetry,retryArt)
         .task(id:OverviewRequest(query:overviewInput,refresh:overviewRefresh)) {
             await loadOverview()
         }
         .task(id:input) {
             if !input.search.isEmpty {
                 do {try await Task.sleep(for:.milliseconds(150))} catch {return}
             }
             guard !Task.isCancelled else {return}
             let worker=Task.detached(priority:.userInitiated) { input.result() }
             let value=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
             guard !Task.isCancelled else {return}
             snapshot=value
             if restore==selection {
                 await Task.yield()
                 guard !Task.isCancelled,restore==selection else {return}
                 position.scrollTo(y:CGFloat(memory.offset(for:selection)))
                 restore=nil
             }
         }
         .task(id:scene == .active ? scope:nil) {
             guard scene == .active else {return}
             let target = scope
             if observationScope != target || target.base == nil {nextActivity=nil}
             let clock=ContinuousClock()
             while !Task.isCancelled {
                 if observationScope==target,let nextActivity {
                     do {try await clock.sleep(until:nextActivity)} catch {return}
                 }
                 guard !Task.isCancelled,scene == .active,scope==target else {return}
                 await refreshActivity(target)
                 if target.base == nil || Task.isCancelled { break }
                 nextActivity=clock.now.advanced(by:.seconds(60))
             }
         }
         .refreshable {
             retryArt=Date()
             await reloadAccounts()
             if activeAccount==nil {overviewRefresh=retryArt}
             await refreshActivity(scope)
             await personal.refresh()
         }
         .onChange(of:players.map { ShelfSelection($0) }) { old,new in
             // If an explicitly selected account was removed or hidden, do
             // not keep a stale alias attached to a different banner.
             for key in old where !new.contains(key) {memory.remove(key)}
             if let chosen,old.contains(chosen),!new.contains(chosen) {
                 self.chosen=nil;restore=nil;order="总时长";jumpToAccount()
             }
         }
         .scrollDismissesKeyboard(.interactively)
         .onChange(of:segment) {_,next in
             if next != "我的评分",order.hasPrefix("评分") {order="总时长"}
         }
         .toolbar {
             ToolbarItemGroup(placement:.topBarLeading) {
                 PlayLogRootLink {
                     VersionGroupsView(entries:allEntries,catalogue:catalogue,
                                       local:base==nil,ledgerScope:base==nil ? "local":archive,reloadRemote:reloadRemote)
                 } label: { Label("版本管理",systemImage:"square.stack") }
                     .accessibilityIdentifier("library.versions")
                 actions
             }
             ToolbarItem(placement:.topBarTrailing) {settings()}
         }
    }

    @ViewBuilder private func shelfContent(games:[ShelfGame],ready:ShelfResult?,columns:Int)->some View {
            if observationScope == scope && observationError {
                Text("平台活动暂时无法刷新，保留最近已读取的数据。")
                    .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).padding(.horizontal,PlayLogUI.pageMargin)
            }
            if segment=="心愿单" {
                ShelfWishes(order:wishOrder,filter:wishFilter,base:base,key:key,entries:entries,query:wishSearch,steam:activeAccount?.site == .steam ? activeAccount:nil)
            } else if ready == nil {
                GameLoadingLine("正在整理游戏库").padding()
            } else if games.isEmpty {
                if !search.isEmpty || !progressFilter.isEmpty || !collectionFilter.isEmpty {
                    GameStateView("没有匹配的游戏",systemImage:"magnifyingglass",action:"清除搜索与筛选"){search="";progressFilter=""}
                } else if segment != "拥有游戏" {
                    GameStateView(segment=="我的评分" ? "暂无评分":"暂无全成就游戏",systemImage:segment=="我的评分" ? "star":"trophy")
                } else if let player=activeAccount, !player.library.isEmpty,
                          !entries.contains(where:{$0.platform==platform && $0.account==account}) {
                    Button("查看未入库游戏"){openAccount(player.id)}.buttonStyle(.glass)
                } else if entries.isEmpty {
                    GameStateView("游戏库为空",systemImage:"books.vertical")
                } else {
                    VStack(spacing:8) {
                        GameStateView("暂无匹配游戏",systemImage:"magnifyingglass",description:Text("试试切换平台或进度。"))
                        Button("清除搜索与筛选") {
                            search="";selectPlatform("全部");progressFilter=""
                        }.buttonStyle(.bordered)
                    }
                }
            }
            if segment != "心愿单" {
            if effectivePresentation=="tree" {
                LazyVStack(spacing:layout.gap) {
                    let grouped=Dictionary(grouping:games,by: \.platforms)
                    ForEach(grouped.keys.sorted(),id:\.self) {name in
                        DisclosureGroup {
                            ForEach(grouped[name] ?? []) {game in gameLink(game)}
                        } label:{
                            HStack {Text(name.isEmpty ? "未记录平台":name).font(PlayLogUI.sectionTitle);Spacer();Text(String(grouped[name]?.count ?? 0)).monospacedDigit().foregroundStyle(.secondary)}
                        }.modifier(PlayLogCard(inset:PlayLogUI.small))
                    }
                }.padding(.horizontal,PlayLogUI.pageMargin).padding(.bottom)
            } else {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:PlayLogUI.tight),count:columns),spacing:grid ? 9:6) {
                    ForEach(games) {game in gameLink(game)}
                }.padding(.horizontal,PlayLogUI.pageMargin).padding(.bottom)
            }
            }

    }
}

private func metric(_ number:String,_ label:String,secondary:Color = .secondary) -> some View {
    VStack(spacing:4) {
        Text(number).font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        Text(label).font(PlayLogUI.secondaryFont).foregroundStyle(secondary)
    }.frame(maxWidth:.infinity)
}

struct SteamPlatformActivityCard: View {
    @Environment(\.playlogLayout) private var layout
    let row: Session
    let observation: SteamObservation?
    var body: some View {
        let currentTotal = observation != nil ? observation?.game.minutes : row.minutes
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(row.platform).font(PlayLogUI.sectionTitle)
                Spacer()
                Text((row.account ?? "").isEmpty ? "默认档案" : row.account ?? "").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
            HStack {
                metric(currentTotal.map{hours($0*60)} ?? "未提供","累计时长")
                metric(observation?.game.recentMinutes.map{hours($0*60)} ?? "未提供","平台近两周")
            }
            Divider()
            LabeledContent("平台最后游玩",value:observation?.game.lastPlayed.map {
                Date(timeIntervalSince1970:Double($0)).formatted(date:.abbreviated,time:.omitted)
            } ?? "未提供").font(PlayLogUI.bodyFont)
            if let observation {
                Text("截至 "+Date(timeIntervalSince1970:Double(observation.synced)).formatted()
                     + (observation.failed == 1 ? " · 最近同步失败" : observation.automatic == 0 ? " · 自动同步暂停" : ""))
                    .font(PlayLogUI.noteFont).foregroundStyle(.secondary)
            } else {
                Text("暂无平台活动快照，累计为已保存的历史数据。").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
            }
        }.modifier(PlayLogCard(inset:14))
    }
}

/// Resolve progress through an exact platform, account and product match.
/// A title match alone may belong to a different edition or a different player.
struct SavedProgress:Identifiable,Equatable {
    let id:String
    let platform,alias:String
    let earned:Int
    let total:Int?
    static func resolve(_ versions:[Session],profiles:[BrowserProfile])->[Self] {
        versions.compactMap {row in
            guard row.deleted != true,row.kind=="library",let alias=row.account,let product=row.appId,
                  let site=LibrarySite(rawValue:row.platform),
                  let account=AccountRoute.existing(in:profiles,site:site,alias:alias),
                  let candidate=account.library.first(where:{$0.id==product}),
                  let earned=candidate.earned else {return nil}
            return Self(id:row.id,platform:row.platform,alias:alias,earned:earned,total:candidate.total)
        }
    }
}

private struct AccountProgressList:View {
    @Environment(\.playlogLayout) private var layout
    let versions:[Session]
    let manualCount:Int
    @State private var values:[SavedProgress]?
    @State private var failed=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if failed {
                Text("账号进度暂不可读，手动记录仍可查看。").foregroundStyle(.secondary)
            } else if let values {
                if values.isEmpty && manualCount==0 {Text("账号未提供进度，也没有手动记录。").foregroundStyle(.secondary)}
                ForEach(values) {item in
                    VStack(alignment:.leading,spacing:9) {
                        Label(item.platform+" · "+item.alias,systemImage:"trophy.fill").font(PlayLogUI.itemTitle)
                        let unit=item.platform=="PSN" ? "奖杯" : "成就"
                        let total=item.total.map{String($0)} ?? "—"
                        LabeledContent(unit,value:"\(item.earned) / "+total).monospacedDigit()
                        if let maximum=item.total,maximum>0 {
                            ProgressView(value:Double(item.earned),total:Double(maximum)).tint(.orange)
                        }
                    }.modifier(PlayLogCard(inset:14))
                }
                if !values.isEmpty {Text("来自本机保存的账号预览。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
            } else {GameLoadingLine("读取账号进度")}
            if manualCount>0 {Text("手动记录的成就").font(PlayLogUI.sectionTitle)}
        }.task(id:versions) {
            guard !versions.isEmpty else {values=[];return}
            let input=versions
            failed=false;values=nil
            do {
                let progress=try await Task.detached(priority:.userInitiated) {
                    let ledger=AccountLedger(scope:"local")
                    do {return SavedProgress.resolve(input,profiles:try ledger.read().accounts)}
                    catch let error as CocoaError where error.code == .fileReadNoSuchFile {return [SavedProgress]()}
                }.value
                if !Task.isCancelled {values=progress}
            } catch {if !Task.isCancelled {failed=true}}
        }
    }
}

private struct GameProfile: View {
    @Environment(\.playlogLayout) private var layout
    @Environment(\.playlogPalette) private var palette
    @EnvironmentObject private var personal: PlayerJournalModel
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    let game: ShelfGame
    let base: URL?
    let key: String
    let record: (Session) -> Void
    let open: (Session) -> Void
    var allEntries:[Session] = []
    @State private var tab = "概览"
    @State private var catalogueID:Int?
    @State private var linkedVersions=[Session]()
    @State private var achievementPlayer:BrowserProfile?
    @State private var catalogueIndex=CatalogueVersionIndex([])
    private var related:[Session] {linkedVersions.isEmpty ? game.versions:linkedVersions}
    private var detailMetrics:[(String,String)] {
        var values=[(hours(game.total),"记录时长")]
        if let minutes=game.platformMinutes {values.append((hours(minutes*60),game.knownPlatformMinutes.count>1 ? "平台最长":"平台累计"))}
        values.append((hours(game.recent),"记录近两周"));values.append((String(game.sessions.count),"场次"))
        return values
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:PlayLogUI.standard) {
                Artwork(game:game,portrait:false,fallback:(game.versions+game.sessions).compactMap{personal.metadata[PersonalIdentity($0)]?.cover}.compactMap{URL(string:$0)}.first,hero:true)
                    .modifier(PlayLogDetailArtwork(title:game.title,subtitle:game.platforms))
                PlayLogDetailMetrics(values:detailMetrics)
                Picker("分类",selection:$tab) {
                    ForEach(["概览","成就","踪迹"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
                if tab == "概览" {
                    let identities=Dictionary((game.versions+game.sessions).map{(PersonalIdentity($0),$0)},uniquingKeysWith:{first,_ in first})
                    ForEach(identities.values.sorted{$0.platform == $1.platform ? $0.id<$1.id : $0.platform<$1.platform},id:\.id) {row in
                        let profile=personal.profile(PersonalIdentity(row))
                        if base == nil || (archive != nil && proof != nil) {
                            NavigationLink("周目与目标 · "+row.platform) {
                                RunJournal(scope:archive ?? "local",row:row)
                            }
                        }
                        NavigationLink {
                            PersonalProfileEditor(row:row,profile:profile)
                        } label: {
                            LabeledContent("个人档案 · "+row.platform,value:profile.status+(profile.favorite ? " · 已收藏":""))
                        }
                    }
                    if let row=(game.versions+game.sessions).first(where:{!($0.appId ?? "").isEmpty && $0.platform != "Steam"}) {
                        NavigationLink {
                            ScrollView {GameMetadataCard(row:row).padding(PlayLogUI.pageMargin)}
                                .modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏详细资料"))
                        } label:{Label("游戏详细资料",systemImage:"info.circle")}
                    }
                    if let id=catalogueID {
                        NavigationLink {
                            SteamDetail(seed:StoreItem(id:id,name:game.title),entries:allEntries,base:base,key:key,
                                catalogPlatform:game.versions.first?.platform ?? "Steam",catalogVersions:game.versions)
                        } label:{
                            HStack {PlatformMark(site:.steam,size:20);Text("游戏资料 · DLC、截图与评测");Spacer();Image(systemName:"chevron.right").font(PlayLogUI.secondaryFont)}
                        }.buttonStyle(.plain)
                    }
                    NavigationLink {
                        GamePlatformVersions(title:game.title,versions:related,catalogueID:catalogueID,allEntries:allEntries,base:base,key:key,index:catalogueIndex)
                    } label:{
                        Label("平台与账号版本",systemImage:"square.stack")
                    }
                    if let row = game.sessions.first {
                        LabeledContent("最近本地记录",value:Date(timeIntervalSince1970:Double(row.end)).formatted())
                        WeeklySummary(rows:game.sessions,message:"近七天").modifier(PlayLogCard(hero:true))
                    }

                } else {
                    let steam = game.versions.filter { row in
                        row.platform == "Steam" && (row.account ?? "").range(of:"^[0-9]{17}$",options:.regularExpression) != nil && UInt32(row.appId ?? "") != nil
                    }
                    if tab == "成就",let catalogueID {
                        NavigationLink {
                            let source=base.map{SteamStore.Gateway(base:$0,key:key,archive:archive,proof:proof)}
                            let product=achievementPlayer?.library.first{$0.appId==String(catalogueID)}
                            SteamPublicAchievementsPage(appID:catalogueID,gateway:source,title:game.title,account:achievementPlayer,
                                                        version:steam.count==1 ? steam.first:nil,duration:game.fullTime.map{shelfHours($0)},
                                                        earned:product?.earned,total:product?.total)
                        } label:{Label("全部成就",systemImage:"trophy")}
                            .accessibilityIdentifier("library.public.achievements")
                    }
                    if tab == "成就",base==nil {
                        AccountProgressList(versions:game.versions,manualCount:game.medals.count)
                    }
                    if tab == "成就",let base,!steam.isEmpty {
                        SteamAchievements(base:base,key:key,versions:steam)
                        if !game.medals.isEmpty { Text("手动记录的成就").font(PlayLogUI.sectionTitle) }
                    }
                    let items = tab == "成就" ? game.medals : game.sessions
                    if items.isEmpty && !(tab == "成就" && (base == nil || !steam.isEmpty)) { Text(tab == "成就" ? "尚未记录成就" : "还没有游玩记录").foregroundStyle(.secondary) }
                    ForEach(items) { row in
                        Button { open(row) } label: {
                            HStack {
                                Image(systemName:tab == "成就" ? "trophy.fill" : "clock").foregroundStyle(tab == "成就" ? Color.orange : Color.teal)
                                VStack(alignment:.leading) {
                                    Text(tab == "成就" ? row.achievement ?? "" : duration([row])).bold()
                                    Text(row.platform+" · "+row.date.formatted()).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏详情"))
         .task(id:game.id) {
             let scope=base==nil ? "local":archive ?? "unverified"
             let accounts=await Task.detached(priority:.utility) {
                 (try? AccountLedger(scope:scope).read().accounts) ?? []
             }.value
             guard !Task.isCancelled else {return}
             achievementPlayer=nil
             let index=CatalogueVersionIndex(accounts)
             catalogueIndex=index
             let ids=Set((game.versions+game.sessions).compactMap{index.steamID($0)})
             guard ids.count==1,let id=ids.first else {catalogueID=nil;linkedVersions=[];return}
             catalogueID=id
             let owners=game.versions.filter{$0.platform=="Steam" && $0.appId==String(id)}
             if owners.count==1,let owner=owners.first?.account {
                 achievementPlayer=accounts.first{$0.site == .steam && $0.alias==owner}
             }
             linkedVersions=allEntries.filter{$0.deleted != true && $0.kind=="library" && index.steamID($0)==id}
         }
         .toolbar {
            ToolbarItem(placement:.primaryAction) {
                if game.versions.count > 1 {
                    Menu("记录游玩") {
                        ForEach(game.versions) { row in Button(row.platform+" · "+(row.account ?? "")) { record(row) } }
                    }
                } else if let row = game.versions.first ?? game.sessions.first {
                    Button("记录游玩") { record(row) }
                }
            }
         }
    }
}


private struct GamePlatformVersions:View {
    let title:String
    let versions:[Session]
    let catalogueID:Int?
    let allEntries:[Session]
    let base:URL?
    let key:String
    let index:CatalogueVersionIndex
    @State private var selection=""
    private var platforms:[String] {
        let owned=Set(versions.map(\.platform))
        return (catalogueID==nil ? owned:owned.union(["Steam"])).sorted()
    }
    var body:some View {
        let active=platforms.contains(selection) ? selection : platforms.first ?? ""
        let own=versions.filter{$0.platform==active}
        List {
            Picker("平台",selection:Binding(get:{active},set:{selection=$0})) {
                ForEach(platforms,id:\.self){Text($0).tag($0)}
            }.pickerStyle(.menu)
            Section("本账号数据") {
                if own.isEmpty {Text("未在该平台入库，不显示拥有状态或累计时长。").foregroundStyle(.secondary)}
                ForEach(own) { row in
                    NavigationLink {
                        List {
                            LabeledContent("账号",value:row.account ?? "未标记")
                            LabeledContent("商品标识",value:row.appId ?? "未提供")
                            SteamPlatformActivityCard(row:row,observation:nil)
                            if let url=index.epicURL(row) {
                                Link(destination:url) {HStack {PlatformMark(site:.epic,size:20);Text("Epic 商店");Spacer();Image(systemName:"arrow.up.right.square")}}
                            }
                            if row.start>0 && row.start==row.end {LabeledContent("入库日期",value:row.date.formatted(date:.abbreviated,time:.shortened))}
                        }.modifier(PlayLogPageChrome(title:row.platform+" · "+(row.account ?? "")))
                    } label:{
                        LabeledContent(row.account ?? "未标记",value:row.minutes.map{hours($0*60)} ?? "未提供")
                    }
                }
            }
            if let id=catalogueID {
                Section("公共游戏资料") {
                    NavigationLink {
                        SteamDetail(seed:StoreItem(id:id,name:title),entries:allEntries.filter{$0.platform==active},base:base,key:key,catalogPlatform:active,catalogVersions:own)
                    } label:{Label("查看 Steam 资料",systemImage:"book")}
                    Text("匹配只共享公共资料；各平台拥有状态、时长与成就独立。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                }
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"平台与账号版本"))
    }
}

// Shared geometry for the library and the account's personal shelf.
struct ShelfCategories: View {
    @Binding var selection:String
    let site:LibrarySite?
    static let labels=["心愿单","拥有游戏","完美通关","我的评分"]
    var body:some View {
        Picker("我的游戏",selection:$selection) {
            ForEach(Self.labels,id:\.self) { title in Text(title).tag(title) }
        }.pickerStyle(.segmented).controlSize(.small)
    }
}

struct DashboardSwitch:View {
    @Binding var second:Bool
    let labels:[String]
    var icons:[String]=[]
    let name:String
    @Namespace private var slide
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    var body:some View {
        HStack(spacing:0) {
            ForEach(0..<2,id:\.self) { i in
                let selected=second == (i==1)
                Button {
                    withAnimation(reduced ? nil:.spring(duration:0.32,bounce:0.16)) {second = i==1}
                } label:{
                    Group {
                        if icons.indices.contains(i) { Image(systemName:icons[i]).font(PlayLogUI.itemTitle) }
                        else {Text(labels[i]).font(.caption.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil:1).minimumScaleFactor(0.74)}
                    }
                    .opacity(selected ? 1:0.62)
                    .frame(maxWidth:.infinity,minHeight:30)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius:name=="home.period" ? 22:PlayLogUI.segmentRadius).fill(.primary.opacity(0.17))
                                .matchedGeometryEffect(id:"thumb",in:slide)
                        }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(labels[i])
                    .accessibilityIdentifier(name+"."+String(i))
                    .accessibilityAddTraits(selected ? .isSelected:[])
            }
        }.padding(4).frame(height:PlayLogUI.compactHeight)
         .background {
             if name=="home.period" {Color.clear.glassEffect(.regular.interactive(),in:.capsule)}
             else {RoundedRectangle(cornerRadius:PlayLogUI.controlRadius).fill(.primary.opacity(0.10))}
         }.frame(minHeight:44)
    }
}

private struct PinGameAction:View {
    let player:UUID
    let game:String
    @Binding var pins:Data
    var body:some View {
        let map=(try? JSONDecoder().decode([UUID:[String]].self,from:pins)) ?? [:]
        let current=map[player] ?? []
        let pinned=current.contains(game)
        Button(pinned ? "取消置顶":"置顶到战绩卡",systemImage:"pin") {
            var updated=map
            var ids=current.filter{$0 != game}
            if !pinned {ids.insert(game,at:0)}
            updated[player]=Array(ids.prefix(3))
            if let data=try? JSONEncoder().encode(updated) {pins=data}
        }
    }
}

private struct PlayerHighlights:View {
    let player:BrowserProfile
    let context:GameContext
    @Binding var pins:Data
    @AppStorage("playlog.epic.showUncovered") private var includeMissing=true
    @AppStorage("playlog.cards.large") private var large=false
    @Environment(\.dynamicTypeSize) private var type
    @State private var featured:[Candidate]=[]
    private func row(_ game:Candidate)->Session {
        Session(id:"account-view-"+player.id.uuidString+"-"+game.id,title:game.title,platform:player.site.rawValue,
                device:"",start:0,end:0,rev:0,account:player.alias,cover:game.cover,kind:"library",appId:game.id,minutes:game.minutes)
    }
    private func link<LabelView:View>(_ game:Candidate,@ViewBuilder label:()->LabelView)->some View {
        let entry=row(game)
        return PlayLogRootLink(coverZoom:true) {
            HomeGameDetail(row:entry,context:context)
        } label: {label()}.buttonStyle(.plain).contextMenu {
            PinGameAction(player:player.id,game:game.id,pins:$pins)
        }
    }
    private func card(_ game:Candidate)->some View {
        let progress=game.earned.map{String($0)} ?? shelfHours(game.minutes)
        return VStack(alignment:.leading,spacing:3) {
            Text(game.displayTitle).font(.caption.bold()).lineLimit(1)
            if large || type.isAccessibilitySize {
                Text(progress).font(.title3.bold().monospacedDigit())
                Text(game.earned == nil ? "游玩时长":(player.site == .psn ? "奖杯":"已解锁成就")).font(PlayLogUI.noteFont).opacity(0.85)
            } else {
                Label(progress,systemImage:game.earned == nil ? "clock":"trophy.fill")
                    .font(.caption2.monospacedDigit()).opacity(0.9)
                    .accessibilityLabel((game.earned == nil ? "游玩时长":"已解锁成就")+progress)
            }
        }.padding(7).frame(maxWidth:.infinity,minHeight:large ? 132:56,alignment:.bottomLeading)
        .foregroundStyle(.white).background {
            if game.cover.isEmpty && game.artworkSteamID(player.site,source:game.cover)==nil {
                Rectangle().fill(player.site.ink.gradient)
            } else {
                game.artwork(player.site,.wide,resolution:.thumbnail,placeholderTitle:false)
            }
            LinearGradient(colors:[.black.opacity(0.06),.black.opacity(0.78)],startPoint:.top,endPoint:.bottom)
        }.clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
    }
    private struct Request:Equatable {
        let games:[Candidate]
        let pinned:[String]
        let hideMissing:Bool
        func leaders()->[Candidate] {
            let eligible=games.filter{AccountLibraryOverview.included($0) && (!hideMissing || $0.hasEpicCover)}
            var result=pinned.prefix(3).compactMap{ id in eligible.first{$0.id==id} }
            if result.count<3 {
                let remaining=eligible.filter{!pinned.contains($0.id) && (($0.minutes ?? 0)>0 || ($0.earned ?? 0)>0)}
                result.append(contentsOf:AccountLibraryQuery.ordered(remaining,by:"总时长").prefix(3-result.count))
            }
            return result
        }
    }
    var body:some View {
        let map=(try? JSONDecoder().decode([UUID:[String]].self,from:pins)) ?? [:]
        let request=Request(games:player.library,pinned:map[player.id] ?? [],hideMissing:player.site == .epic && !includeMissing)
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:type.isAccessibilitySize || large ? 1:3),spacing:5) {
            ForEach(featured) {game in link(game){card(game)}}
        }.task(id:request) {
            let next=await Task.detached(priority:.userInitiated){request.leaders()}.value
            guard !Task.isCancelled else {return}
            featured=next
        }
    }
}
