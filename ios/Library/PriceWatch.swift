import SwiftUI
import Charts

struct PricePoint: Codable, Identifiable {
    let stamp: Int
    let currency: String
    let amount: Int
    let label: String
    var id: Int { stamp }
    var date: Date { Date(timeIntervalSince1970:Double(stamp)) }
}
struct PriceLow: Codable {
    let amount: Int
    let label: String
    var samples: Int?
}
struct WatchedGame: Codable, Identifiable {
    let appid: Int
    let region: String
    var name: String
    var image: String
    let added: Int
    var checked: Int = 0
    var failed: Int = 0
    var comingSoon: Bool?
    var release: String?
    var releaseChecked: Int?
    var price: PricePoint?
    var lowest: PriceLow?
    var history: [PricePoint]?
    var id: String { "\(appid):\(region)" }
}
struct PriceAlert: Codable, Identifiable {
    let id, appid: Int
    let region, name: String
    let stamp: Int
    let currency: String
    let old, new: Int
    let label: String
    var seen: Bool
}
struct ReleaseAlert: Codable, Identifiable {
    let id, appid: Int
    let region, name: String
    let stamp: Int
    let release: String
    var seen: Bool
}
struct AlertPage: Codable {
    var unread: Int; var entries: [PriceAlert]
    var releaseUnread: Int?; var releases: [ReleaseAlert]?
    var totalUnread: Int { unread + (releaseUnread ?? 0) }
}

private enum LocalPriceBook {
    struct Book: Codable {
        var games = [WatchedGame]()
        var alerts = [PriceAlert]()
        var releases: [ReleaseAlert]?
        var retryAfter:Int?
        var next = 1
    }
    static let url = URL.applicationSupportDirectory.appending(path:"price-watch-local.json")
    static func read() throws -> Book {
        do { return try JSONDecoder().decode(Book.self,from:Data(contentsOf:url)) }
        catch let failure as NSError where failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError { return Book() }
    }
    static func write(_ book:Book) throws {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(book).write(to:url,options:[.atomic,.completeFileProtection])
    }
    // Only observe successful regional store detail reads; never treat a missing quote as zero.
    static func observe(_ game: StoreItem, region: String, in book: inout Book) {
        guard let index = book.games.firstIndex(where:{ $0.appid == game.id && $0.region == region }) else { return }
        var row = book.games[index]
        let stamp = Int(Date.now.timeIntervalSince1970)
        let previous = row.price
        row.checked = stamp
        row.name = game.name
        row.image = game.header
        if let coming = game.comingSoon {
            let date = game.metadata.first { $0.0 == "发行日期" }?.1 ?? ""
            if row.comingSoon == true && !coming && !(book.releases ?? []).contains(where: { $0.appid == row.appid && $0.region == row.region }) {
                var releases = book.releases ?? []
                releases.insert(ReleaseAlert(id:book.next,appid:row.appid,region:row.region,name:row.name,stamp:stamp,release:date,seen:false),at:0)
                book.next += 1
                book.releases = releases
            }
            row.comingSoon = coming
            row.release = date
            row.releaseChecked = stamp
        }
        guard let amount = game.amount,let currency = game.currency, let label = game.price,amount >= 0 else {
            row.failed = 1
            book.games[index] = row
            return
        }
        row.failed = 0
        let point = PricePoint(stamp:max(stamp,(previous?.stamp ?? 0)+1),currency:currency,amount:amount,label:label)
        var history = row.history ?? []
        if previous?.currency != currency || previous?.amount != amount || (previous?.stamp ?? 0)/86400 != stamp/86400 {
            history.append(point)
            if let previous,previous.currency == currency,amount < previous.amount {
                book.alerts.insert(PriceAlert(id:book.next,appid:row.appid,region:row.region,name:row.name,stamp:stamp,currency:currency,old:previous.amount,new:amount,label:label,seen:false),at:0)
                book.next += 1
                book.alerts = Array(book.alerts.prefix(100))
            }
        }
        let knownLow = history.filter { $0.currency == currency }.min { $0.amount < $1.amount }
        if let low = row.lowest,previous?.currency == currency,low.amount <= (knownLow?.amount ?? amount) {
            row.lowest = low
        } else if let low = knownLow { row.lowest = PriceLow(amount:low.amount,label:low.label) }
        else { row.lowest = PriceLow(amount:amount,label:label) }
        row.price = history.last ?? point
        row.history = Array(history.suffix(1000))
        book.games[index] = row
    }
}

struct PriceWatchClient {
    let archive: String?
    let proof: Archive.Proof?
    let base: URL?
    let key: String
    @MainActor private func request<T: Decodable>(_ path:String,_ params:[URLQueryItem] = [],body:[String:Any]? = nil) async throws -> T {
        guard let base,base.scheme == "https",!key.isEmpty else { throw SyncProblem.rejected }
        let target = base.appending(path:path)
        var req = URLRequest(url:params.isEmpty ? target : target.appending(queryItems:params),timeoutInterval:30)
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        try Archive.protectVerified(&req,archive,proof)
        let (data,response) = try await URLSession.shared.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
        return try JSONDecoder().decode(T.self,from:data)
    }
    @MainActor func item(_ game:StoreItem,_ region:String,record:Bool) async throws -> WatchedGame? {
        if base != nil {
            let value:WatchedGame? = try await request("watch/item",[URLQueryItem(name:"id",value:String(game.id)),URLQueryItem(name:"region",value:region)])
            if let value, (value.appid != game.id || value.region != region) {throw SyncProblem.rejected}
            return value
        }
        var book = try LocalPriceBook.read()
        if record && book.games.contains(where:{ $0.appid == game.id && $0.region == region }) {
            LocalPriceBook.observe(game,region:region,in:&book)
            try LocalPriceBook.write(book)
        }
        return book.games.first { $0.appid == game.id && $0.region == region }
    }
    @MainActor func add(_ game:StoreItem,_ region:String,confirmed:Bool) async throws -> WatchedGame {
        if base != nil {
            let value:WatchedGame=try await request("watch/add",body:["id":game.id,"region":region])
            guard value.appid==game.id,value.region==region else {throw SyncProblem.rejected}
            return value
        }
        let detail:StoreItem
        if confirmed { detail = game } else { detail = try await SteamStore.details(game.id,region:region) }
        try Task.checkCancellation()
        guard detail.id==game.id else {throw SyncProblem.rejected}
        var book = try LocalPriceBook.read()
        if let row = book.games.first(where:{ $0.appid == game.id && $0.region == region }) { return row }
        guard book.games.count < 200 else { throw SyncProblem.rejected }
        book.games.insert(WatchedGame(appid:detail.id,region:region,name:detail.name,image:detail.header,added:Int(Date.now.timeIntervalSince1970)),at:0)
        LocalPriceBook.observe(detail,region:region,in:&book)
        try LocalPriceBook.write(book)
        return book.games[0]
    }
    @MainActor func remove(_ game:StoreItem,_ region:String) async throws {
        if base != nil {
            let _: [String:String] = try await request("watch/remove",body:["id":game.id,"region":region])
        } else {
            var book = try LocalPriceBook.read()
            book.games.removeAll { $0.appid == game.id && $0.region == region }
            book.alerts.removeAll { $0.appid == game.id && $0.region == region }
            book.releases?.removeAll { $0.appid == game.id && $0.region == region }
            try LocalPriceBook.write(book)
        }
    }
    @MainActor func list(refresh:Bool) async throws -> [WatchedGame] {
        if base != nil { return try await request("watch/list") }
        if refresh {
            let now = Int(Date.now.timeIntervalSince1970)
            let snapshot = try LocalPriceBook.read()
            if (snapshot.retryAfter ?? 0)>now {return snapshot.games}
            let due = snapshot.games.filter { $0.checked < now-4*3600 }.sorted { $0.checked < $1.checked }
            for row in due.prefix(8) {
                if Task.isCancelled { break }
                do {
                    let item = try await SteamStore.details(row.appid,region:row.region)
                    try Task.checkCancellation()
                    guard item.id==row.appid else {throw SyncProblem.rejected}
                    var book = try LocalPriceBook.read()
                    LocalPriceBook.observe(item,region:row.region,in:&book)
                    try LocalPriceBook.write(book)
                } catch is CancellationError {throw CancellationError()}
                catch {
                    try Task.checkCancellation()
                    var book=try LocalPriceBook.read()
                    if let network=error as? URLError,network.code == .cancelled {throw CancellationError()}
                    if error is URLError || (error as? SteamStore.Failure) == .throttled {
                        book.retryAfter=now+(error is URLError ? 60:900)
                        try LocalPriceBook.write(book)
                        break
                    }
                    // Skip only this missing/delisted product, keeping its last good quote.
                    if let i=book.games.firstIndex(where:{$0.id==row.id && $0.added==row.added && $0.checked==row.checked}) {
                        book.games[i].failed=1
                        book.games[i].checked=now
                        try LocalPriceBook.write(book)
                    }
                }
            }
        }
        return try LocalPriceBook.read().games
    }
    @MainActor func alerts() async throws -> AlertPage {
        if base != nil { return try await request("watch/alerts") }
        let book = try LocalPriceBook.read()
        let rows = book.alerts, releases = book.releases ?? []
        return AlertPage(unread:rows.filter {!$0.seen}.count,entries:rows,releaseUnread:releases.filter {!$0.seen}.count,releases:releases)
    }
    @MainActor func seen(_ through:Int) async throws {
        if base != nil {
            let _: [String:String] = try await request("watch/seen",body:["through":through])
        } else {
            var book = try LocalPriceBook.read()
            for i in book.alerts.indices where book.alerts[i].id <= through { book.alerts[i].seen = true }
            try LocalPriceBook.write(book)
        }
    }
    @MainActor func seenRelease(_ through:Int) async throws {
        if base != nil {
            let _: [String:String] = try await request("watch/release-seen",body:["through":through])
        } else {
            var book = try LocalPriceBook.read()
            var rows = book.releases ?? []
            for i in rows.indices where rows[i].id <= through { rows[i].seen = true }
            book.releases = rows
            try LocalPriceBook.write(book)
        }
    }
}

struct PriceWatchPanel: View {
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    let game: StoreItem
    let region: String
    let base: URL?
    let key: String
    let confirmed: Bool
    let onRead:([String],WatchedGame?)->Void
    @State private var row: WatchedGame?
    @State private var activeScope:[String]?
    @State private var request:ScopedRequest?
    @State private var busy = false
    @State private var loaded = false
    @State private var failure = ""
    @State private var removing = false
    @State private var removalScope:[String]?
    private var client: PriceWatchClient { PriceWatchClient(archive:archive,proof:proof,base:base,key:key) }
    private var scope:[String] {StoreRequestScope.game(game.id,region:region,base:base,key:key,archive:archive)}
    private var quoteScope:[String] {scope+[String(confirmed),String(game.amount ?? -1),game.currency ?? "",game.price ?? ""]}
    private var visibleRow:WatchedGame? {activeScope==scope ? row:nil}
    private var visibleLoaded:Bool {activeScope==scope && loaded}
    private var visibleBusy:Bool {activeScope==scope && busy}
    private var visibleFailure:String {activeScope==scope ? failure:""}

    @MainActor private func load() async {
        let target=scope
        if activeScope != target {
            request=nil;row=nil;busy=false;loaded=false;failure=""
            removing=false;removalScope=nil;activeScope=target
        }
        guard !busy else { return }
        let current=ScopedRequest(scope:quoteScope)
        request=current;loaded=false;failure=""
        do {
            let value = try await client.item(game,region,record:confirmed)
            guard !Task.isCancelled,current.accepts(request,scope:quoteScope),activeScope==target else {return}
            row=value;loaded=true;onRead(scope,value)
        } catch {
            if !Task.isCancelled,current.accepts(request,scope:quoteScope),activeScope==target {
                failure="暂时无法读取收藏状态"
            }
        }
    }
    @MainActor private func change(expected:[String],remove:Bool) async {
        guard expected==scope,activeScope==scope,loaded,!busy,(row != nil)==remove else {return}
        let current=ScopedRequest(scope:expected)
        request=current;busy=true;loaded=false;failure=""
        defer {if request==current {busy=false}}
        do {
            let value:WatchedGame?
            if remove {try await client.remove(game,region);value=nil}
            else {value=try await client.add(game,region,confirmed:confirmed)}
            guard current.accepts(request,scope:scope),activeScope==expected else {return}
            if Task.isCancelled {failure="无法确认收藏操作结果，请重新读取。";return}
            row=value;loaded=true;onRead(scope,value)
        } catch {
            if current.accepts(request,scope:scope),activeScope==expected {
                loaded=false;failure="无法确认收藏操作结果，请重新读取。"
            }
        }
    }
    var body:some View {
        Button {
            let target=scope
            if !visibleFailure.isEmpty {Task {await load()}}
            else if visibleRow != nil {removalScope=target;removing=true}
            else {Task {await change(expected:target,remove:false)}}
        } label:{
            Group {
                if !visibleFailure.isEmpty {Image(systemName:"arrow.clockwise")}
                else if !visibleLoaded || visibleBusy {ProgressView().controlSize(.small)}
                else {Image(systemName:visibleRow==nil ? "bookmark":"bookmark.fill")}
            }.font(PlayLogUI.itemTitle).frame(width:44,height:44)
        }.buttonStyle(.plain).foregroundStyle(visibleRow==nil ? Color.primary:accent)
         .disabled(visibleBusy || (!visibleLoaded && visibleFailure.isEmpty))
         .accessibilityLabel(!visibleFailure.isEmpty ? "重新读取收藏状态" : (visibleRow==nil ? "收藏并追踪价格":"已收藏，取消追踪"))
         .task(id:quoteScope) {await load()}
         .onChange(of:scope) {_,_ in removing=false;removalScope=nil}
         .confirmationDialog("取消收藏并清除该地区的追踪记录？",isPresented:$removing,titleVisibility:.visible) {
            Button("取消追踪",role:.destructive) {
                guard let target=removalScope,target==scope else {return}
                removalScope=nil
                Task {await change(expected:target,remove:true)}
            }
            Button("取消",role:.cancel) {removalScope=nil}
         }
    }
}

struct PriceWatchShelf: View {
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    let base: URL?
    let key: String
    let entries: [Session]
    @State private var mode = "提醒"
    @State private var regionFilter = ""
    @AppStorage("discovery.regions") private var savedRegions = DiscoveryPreferences.defaults
    @AppStorage("steamRegion") private var currentRegion = "cn"
    private var watchRegions: [String] {
        let active = DiscoveryPreferences.regions(savedRegions, current: currentRegion)
        var recorded = Set(visibleGames.map(\.region))
        recorded.formUnion(visibleAlerts.entries.map(\.region))
        recorded.formUnion((visibleAlerts.releases ?? []).map(\.region))
        if !regionFilter.isEmpty { recorded.insert(regionFilter) }
        return active + recorded.subtracting(active).sorted()
    }
    @State private var games = [WatchedGame]()
    @State private var alerts = AlertPage(unread:0,entries:[])
    @State private var loading = false
    @State private var failure = ""
    @State private var loadedScope:ActivityScope?
    @State private var loadTicket=UUID()
    @State private var marking=false
    private var scope:ActivityScope {ActivityScope(base:base,key:key,archive:archive)}
    private var client: PriceWatchClient { PriceWatchClient(archive:archive,proof:proof,base:base,key:key) }
    private var visibleGames:[WatchedGame] {loadedScope==scope ? games:[]}
    private var visibleAlerts:AlertPage {loadedScope==scope ? alerts:AlertPage(unread:0,entries:[])}
    @MainActor private func load(refresh:Bool = false) async {
        let target=scope,source=client,ticket=UUID()
        if loadedScope != target {
            games=[];alerts=AlertPage(unread:0,entries:[]);loadedScope=target;marking=false
        } else if loading || marking {return}
        loadTicket=ticket;loading=true;failure=""
        defer {if loadTicket==ticket {loading=false}}
        do {
            let nextGames=try await source.list(refresh:refresh)
            let nextAlerts=try await source.alerts()
            guard !Task.isCancelled,scope==target,loadTicket==ticket else{return}
            games=nextGames;alerts=nextAlerts
        } catch {if !Task.isCancelled,scope==target,loadTicket==ticket {failure="暂时无法更新订阅与提醒"}}
    }
    @MainActor private func markSeen() async {
        guard loadedScope==scope,!loading,!marking else{return}
        let target=scope,source=client,pending=alerts
        marking=true;defer{if scope==target{marking=false}}
        do {
            if pending.unread>0 {try await source.seen(pending.entries.map(\.id).max() ?? 0)}
            guard !Task.isCancelled,scope==target else{return}
            if (pending.releaseUnread ?? 0)>0 {try await source.seenRelease((pending.releases ?? []).map(\.id).max() ?? 0)}
            let next=try await source.alerts()
            guard !Task.isCancelled,scope==target else{return}
            alerts=next
        } catch {if !Task.isCancelled,scope==target {failure="无法更新已读状态"}}
    }
    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    DiscoveryTabs(titles: ["订阅","提醒"], selection: $mode, unread: visibleAlerts.totalUnread) {
                        withAnimation { proxy.scrollTo("watch.top", anchor: .top) }
                    }
                    Menu {
                        Picker("商店地区", selection: $regionFilter) {
                            Text("不限地区").tag("")
                            ForEach(watchRegions, id: \.self) { code in
                                Text(SteamStore.regions[code] ?? code).tag(code)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                            Text(SteamStore.regions[regionFilter] ?? "不限地区")
                            Image(systemName: "chevron.down").font(PlayLogUI.noteFont)
                        }.font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 42)
                            .background(Color.accentColor.opacity(0.1), in:RoundedRectangle(cornerRadius:6))
                    }.accessibilityIdentifier("wishlist.region")
                }.padding(.horizontal)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:14) {
                        Color.clear.frame(height: 1).id("watch.top")
                        if loading { ProgressView().frame(maxWidth:.infinity) }
                        if !failure.isEmpty { Button(failure+" · 重试") { Task { await load() } } }
                        if mode == "订阅" {
                            let subscriptions=visibleGames.filter {regionFilter.isEmpty || $0.region==regionFilter}
                            if subscriptions.isEmpty && !loading {
                                GameStateView("暂无订阅",systemImage:"bell")
                            }
                            ForEach(subscriptions) { row in
                                NavigationLink {
                                    SteamDetail(seed:StoreItem(id:row.appid,name:row.name,image:row.image),entries:entries,base:base,key:key,shopRegion:row.region)
                                } label:{
                                    HStack {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(row.name).font(PlayLogUI.itemTitle).lineLimit(2)
                                            Text((SteamStore.regions[row.region] ?? row.region)+(row.failed != 0 ? " · 报价未更新":"")).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Label(row.comingSoon == true ? "发行":"降价",systemImage:"bell.badge").font(PlayLogUI.secondaryFont).fixedSize()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        } else {
                            if visibleAlerts.totalUnread > 0 { Button("全部地区标为已读") { Task { await markSeen() } }.font(PlayLogUI.bodyFont).disabled(loading || marking) }
                            if visibleAlerts.entries.filter({regionFilter.isEmpty || $0.region==regionFilter}).isEmpty && (visibleAlerts.releases ?? []).filter({regionFilter.isEmpty || $0.region==regionFilter}).isEmpty && !loading { GameStateView("此地区暂无追踪提醒",systemImage:"bell",description:Text("收藏的游戏发行或出现同币种降价时，将在此提醒。")).frame(maxWidth: .infinity, minHeight: 300) }
                            ForEach((visibleAlerts.releases ?? []).filter{regionFilter.isEmpty || $0.region==regionFilter}) { alert in
                                NavigationLink {
                                    SteamDetail(seed:StoreItem(id:alert.appid,name:alert.name),entries:entries,base:base,key:key,shopRegion:alert.region)
                                } label: {
                                    VStack(alignment:.leading,spacing:6) {
                                        HStack { Text(alert.name).bold(); Spacer(); if !alert.seen { Circle().fill(.teal).frame(width:8,height:8) } }
                                        Label("已发行",systemImage:"calendar.badge.checkmark").foregroundStyle(.teal)
                                        Text((SteamStore.regions[alert.region] ?? alert.region)+" · "+Date(timeIntervalSince1970:Double(alert.stamp)).formatted(date:.abbreviated,time:.shortened)).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.plain)
                                Divider()
                            }
                            ForEach(visibleAlerts.entries.filter{regionFilter.isEmpty || $0.region==regionFilter}) { alert in
                                NavigationLink {
                                    SteamDetail(seed:StoreItem(id:alert.appid,name:alert.name),entries:entries,base:base,key:key,shopRegion:alert.region)
                                } label: {
                                    VStack(alignment:.leading,spacing:6) {
                                        HStack {
                                            Text(alert.name).bold()
                                            Spacer()
                                            if !alert.seen { Circle().fill(.teal).frame(width:8,height:8) }
                                        }
                                        Text(SteamStore.money(alert.old,alert.currency)+" → "+alert.label).foregroundStyle(.teal).font(PlayLogUI.itemTitle)
                                        Text((SteamStore.regions[alert.region] ?? alert.region)+" · "+Date(timeIntervalSince1970:Double(alert.stamp)).formatted(date:.abbreviated,time:.shortened)).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }.padding(.horizontal)
                }.refreshable { await load(refresh:true) }
                    .onChange(of: regionFilter) { _, _ in proxy.scrollTo("watch.top", anchor: .top) }
            }
        }.modifier(PlayLogPageChrome(title:"降价与发行提醒"))
         .task(id:scope) { await load(refresh:true) }
    }
}

enum DiscoveryLows {
    @MainActor static func read(context: GameContext, proof: Archive.Proof?, region: String) async throws -> [Int:PricePoint] {
        let client = PriceWatchClient(archive: context.archive, proof: proof, base: context.base, key: context.key)
        var points = [Int:PricePoint]()
        for row in try await client.list(refresh: false) where row.region == region {
            guard let current = row.price else { continue }
            let history = (row.history ?? []).filter { $0.currency == current.currency }
            guard max(history.count, row.lowest?.samples ?? 0) > 1 else { continue }
            if let prior = row.lowest {
                points[row.appid] = PricePoint(stamp: current.stamp, currency: current.currency, amount: prior.amount, label: prior.label)
            } else { points[row.appid] = history.min(by: { $0.amount < $1.amount }) }
        }
        return points
    }
}

struct DetailPriceHistory:View {
    @State private var selectedDate:Date?
    @Environment(\.playlogAccent) private var accent
    let game:StoreItem
    let row:WatchedGame?
    var body:some View {
        let currency=game.currency ?? row?.price?.currency
        let points=(row?.history ?? []).filter{$0.currency==currency}.sorted{$0.stamp<$1.stamp}
        let low=currency==row?.price?.currency ? row?.lowest?.label:nil
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("近期价格").font(PlayLogUI.sectionTitle)
                Spacer()
                if let current=game.amount,let currency=game.currency,let row,row.price?.currency==currency,
                   let mark=StoreSearch.lowMark(amount:current,low:row.lowest?.amount,
                       samples:points.filter{$0.stamp < row.checked}.map(\.amount)) {
                    Text(mark).font(.caption.bold()).foregroundStyle(.green)
                }
            }
            HStack {
                value(game.price ?? row?.price?.label ?? "—",game.price==nil ? "上次报价":"当前价格")
                Spacer()
                value(low ?? "—","追踪最低价")
            }
            if !points.isEmpty {
                let samples=Array(points.suffix(90))
                Chart(samples) { point in
                    LineMark(x:.value("日期",point.date),y:.value("价格",Double(point.amount)/100))
                        .interpolationMethod(.stepEnd).foregroundStyle(accent)
                    PointMark(x:.value("日期",point.date),y:.value("价格",Double(point.amount)/100))
                        .foregroundStyle(accent).symbolSize(14)
                }.chartXSelection(value:$selectedDate)
                 .chartYAxis {AxisMarks(position:.leading)}.frame(height:130)
                if let date=selectedDate,let point=samples.min(by:{abs($0.date.timeIntervalSince(date))<abs($1.date.timeIntervalSince(date))}) {
                    LabeledContent(point.date.formatted(date:.abbreviated,time:.shortened),value:point.label)
                        .font(.subheadline.bold().monospacedDigit()).foregroundStyle(accent)
                }
                if let first=samples.first,let last=samples.last {
                    let days=Calendar.current.dateComponents([.day],from:first.date,to:last.date).day ?? 0
                    Text("\(samples.count) 次采样 · 跨度 \(days) 天").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                }
                ForEach(points.suffix(3).reversed()) {point in
                    HStack {
                        Text(point.date,format:.dateTime.year().month().day()).foregroundStyle(.secondary)
                        Spacer()
                        Text(point.label).monospacedDigit()
                    }.font(PlayLogUI.secondaryFont)
                }
            } else {
                Text("暂无该地区的历史报价").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            }
            if row?.comingSoon==true {Text(releaseCountdown(row?.release)).font(PlayLogUI.secondaryFont)}
        }.modifier(PlayLogCard())
    }
    private func value(_ text:String,_ label:String)->some View {
        VStack(alignment:.leading,spacing:3) {
            Text(text).font(.headline.monospacedDigit())
            Text(label).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }
    }
}


struct PriceComparison:View {
    let game:StoreItem
    let english:String
    let region:String
    let owned:Set<String>
    @State private var offers=[String:StoreSearch.Offer]()
    @State private var pending=false
    @State private var retry=0
    private var title:String {english.isEmpty ? game.name:english}
    private func row(_ site:LibrarySite,_ price:String?,_ code:String?)->some View {
        HStack(spacing:8) {
            PlatformMark(site:site,size:18)
            Text(site.rawValue).font(PlayLogUI.itemTitle)
            if owned.contains(site.rawValue) {Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("已拥有")}
            Spacer(minLength:2)
            if let price {
                Text(price).font(.subheadline.bold().monospacedDigit())
                if let code {Text(code).font(PlayLogUI.noteFont).foregroundStyle(.secondary)}
            } else if pending && site != .steam {ProgressView().controlSize(.small)}
            else {Text("暂无报价").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
        }.frame(minHeight:32)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("平台比价").font(PlayLogUI.sectionTitle)
                Spacer()
                Text(SteamStore.regions[region] ?? region.uppercased()).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                Button {retry+=1} label:{Image(systemName:"arrow.clockwise").frame(width:44,height:44)}
                    .disabled(pending).accessibilityLabel("刷新其他平台报价")
            }
            row(.steam,game.price,game.currency)
            row(.epic,offers["Epic"]?.label,offers["Epic"]?.currency)
            row(.gog,offers["GOG"]?.label,offers["GOG"]?.currency)
        }.modifier(PlayLogCard())
        .task(id:[String(game.id),title,region,String(retry)]) {
            offers=[:];pending=true
            let name=title,area=region
            await withTaskGroup(of:(String,StoreSearch.Offer?).self) { group in
                for epic in [false,true] {
                    group.addTask {
                        let value=try? await StoreSearch.compare(name,region:area,epic:epic)
                        return (epic ? "Epic":"GOG",value)
                    }
                }
                for await (site,result) in group where !Task.isCancelled {offers[site]=result}
            }
            if !Task.isCancelled {pending=false}
        }
    }
}
