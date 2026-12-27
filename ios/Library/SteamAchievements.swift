import SwiftUI

struct SteamAchievement: Decodable, Identifiable {
    let id, name, description, icon: String
    let unlocked: Bool
    let unlockTime: Int?
    let rarity: Double?
}

enum AchievementRate:String, CaseIterable, Identifiable {
    case all="全部解锁率", one="≤ 1%", five="≤ 5%", ten="≤ 10%", unavailable="未提供"
    var id:String {rawValue}
    func includes(_ rate:Double?) -> Bool {
        guard let rate else {return self == .all || self == .unavailable}
        guard (0...100).contains(rate) else {return false}
        switch self {
        case .all:return true
        case .one:return rate<=1
        case .five:return rate<=5
        case .ten:return rate<=10
        case .unavailable:return false
        }
    }
    func matches(_ rate:Double?,name:String,description:String,term:String) -> Bool {
        includes(rate) && (term.isEmpty || name.localizedCaseInsensitiveContains(term) ||
                           description.localizedCaseInsensitiveContains(term))
    }
}

private struct AchievementRatePicker:View {
    @Binding var selection:AchievementRate
    var body:some View {
        Picker("全球解锁率",selection:$selection) {
            ForEach(AchievementRate.allCases) { value in Text(value.rawValue).tag(value) }
        }
    }
}

enum SteamAchievementQuery {
    enum Order: String, CaseIterable, Identifiable {
        case recent = "最近解锁", rare = "稀有度", common = "解锁率最高", name = "名称"
        var id: String { rawValue }
    }
    static func select(_ entries: [SteamAchievement], mode: String, query: String, order: Order, rate:AchievementRate = .all) -> [SteamAchievement] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { row in
            (mode == "全部" || (row.unlocked == (mode == "已解锁"))) &&
            rate.matches(row.rarity,name:row.name,description:row.description,term:term)
        }.sorted { a, b in
            switch order {
            case .recent:
                if a.unlocked != b.unlocked { return a.unlocked }
                let x = a.unlocked ? max(0, a.unlockTime ?? 0) : 0
                let y = b.unlocked ? max(0, b.unlockTime ?? 0) : 0
                if x != y { return x > y }
            case .rare:
                let x = a.rarity ?? Double.infinity
                let y = b.rarity ?? Double.infinity
                if x != y { return x < y }
            case .common:
                let x = a.rarity ?? -1
                let y = b.rarity ?? -1
                if x != y {return x > y}
            case .name: break
            }
            let name = a.name.localizedStandardCompare(b.name)
            return name == .orderedSame ? a.id < b.id : name == .orderedAscending
        }
    }
}

struct AchievementSnapshot: Decodable {
    let entries: [SteamAchievement]
    let updated: Int
    let stale: Bool
    var valid:Bool {
        let limit=Int(Date.now.timeIntervalSince1970)+300
        return (0...limit).contains(updated) && entries.count<=100_000 && Set(entries.map(\.id)).count==entries.count &&
        entries.allSatisfy { row in
            !row.id.isEmpty && AchievementRate.all.includes(row.rarity) &&
            (row.unlockTime.map { $0==0 || (row.unlocked && (1...limit).contains($0)) } ?? true)
        }
    }
}

extension AchievementSnapshot {
    static func fetch(base:URL,key:String,archive:String?,proof:Archive.Proof?,account:String,number:UInt32) async throws -> Self {
        guard account.range(of:"^[0-9]{17}$",options:.regularExpression) != nil,number>0 else {throw SyncProblem.rejected}
        var httpRequest = URLRequest(url:base.appending(path:"steam/\(account)/achievements/\(number)"),timeoutInterval:48)
        httpRequest.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        try Archive.protectVerified(&httpRequest,archive,proof)
        let (data,response) = try await URLSession.shared.data(for:httpRequest)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
        let next=try JSONDecoder().decode(AchievementSnapshot.self,from:data)
        guard next.valid else{throw SyncProblem.rejected}
        return next
    }
}

struct AchievementBands:View {
    let rates:[Double]
    var body:some View {
        HStack(spacing:8) {
            band("稀有",count:rates.filter{$0<=10}.count,range:"≤ 10%",color:.orange)
            band("普通",count:rates.filter{$0>10}.count,range:"> 10%",color:.blue)
        }
    }
    private func band(_ name:String,count:Int,range:String,color:Color)->some View {
        VStack(alignment:.leading,spacing:5) {
            Label(name,systemImage:"trophy.fill").font(.caption.bold())
            HStack(alignment:.firstTextBaseline) {
                Text(String(count)).font(.title3.bold())
                Text(range).font(.caption2).foregroundStyle(.secondary)
            }
            ProgressView(value:Double(count),total:Double(max(1,rates.count))).tint(color)
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(color.opacity(0.13),in:.rect(cornerRadius:14))
    }
}

struct SteamAchievements: View {
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    let base: URL
    let key: String
    let versions: [Session]
    @EnvironmentObject private var personal:PlayerJournalModel
    @State private var rate:AchievementRate = .all
    @State private var chosen = ""
    @State private var mode = "全部"
    @State private var query = ""
    @State private var order: SteamAchievementQuery.Order = .recent
    @State private var visibleLimit = 50
    @State private var snapshot: AchievementSnapshot?
    @State private var failure = ""
    @State private var loading = false
    @State private var request:ScopedRequest?
    @State private var snapshotScope:[String]?

    private var version: Session? { versions.first { $0.id == chosen } ?? versions.first }
    private var scope:[String] {
        [base.absoluteString,key,archive ?? "",version?.id ?? "",version?.account ?? "",version?.appId ?? ""]
    }
    private var visibleSnapshot:AchievementSnapshot? {snapshotScope==scope ? snapshot:nil}


    @ViewBuilder private func challenge(_ row:SteamAchievement) -> some View {
        if let version,!row.unlocked,personal.cacheReadable,personal.hasProfileSnapshot {
            let profile=personal.profile(PersonalIdentity(version))
            if let proposal=profile.suggestingChallenge(row.name) {
                NavigationLink {
                    PersonalProfileEditor(row:version,profile:profile,proposed:proposal)
                } label:{
                    Label("设为个人挑战",systemImage:"flag").font(.caption.weight(.medium))
                        .frame(minHeight:PlayLogUI.touchTarget)
                }.accessibilityLabel("将「"+row.name+"」设为个人挑战")
            }
        }
    }

    @MainActor private func load() async {
        let current=ScopedRequest(scope:scope)
        request=current
        if snapshotScope != scope {snapshot=nil;snapshotScope=scope}
        guard let version, let account = version.account, let app = version.appId,
              account.range(of:"^[0-9]{17}$",options:.regularExpression) != nil,
              let number = UInt32(app),number > 0 else {
            loading=false;failure="此版本尚未关联可读取的 Steam 玩家 ID。";return
        }
        loading = true
        failure = ""
        defer { if request == current { loading = false } }
        do {
            let next=try await AchievementSnapshot.fetch(base:base,key:key,archive:archive,proof:proof,account:account,number:number)
            guard current.accepts(request,scope:scope),!Task.isCancelled else { return }
            snapshot=next
            visibleLimit=50
        } catch {
            guard current.accepts(request,scope:scope),!Task.isCancelled else { return }
            failure = "成就暂不可读取。请检查 Steam 游戏详情隐私，或稍后重试。"
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if versions.count > 1 {
                Picker("Steam 账号",selection:$chosen) {
                    ForEach(versions) { row in Text("Steam · "+String((row.account ?? "").suffix(6))).tag(row.id) }
                }
            }
            HStack {
                Text("Steam 成就").font(.headline)
                Spacer()
                Button { Task { await load() } } label: { Image(systemName:"arrow.clockwise") }
                    .accessibilityLabel("刷新 Steam 成就").disabled(loading)
            }
            if let snapshot=visibleSnapshot {
                let count = snapshot.entries.count
                let unlocked = snapshot.entries.filter(\.unlocked).count
                HStack(alignment:.firstTextBaseline) {
                    Text("\(unlocked)/\(count)").font(.title2.bold()).monospacedDigit()
                    Spacer()
                    if count > 0 { Text((Double(unlocked)/Double(count)).formatted(.percent.precision(.fractionLength(1)))).font(.headline).foregroundStyle(.teal) }
                }
                if count > 0 { ProgressView(value:Double(unlocked)/Double(count)).tint(.teal) }
                let rates=snapshot.entries.compactMap(\.rarity)
                if !rates.isEmpty {AchievementBands(rates:rates)}
                Text((snapshot.stale || !failure.isEmpty ? "上次成功 · " : "同步于 ")+Date(timeIntervalSince1970:Double(snapshot.updated)).formatted(date:.abbreviated,time:.shortened))
                    .font(.caption).foregroundStyle(.secondary)
                Picker("成就筛选",selection:$mode) {
                    ForEach(["全部","已解锁","未解锁"],id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
                HStack(spacing: PlayLogUI.small) {
                    TextField("搜索成就名称或说明", text: $query).textFieldStyle(.roundedBorder)
                    Menu {
                        AchievementRatePicker(selection:$rate)
                        Picker("排序", selection: $order) {
                            ForEach(SteamAchievementQuery.Order.allCases) { value in
                                Text(value.rawValue).tag(value)
                            }
                        }
                    } label: {
                        Image(systemName:"line.3.horizontal.decrease.circle")
                            .frame(width:PlayLogUI.touchTarget,height:PlayLogUI.touchTarget)
                    }.accessibilityLabel("排序与全球解锁率").accessibilityValue(order.rawValue+" · "+rate.rawValue)
                }
                let items = SteamAchievementQuery.select(snapshot.entries, mode: mode, query: query, order: order,rate:rate)
                HStack {
                    Text("\(items.count) 项 · "+order.rawValue+(rate == .all ? "" : " · "+rate.rawValue))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if rate != .all || !query.isEmpty || mode != "全部" {
                        Button("清除筛选"){mode="全部";rate = .all;query=""}.font(.caption)
                    }
                }
                if items.isEmpty { Text(count==0 ? "此游戏暂无可读取的成就":"暂无匹配成就").foregroundStyle(.secondary) }
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(items.prefix(visibleLimit)) { row in
                        HStack(alignment:.top,spacing:12) {
                            PublicArtwork(url:row.icon.hasPrefix("https://") ? URL(string:row.icon) : nil,resolution:.thumbnail) {
                                Image(systemName:row.unlocked ? "trophy.fill" : "lock.fill")
                                    .foregroundStyle(row.unlocked ? Color.orange : Color.secondary)
                            }.frame(width:48,height:48)
                                .background(Color.secondary.opacity(0.12),in:.rect(cornerRadius:8))
                                .clipShape(.rect(cornerRadius:8))
                            VStack(alignment:.leading,spacing:4) {
                                Text(row.name).font(.subheadline.bold())
                                if !row.description.isEmpty { Text(row.description).font(.caption).foregroundStyle(.secondary) }
                                if row.unlocked,let time=row.unlockTime,time>0 {
                                    Text(Date(timeIntervalSince1970:Double(time)),style:.date).font(.caption2).foregroundStyle(.secondary)
                                } else {
                                    Text(row.unlocked ? "解锁时间未提供":"未解锁").font(.caption2).foregroundStyle(.secondary)
                                }
                                challenge(row)
                            }
                            Spacer()
                            if let rare = row.rarity {
                                VStack(alignment:.trailing,spacing:4) {
                                    Text(String(format:"%.1f%%",rare)).font(.caption.bold()).monospacedDigit()
                                    Text("全球解锁率").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Divider()
                    }
                }
                if items.count > visibleLimit {
                    Button {
                        visibleLimit += 50
                    } label: {
                        Label("显示更多 · \(min(50, items.count - visibleLimit)) 项", systemImage: "chevron.down")
                            .frame(maxWidth: .infinity, minHeight: PlayLogUI.touchTarget)
                    }.buttonStyle(.bordered)
                }
            }
            if loading { ProgressView().frame(maxWidth:.infinity) }
            if !failure.isEmpty && snapshotScope==scope { Text(failure).font(.caption).foregroundStyle(.secondary) }
        }.onChange(of: mode) { _,_ in visibleLimit=50 }
         .onChange(of: query) { _,_ in visibleLimit=50 }
         .onChange(of: rate) { _,_ in visibleLimit=50 }
         .onChange(of: order) { _,_ in visibleLimit=50 }
         .task(id:scope) {
            if let version,chosen != version.id {chosen=version.id}
            if snapshotScope != scope {snapshot=nil;mode="全部";query="";rate = .all;order = .recent;visibleLimit=50;failure=""}
            await load()
        }
    }
}

/// Read-only product achievement catalogue, without access to an account.
/// No private progress, fabricated unlock dates or default "locked" state.
struct SteamPublicAchievementsPage:View {
    let appID:Int
    var initial:[StoreSearch.PublicAchievement]=[]
    var gateway:SteamStore.Gateway?=nil
    @State private var rows:[StoreSearch.PublicAchievement]=[]
    @State private var loadedApp:Int?
    @State private var query=""
    @State private var rate:AchievementRate = .all
    private var visible:[StoreSearch.PublicAchievement] {
        guard loadedApp==appID else {return []}
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return rows.filter {rate.matches($0.percent,name:$0.name,description:$0.description,term:term)}
    }
    @State private var loading=false
    @State private var failed=false
    @State private var ticket=UUID()
    private func schema(_ source:SteamStore.Gateway) async throws -> [StoreSearch.PublicAchievement] {
        let response=try await source.read("store/achievements",["id":String(appID)])
        guard response["id"] as? Int==appID,let items=response["entries"] as? [SteamStore.Object],
              !items.isEmpty,items.count<=5000 else {throw SteamStore.Failure.invalid}
        return items.enumerated().compactMap { index,item in
            guard let name=item["name"] as? String,!name.isEmpty else {return nil}
            let rate=(item["percent"] as? Double).flatMap{(0...100).contains($0) ? $0:nil}
            let icon=StoreArticle.asset(item["icon"] as? String ?? "").flatMap{
                $0.path.contains("/apps/\(appID)/") ? $0.absoluteString:nil
            }
            return StoreSearch.PublicAchievement(id:index,name:name,description:item["description"] as? String ?? "",
                                                 icon:icon,percent:rate)
        }
    }
    @MainActor private func load() async {
        let active=UUID()
        ticket=active;loading=true;failed=false
        if loadedApp != appID {rows=initial;loadedApp=appID;query="";rate = .all}
        defer {if ticket==active {loading=false}}
        do {
            if let gateway,let result=try? await schema(gateway),!result.isEmpty {
                guard !Task.isCancelled,ticket==active else {return}
                rows=result
                return
            }
            try Task.checkCancellation()
            let result=try await StoreSearch.publicAchievements(appID)
            guard !Task.isCancelled,ticket==active else {return}
            rows=result
        }catch{
            guard !Task.isCancelled,ticket==active else {return}
            failed=true
        }
    }
    var body:some View {
        let matches=visible
        List {
            Section {
                if loadedApp==appID && !rows.isEmpty {
                    let rates=rows.compactMap(\.percent)
                    if !rates.isEmpty {AchievementBands(rates:rates)}
                    if rows.first?.apiOnly==true {Text("Steam 全球解锁率 · 仅提供成就标识").font(.caption).foregroundStyle(.secondary)}
                    AchievementRatePicker(selection:$rate)
                    LabeledContent("符合条件",value:"\(matches.count) / \(rows.count) 项")
                    if !query.isEmpty || rate != .all {
                        Button("清除筛选"){query="";rate = .all}
                    }
                }
                if loading {ProgressView("读取 Steam 成就目录")}
                if failed || rows.first?.apiOnly==true {
                    if !rows.isEmpty && failed {
                        Text(rows==initial ? "仅显示 Steam 商店提供的部分成就":"暂时无法刷新，已保留上次读取的成就").font(.caption)
                    }
                    Button("重新加载完整目录"){Task{await load()}}
                    if let url=URL(string:"https://steamcommunity.com/stats/\(appID)/achievements/") {
                        NavigationLink("Steam 官方成就页面") { DetailBrowser(title:"Steam 成就",url:url) }
                    }
                }
            } header:{Text("Steam 公共成就")} footer:{Text("全球解锁率不代表个人完成情况。")}
            if matches.isEmpty && !loading && (!failed || !rows.isEmpty) {
                ContentUnavailableView(rows.isEmpty ? "暂无可读取的成就":"暂无匹配成就",systemImage:"trophy")
            }
            ForEach(matches) {row in
                HStack(alignment:.top,spacing:PlayLogUI.small) {
                    PublicArtwork(url:row.icon.flatMap{URL(string:$0)},resolution:.thumbnail) {
                        Image(systemName:"trophy").foregroundStyle(.secondary)
                    }.frame(width:48,height:48).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                    VStack(alignment:.leading,spacing:PlayLogUI.tiny) {
                        Text(row.name).font(.subheadline.bold())
                        if !row.description.isEmpty {Text(row.description).font(.caption).foregroundStyle(.secondary)}
                        if let percent=row.percent {
                            Text(String(format:"全球解锁率 %.1f%%",percent)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            ProgressView(value:percent,total:100).tint(percent<=10 ? Color.orange : Color.blue)
                        }
                    }
                }.padding(.vertical,PlayLogUI.tiny)
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"游戏成就"))
         .searchable(text:$query,prompt:"搜索成就名称或说明")
         .task(id:appID){await load()}.refreshable{await load()}
         .onDisappear{ticket=UUID();loading=false}
    }
}
