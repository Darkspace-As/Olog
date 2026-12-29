import SwiftUI

struct SteamAchievement: Decodable, Identifiable {
    let id, name, description, icon: String
    let unlocked: Bool
    let unlockTime: Int?
    let rarity: Double?
    var hidden:Bool?=nil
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
            (mode == "全部" || (row.unlocked == (mode == "已解锁" || mode == "已完成"))) &&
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
            band("稀有",count:rates.filter{$0<10}.count,range:"< 10%",color:.orange)
            band("普通",count:rates.filter{$0>=10}.count,range:"≥ 10%",color:.blue)
        }
    }
    private func band(_ name:String,count:Int,range:String,color:Color)->some View {
        VStack(alignment:.leading,spacing:5) {
            Label(name,systemImage:"trophy.fill").font(.caption.bold())
            HStack(alignment:.firstTextBaseline) {
                Text(String(count)).font(.title3.bold())
                Text(range).font(PlayLogUI.noteFont).foregroundStyle(.secondary)
            }
            ProgressView(value:Double(count),total:Double(max(1,rates.count))).tint(color)
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(color.opacity(0.13),in:.rect(cornerRadius:8))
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
                Text("Steam 成就").font(PlayLogUI.sectionTitle)
                Spacer()
                Button { Task { await load() } } label: { Image(systemName:"arrow.clockwise") }
                    .accessibilityLabel("刷新 Steam 成就").disabled(loading)
            }
            if let snapshot=visibleSnapshot {
                let count = snapshot.entries.count
                let unlocked = snapshot.entries.filter(\.unlocked).count
                HStack(alignment:.firstTextBaseline) {
                    Text("\(unlocked)/\(count)").font(PlayLogUI.pageTitle).monospacedDigit()
                    Spacer()
                    if count > 0 { Text((Double(unlocked)/Double(count)).formatted(.percent.precision(.fractionLength(1)))).font(PlayLogUI.sectionTitle).foregroundStyle(.teal) }
                }
                if count > 0 { ProgressView(value:Double(unlocked)/Double(count)).tint(.teal) }
                let rates=snapshot.entries.compactMap(\.rarity)
                if !rates.isEmpty {AchievementBands(rates:rates)}
                Text((snapshot.stale || !failure.isEmpty ? "上次成功 · " : "同步于 ")+Date(timeIntervalSince1970:Double(snapshot.updated)).formatted(date:.abbreviated,time:.shortened))
                    .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                Picker("成就筛选",selection:$mode) {
                    ForEach(["全部","已完成","未完成"],id:\.self) { Text($0).tag($0) }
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
                        .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Spacer()
                    if rate != .all || !query.isEmpty || mode != "全部" {
                        Button("清除筛选"){mode="全部";rate = .all;query=""}.font(PlayLogUI.secondaryFont)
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
                                .clipShape(.rect(cornerRadius:8)).saturation(row.unlocked ? 1:0).opacity(row.unlocked ? 1:0.5)
                            VStack(alignment:.leading,spacing:4) {
                                Text(row.name).font(PlayLogUI.itemTitle)
                                if !row.description.isEmpty { Text(row.description).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
                                HStack {
                                    Text(row.unlocked ? "已完成":"未完成")
                                    if row.unlocked,let time=row.unlockTime,time>0 {
                                        Text(Date(timeIntervalSince1970:Double(time)),style:.date)
                                    }
                                }.font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                                challenge(row)
                            }
                            Spacer()
                            if let rare = row.rarity {
                                VStack(alignment:.trailing,spacing:4) {
                                    Text(String(format:"%.1f%%",rare)).font(.caption.bold()).monospacedDigit()
                                    Text("全球解锁率").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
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
            if !failure.isEmpty && snapshotScope==scope { Text(failure).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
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

typealias AchievementItem = StoreSearch.PublicAchievement

/// Join by an unambiguous achievement identifier or localized name. A
/// catalogue is allowed to add a picture or rarity, never a completion.
enum AchievementCatalogue {
    static func grade(_ rate:Double?) -> Int? {
        guard let rate,(0...100).contains(rate) else {return nil}
        return rate<1 ? 0 : rate<10 ? 1 : rate<20 ? 2 : rate<50 ? 3 : 4
    }
    struct Tile:Identifiable {
        let id:Int
        let x,y,span:Int
    }
    // Reserve the largest square for the rarest confirmed unlock. A public
    // wall keeps the same rhythm in monochrome, without inventing progress.
    static func mosaic(_ rows:[AchievementItem],columns:Int)->[Tile] {
        guard columns>0,!rows.isEmpty else {return []}
        let sorted=rows.indices.sorted { a,b in
            if (rows[a].unlocked==true) != (rows[b].unlocked==true) {return rows[a].unlocked==true}
            let x=rows[a].percent ?? 101,y=rows[b].percent ?? 101
            return x==y ? a<b:x<y
        }
        let count=rows.count<4 ? 0:max(1,rows.count/7)
        let highlights=Array(sorted.prefix(count))
        let accentIDs=Set(highlights)
        var small=rows.indices.filter{!accentIDs.contains($0)}.makeIterator()
        var featured=highlights.makeIterator()
        var cells=Set<Int>(),cursor=0,tiles=[Tile]()
        // Place feature tiles first at suitable positions and use small ones
        // to fill the remaining holes. Tile ids always index the original rows.
        var next=featured.next()
        while tiles.count<rows.count {
            while cells.contains(cursor) {cursor+=1}
            let x=cursor%columns,y=cursor/columns
            let desired=(next==highlights.first && columns>=6 && rows.count>=12) ? 3:2
            var span=1
            if next != nil,columns>=2,tiles.isEmpty || tiles.count%5==0 || rows.count-tiles.count<=highlights.count {
                for width in stride(from:desired,through:2,by:-1) where x+width<=columns {
                    let block=(0..<width).flatMap{dy in (0..<width).map{dx in cursor+dy*columns+dx}}
                    if cells.isDisjoint(with:block) {
                        cells.formUnion(block);span=width;break
                    }
                }
            }
            if span==1,let i=small.next() {tiles.append(Tile(id:i,x:x,y:y,span:1))}
            else if let i=next {tiles.append(Tile(id:i,x:x,y:y,span:span));next=featured.next()}
            else {break}
            cursor+=1
        }
        return tiles
    }
    static func dated(_ items:[AchievementItem])->[AchievementItem] {
        items.filter{$0.unlocked==true && ($0.stamp ?? 0)>0}.sorted {
            if $0.stamp==$1.stamp {return $0.id<$1.id}
            return ($0.stamp ?? 0)>($1.stamp ?? 0)
        }
    }

    static func owner(_ account:BrowserProfile?,appID:Int)->String? {
        guard let account,account.site == .steam,let raw=account.externalID,
              account.library.contains(where:{$0.appId==String(appID)}) else {return nil}
        return LibrarySite.steam.publicPlayer(raw)
    }
    static func personal(_ snapshot:AchievementSnapshot,appID:Int)->[AchievementItem] {
        snapshot.entries.enumerated().map { index,row in
            var item=AchievementItem(id:index,name:row.name,description:row.description,
                icon:StoreSearch.achievementIcon(row.icon,appID:appID)?.absoluteString,percent:row.rarity)
            item.apiName=row.id
            item.unlocked=row.unlocked
            item.stamp=row.unlocked ? row.unlockTime.flatMap{$0>0 ? $0:nil}:nil
            item.hidden=row.hidden==true || StoreSearch.hiddenAchievementName(row.name)
            return item
        }
    }
    static func combined(_ catalogue:[AchievementItem],personal:[AchievementItem])->[AchievementItem] {
        guard !personal.isEmpty else {return catalogue}
        if personal.count>=catalogue.count {return StoreSearch.enriched(personal,from:catalogue)}
        // Keep the full catalogue. Only explicit matches carry a personal
        // state, even if different endpoints use different languages.
        func key(_ row:AchievementItem)->String? {
            let code=row.apiName ?? (row.apiOnly ? row.name:"")
            return code.isEmpty ? nil:code.lowercased()
        }
        func image(_ row:AchievementItem)->String? {
            guard let icon=row.icon,let path=URL(string:icon)?.path,path.contains("/apps/") else {return nil}
            return path.components(separatedBy:"/apps/").last
        }
        let personalIcons=Dictionary(grouping:personal,by:image)
        let icons=Dictionary(grouping:catalogue,by:image)
        let keyed=Dictionary(grouping:personal,by:key)
        let codes=Dictionary(grouping:catalogue,by:key)
        let personalNames=Dictionary(grouping:personal,by:{$0.name.lowercased()})
        let names=Dictionary(grouping:catalogue,by:{$0.name.lowercased()})
        return StoreSearch.enriched(catalogue,from:personal).map { item in
            let name=item.name.lowercased()
            let entry:AchievementItem
            if let code=key(item),codes[code]?.count==1,let candidates=keyed[code],candidates.count==1,let match=candidates.first {
                entry=match
            } else if !item.hidden,names[name]?.count==1,let matches=personalNames[name],matches.count==1,let match=matches.first,
                      key(item)==nil || key(match)==nil || key(item)==key(match) {
                entry=match
            } else if let icon=image(item),icons[icon]?.count==1,let matches=personalIcons[icon],matches.count==1,
                      let match=matches.first,key(item)==nil || key(match)==nil || key(item)==key(match) {
                entry=match
            } else {return item}
            var result=item
            result.unlocked=entry.unlocked
            result.stamp=entry.stamp
            result.dateText=entry.dateText;result.sortTime=entry.sortTime
            return result
        }
    }
    static func select(_ entries:[AchievementItem],mode:String,query:String,order:SteamAchievementQuery.Order,
                       rate:AchievementRate,showHidden:Bool)->[AchievementItem] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return entries.filter { row in
            (showHidden || !row.hidden || row.unlocked==true) &&
            (mode=="全部" || (mode=="已完成" ? row.unlocked==true:row.unlocked==false)) &&
            rate.matches(row.percent,name:row.name,description:row.description,term:term)
        }.sorted { a,b in
            switch order {
            case .recent:
                if (a.unlocked==true) != (b.unlocked==true) {return a.unlocked==true}
                let first=a.chronology, second=b.chronology
                if first != second {return first>second}
                return a.id<b.id
            case .rare,.common:
                if let x=a.percent,let y=b.percent {
                    if x != y {return order == .rare ? x<y:x>y}
                } else if a.percent != b.percent {return a.percent != nil}
            case .name:break
            }
            let comparison=a.name.localizedStandardCompare(b.name)
            return comparison == .orderedSame ? a.id<b.id:comparison == .orderedAscending
        }
    }
    static func schema(_ source:SteamStore.Gateway,appID:Int) async throws->[AchievementItem] {
        let response=try await source.read("store/achievements",["id":String(appID)])
        guard response["id"] as? Int==appID,let items=response["entries"] as? [SteamStore.Object],
              !items.isEmpty,items.count<=5000 else {throw SteamStore.Failure.invalid}
        return items.enumerated().compactMap { index,item in
            guard let name=item["name"] as? String,!name.isEmpty else {return nil}
            let rate=(item["percent"] as? Double).flatMap{(0...100).contains($0) ? $0:nil}
            let icon=StoreSearch.achievementIcon(item["icon"] as? String,appID:appID)
            var row=AchievementItem(id:index,name:name,description:item["description"] as? String ?? "",
                                    icon:icon?.absoluteString,percent:rate)
            row.hidden=(item["hidden"] as? Bool)==true || StoreSearch.hiddenAchievementName(name)
            row.apiName=item["apiName"] as? String ?? item["id"] as? String
            return row
        }
    }
    static func read(_ appID:Int,gateway:SteamStore.Gateway?,initial:[AchievementItem],refresh:Bool=false) async throws->[AchievementItem] {
        var data=[AchievementItem]()
        if let gateway {data=(try? await schema(gateway,appID:appID)) ?? []}
        try Task.checkCancellation()
        if data.isEmpty || data.contains(where:{$0.icon==nil}) {
            if let publicRows=try? await StoreSearch.publicAchievements(appID,refresh:refresh) {
                if data.isEmpty || (data.allSatisfy({$0.icon==nil}) && publicRows.contains(where:{$0.icon != nil}) && publicRows.count>=data.count) {
                    data=StoreSearch.enriched(publicRows,from:data)
                }
                else {data=StoreSearch.enriched(data,from:publicRows)}
            }
        }
        try Task.checkCancellation()
        guard !data.isEmpty else {throw SteamStore.Failure.invalid}
        let rows=StoreSearch.enriched(data,from:initial)
        if initial.count>=data.count,data.allSatisfy(\.apiOnly),initial.contains(where:{$0.icon != nil}) {
            return StoreSearch.enriched(initial,from:data)
        }
        return rows
    }
}

private func gradeName(_ rate:Double)->String {
    switch AchievementCatalogue.grade(rate) {
    case 0:return "极稀有"
    case 1:return "稀有"
    case 2:return "少见"
    case 3:return "普通"
    default:return "常见"
    }
}

private func awardTint(_ rate:Double?)->AnyShapeStyle {
    switch AchievementCatalogue.grade(rate) {
    case 0:return AnyShapeStyle(LinearGradient(colors:[.pink,.orange,.mint,.blue,.purple],startPoint:.topLeading,endPoint:.bottomTrailing))
    case 1:return AnyShapeStyle(Color.orange)
    case 2:return AnyShapeStyle(Color.purple)
    case 3:return AnyShapeStyle(Color.blue)
    default:return AnyShapeStyle(Color.secondary)
    }
}

private struct AchievementMosaic<Cell:View>:View {
    let rows:[AchievementItem]
    let columns:Int
    @ViewBuilder let cell:(AchievementItem,CGFloat)->Cell
    var body:some View {
        let tiles=AchievementCatalogue.mosaic(rows,columns:columns)
        let height=max(1,tiles.map{$0.y+$0.span}.max() ?? 1)
        GeometryReader { area in
            let step=area.size.width/CGFloat(columns)
            ZStack(alignment:.topLeading) {
                ForEach(tiles) { tile in
                    let item=rows[tile.id]
                    let side=max(1,step*CGFloat(tile.span)-5)
                    cell(item,side)
                        .overlay {
                            if item.unlocked==true,let rate=item.percent {
                                RoundedRectangle(cornerRadius:side*0.18)
                                    .strokeBorder(awardTint(rate),lineWidth:tile.span>=2 ? 2:1)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment:.bottomTrailing) {
                            if item.unlocked==true,let rate=item.percent,rate<10,tile.span>1,side>=56 {
                                Text(String(format:"%.1f%%",rate)).font(PlayLogUI.noteFont.bold().monospacedDigit())
                                    .foregroundStyle(.white).padding(.horizontal,5).padding(.vertical,2)
                                    .background(.black.opacity(0.78),in:.capsule)
                                    .overlay(Capsule().strokeBorder(awardTint(rate)))
                                    .padding(4).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .offset(x:step*CGFloat(tile.x),y:step*CGFloat(tile.y))
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.aspectRatio(CGFloat(columns)/CGFloat(height),contentMode:.fit)
    }
}

struct AchievementIcon:View {
    let row:AchievementItem
    let appID:Int
    var side:CGFloat=48
    static func sources(_ row:AchievementItem,appID:Int)->[URL] {
        guard let url=StoreSearch.achievementIcon(row.icon,appID:appID) else {return []}
        guard let suffix=url.path.components(separatedBy:"/apps/").last,
              !suffix.isEmpty,!suffix.contains("..") else {return [url]}
        let candidates=["https://shared.fastly.steamstatic.com/community_assets/images/apps/",
                        "https://cdn.fastly.steamstatic.com/steamcommunity/public/images/apps/",
                        "https://cdn.akamai.steamstatic.com/steamcommunity/public/images/apps/"]
        return [url]+candidates.compactMap{StoreSearch.achievementIcon($0+suffix,appID:appID)}.filter{$0 != url}
    }
    var body:some View {
        let urls=Self.sources(row,appID:appID)
        let source=urls.first,mirrors=Array(urls.dropFirst())
        PublicArtwork(url:source,alternatives:mirrors,resolution:.thumbnail) {
            Image(systemName:row.unlocked==false ? "lock.fill":"trophy.fill")
                .font(.system(size:side*0.42)).foregroundStyle(row.unlocked==true ? Color.orange:.secondary)
        }.frame(width:side,height:side)
         .background(Color.secondary.opacity(0.11))
         .clipShape(.rect(cornerRadius:side*0.18))
         .saturation(row.unlocked==true ? 1:0).opacity(row.unlocked==true ? 1:0.46)
         .accessibilityHidden(true)
    }
}

struct AchievementLine:View {
    let row:AchievementItem
    let appID:Int
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.playlogAccent) private var accent
    var body:some View {
        let axis=type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)):AnyLayout(HStackLayout(spacing:12))
        axis {
            AchievementIcon(row:row,appID:appID)
            VStack(alignment:.leading,spacing:4) {
                Text(row.displayName).font(PlayLogUI.itemTitle).foregroundStyle(row.unlocked==true ? Color.primary:.secondary)
                HStack(spacing:5) {
                    if let unlocked=row.unlocked {
                        Text(unlocked ? "已完成":"未完成").foregroundStyle(unlocked ? accent:.secondary)
                    }
                    if let time=row.stamp {
                        Text(Date(timeIntervalSince1970:Double(time)),format:.dateTime.year().month().day().hour().minute())
                    } else if let text=row.dateText {Text(text)}
                }.font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                if !row.description.isEmpty {
                    Text(row.description).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil:2)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if let rate=row.percent {
                VStack(alignment:.trailing,spacing:5) {
                    HStack(spacing:4) {
                        Image(systemName:"trophy.fill").foregroundStyle(awardTint(rate))
                        Text(String(format:"%.1f%%",rate)).monospacedDigit()
                    }.font(.caption.bold())
                    ProgressView(value:rate,total:100).tint(rate<10 ? Color.orange:accent)
                    Text(gradeName(rate)).font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }.frame(width:type.isAccessibilitySize ? 120:70)
                 .accessibilityElement(children:.combine).accessibilityLabel("全球解锁率")
                 .accessibilityValue(gradeName(rate)+"，"+String(format:"%.1f%%",rate))
            }
        }.padding(.vertical,4).contentShape(Rectangle())
    }
}

struct AchievementDetails:View {
    let row:AchievementItem
    let appID:Int
    let version:Session?
    @State private var expanded=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var personal:PlayerJournalModel
    var body:some View {
        ScrollView {
            VStack(spacing:16) {
                Button {
                    withAnimation(reduced ? nil:GameMotion.selection){expanded.toggle()}
                } label:{
                    let side:CGFloat=expanded ? 244:128
                    AchievementIcon(row:row,appID:appID,side:side)
                        .overlay {
                            if row.unlocked==true,let rate=row.percent,rate<10 {
                                RoundedRectangle(cornerRadius:side*0.18).strokeBorder(awardTint(rate),lineWidth:3)
                            }
                        }
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "缩小成就图标":"放大成就图标")
                if row.unlocked==true,let rate=row.percent,rate<10 {
                    Label(gradeName(rate),systemImage:"sparkles").font(PlayLogUI.itemTitle).foregroundStyle(awardTint(rate))
                }
                Text(row.displayName).font(PlayLogUI.pageTitle)
                if let unlocked=row.unlocked {Text(unlocked ? "已完成":"未完成").font(PlayLogUI.sectionTitle)}
                if let stamp=row.stamp {Text(Date(timeIntervalSince1970:Double(stamp)).formatted())}
                else if let text=row.dateText {Text(text)}
                if !row.description.isEmpty {Text(row.description)}
                if let rate=row.percent {Text(String(format:"全球解锁率 %.1f%%",rate)).font(.subheadline.monospacedDigit())}
                if let version,row.unlocked==false,personal.cacheReadable,personal.hasProfileSnapshot {
                    let profile=personal.profile(PersonalIdentity(version))
                    if let proposal=profile.suggestingChallenge(row.name) {
                        NavigationLink {PersonalProfileEditor(row:version,profile:profile,proposed:proposal)} label:{
                            Label("设为个人挑战",systemImage:"flag")
                        }.buttonStyle(.glass)
                    }
                }
            }.multilineTextAlignment(.center).frame(maxWidth:.infinity).padding()
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"成就详情"))
    }
}

private struct AchievementShare: UIViewControllerRepresentable {
    let images:[UIImage]
    func makeUIViewController(context:Context)->UIActivityViewController {
        UIActivityViewController(activityItems:images,applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context) {}
}

struct SteamPublicAchievementsPage:View {
    let appID:Int
    var initial=[AchievementItem]()
    var gateway:SteamStore.Gateway?=nil
    var title:String=""
    var account:BrowserProfile?=nil
    var version:Session?=nil
    var duration:String?=nil
    var earned:Int?=nil
    var total:Int?=nil
    var personalRows=[AchievementItem]()
    var startOnWall=false
    @State private var opened=false
    @State private var catalogue=[AchievementItem]()
    @State private var progress=[AchievementItem]()
    @State private var query=""
    @State private var mode="全部"
    @State private var wall=false
    @State private var timeline=false
    @State private var showHidden=true
    @State private var rate:AchievementRate = .all
    @State private var order:SteamAchievementQuery.Order = .recent
    @State private var loading=false
    @State private var failed=false
    @State private var retry=0
    @State private var ticket=UUID()
    @State private var showingOfficial=false
    @State private var shareImages=[UIImage]()
    @State private var preparing=false
    @State private var shareTask:Task<Void,Never>?
    @State private var progressScope=[String]()
    @State private var sharing=false
    @State private var shareFailed=false
    @Environment(\.playlogAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    private var official:URL {URL(string:"https://steamcommunity.com/stats/\(appID)/achievements/")!}
    private var playerPage:URL {
        if let owner {return URL(string:"https://steamcommunity.com/\(owner)/stats/\(appID)/?tab=achievements")!}
        return official
    }
    private var owner:String? {
        guard gateway==nil else {return nil}
        return AchievementCatalogue.owner(account,appID:appID)
    }
    private var identity:[String] {
        [String(appID),account?.id.uuidString ?? "",version?.id ?? "",version?.account ?? "",owner ?? "",
         gateway?.base.absoluteString ?? "",gateway?.archive ?? ""]
    }
    private var scope:[String] {identity+[String(retry)]}

    @MainActor private func load() async {
        let active=UUID()
        ticket=active;loading=true;failed=false
        if progressScope != identity {
            catalogue=[];progress=[];progressScope=identity;mode="全部"
        }
        defer {if ticket==active {loading=false}}
        let samples=catalogue.isEmpty ? initial:catalogue
        let force=retry>0
        async let artwork=try? await AchievementCatalogue.read(appID,gateway:gateway,initial:samples,refresh:force)
        var observed=[AchievementItem]()
        if let gateway,let version,version.platform=="Steam",version.appId==String(appID),
           let uid=version.account,let number=UInt32(exactly:appID),
           let latest=try? await AchievementSnapshot.fetch(base:gateway.base,key:gateway.key,archive:gateway.archive,
                                                           proof:gateway.proof,account:uid,number:number) {
            observed=AchievementCatalogue.personal(latest,appID:appID)
        } else if let owner,let account,let items=try? await account.personalAchievements(appID,owner:owner,earned:earned,total:total) {
            observed=items
        }
        let fresh=await artwork
        guard ticket==active,!Task.isCancelled else {return}
        if let fresh {catalogue=fresh}
        let current=progress.isEmpty ? personalRows:progress
        if !observed.isEmpty,observed.filter({$0.unlocked==true}).count>=current.filter({$0.unlocked==true}).count {
            progress=observed
        }

        failed=fresh==nil && observed.isEmpty
    }
    private func destination(_ row:AchievementItem)->some View {
        AchievementDetails(row:row,appID:appID,version:version)
    }
    private func heading(_ rows:[AchievementItem])->some View {
        let complete=rows.filter{$0.unlocked==true}
        let allKnown = !rows.isEmpty && rows.allSatisfy{$0.unlocked != nil} && (total==nil || total==rows.count)
        let count=allKnown ? complete.count:earned
        let number=total ?? rows.count
        let rare=rows.filter{($0.percent ?? 101)<10}
        let common=rows.filter{($0.percent ?? -1)>=10}
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                if wall,let account {
                    AccountBadge(profile:account,size:50,preferPlatform:true)
                } else if !title.isEmpty {
                    GameCover(title:title,source:"",steam:appID,resolution:.thumbnail)
                        .frame(width:88,height:48).clipShape(.rect(cornerRadius:8))
                }
                VStack(alignment:.leading,spacing:4) {
                    if wall,let account {Text(account.platformName).font(PlayLogUI.sectionTitle)}
                    Text(title.isEmpty ? "游戏成就":title).font(PlayLogUI.sectionTitle).lineLimit(2)
                    if !wall {
                        HStack(spacing:10) {
                            if !rare.isEmpty {band(rare,color:.orange,known:allKnown)}
                            if !common.isEmpty {band(common,color:.secondary,known:allKnown)}
                            Spacer(minLength:2)
                            Text(count.map{"\($0)/\(number)"} ?? "\(number) 项").font(.caption.bold().monospacedDigit())
                        }
                    }
                }
            }
            if wall {
                HStack(spacing:6) {
                    if let duration {stat(duration,"游玩时长")}
                    if let count,number>0 {
                        stat(String(format:"%.1f%%",Double(count)*100/Double(number)),"达成率")
                        stat("\(count)/\(number)","已点亮")
                    } else {stat("\(number)","成就总数")}
                }
                if let best=complete.filter({$0.percent != nil}).min(by:{($0.percent ?? 101)<($1.percent ?? 101)}),
                   let rate=best.percent {
                    HStack {
                        Image(systemName:"trophy.fill").foregroundStyle(.orange)
                        Text("已点亮「"+best.displayName+"」").lineLimit(2)
                        Spacer()
                        Text(String(format:"%.1f%%",rate)).bold()
                    }.font(PlayLogUI.bodyFont)
                }
            } else if let count,number>0 {
                ProgressView(value:Double(min(number,count)),total:Double(number)).tint(accent)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).modifier(PlayLogCard())
    }
    private func stat(_ text:String,_ label:String)->some View {
        VStack(spacing:4) {
            Text(text).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }
    private func band(_ items:[AchievementItem],color:Color,known:Bool)->some View {
        let prefix=known ? String(items.filter{$0.unlocked==true}.count)+"/":""
        return Label(prefix+String(items.count),systemImage:"trophy.fill").font(PlayLogUI.secondaryFont).foregroundStyle(color)
    }
    private var completionFilter:some View {
        Picker("解锁状态",selection:$mode) {
            Text("全部").tag("全部")
            Text("已解锁").tag("已完成")
            Text("未解锁").tag("未完成")
        }
    }
    private var filters:some View {
        Menu {
            completionFilter
            AchievementRatePicker(selection:$rate)
            Picker("排序",selection:$order) {
                ForEach(SteamAchievementQuery.Order.allCases) { option in Text(option.rawValue).tag(option) }
            }
            Button("清除筛选"){query="";mode="全部";rate = .all;order = .recent;showHidden=true}
        } label:{Image(systemName:"line.3.horizontal.decrease")}
         .accessibilityLabel("筛选成就").accessibilityIdentifier("achievement.filters")
    }
    private var controls:some View {
        VStack(spacing:8) {
            completionFilter.pickerStyle(.segmented).accessibilityIdentifier("achievement.completion")
            HStack {
                Button {
                    showHidden.toggle()
                } label:{Label("展示隐藏成就",systemImage:showHidden ? "eye":"eye.slash")}
                Spacer()
                Menu {
                    completionFilter
                    Picker("排序",selection:$order) {
                        ForEach(SteamAchievementQuery.Order.allCases) { option in Text(option.rawValue).tag(option) }
                    }
                } label:{HStack {Text(order == .recent ? "解锁时间":order.rawValue);Image(systemName:"chevron.down")}}
            }.font(PlayLogUI.bodyFont).frame(minHeight:40)
        }
    }
    private func tiles(_ rows:[AchievementItem])->some View {
        LazyVStack(spacing:5) {
            ForEach(Array(stride(from:0,to:rows.count,by:48)),id:\.self) { offset in
                let page=Array(rows.dropFirst(offset).prefix(48))
                AchievementMosaic(rows:page,columns:type.isAccessibilitySize ? 3:8) { item,side in
                    GameArtworkLink {destination(item)} label:{
                        AchievementIcon(row:item,appID:appID,side:side)
                    }.buttonStyle(.plain).accessibilityLabel(item.displayName)
                     .accessibilityValue(item.unlocked.map{$0 ? "已完成":"未完成"} ?? "")
                }
            }
        }
    }
    private func unlocks(_ rows:[AchievementItem])->some View {
        let entries=AchievementCatalogue.dated(rows)
        let grouped=Dictionary(grouping:entries) {
            Calendar.current.startOfDay(for:Date(timeIntervalSince1970:Double($0.stamp ?? 0)))
        }
        return List {
            ForEach(grouped.keys.sorted(by:>),id:\.self) { day in
                Section(day.formatted(date:.long,time:.omitted)) {
                    ForEach(grouped[day] ?? []) { row in
                        GameArtworkLink {destination(row)} label:{AchievementLine(row:row,appID:appID)}
                    }
                }
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"解锁时间轴"))
    }
    @MainActor private func poster(_ rows:[AchievementItem],all:[AchievementItem],page:Int,pages:Int,scale:CGFloat)->UIImage? {
        let columns=8
        let art=VStack(spacing:14) {
            GameCover(title:title,source:"",steam:appID,resolution:.thumbnail)
                .frame(width:404,height:158).clipped().clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
            heading(all)
            AchievementMosaic(rows:rows,columns:columns) { item,side in
                AchievementIcon(row:item,appID:appID,side:side)
            }
            .padding(PlayLogUI.tight)
            .background(Color(red:0.07,green:0.14,blue:0.21),in:.rect(cornerRadius:PlayLogUI.panelRadius))
            HStack {
                Label("OneLog · 成就墙",systemImage:"trophy.fill")
                Spacer()
                if pages>1 {Text("\(page) / \(pages)").monospacedDigit()}
            }.font(PlayLogUI.secondaryFont.bold()).foregroundStyle(.secondary)
        }.padding(18).frame(width:440).background(Color(uiColor:.systemGroupedBackground))
         .environment(\.colorScheme,scheme).environment(\.dynamicTypeSize,.large)
        let renderer=ImageRenderer(content:art)
        renderer.scale=scale
        return renderer.uiImage
    }
    private func share(_ rows:[AchievementItem],all:[AchievementItem]) {
        guard !preparing else {return}
        preparing=true
        shareTask=Task { @MainActor in
            defer {preparing=false}
            // Lazy tiles outside the viewport may never have loaded. Warm
            // their public images in small batches before rendering each page.
            let covers=GameImages.sources("",steam:appID,shape:.wide)
            if ArtworkPool.shared.preview(covers,resolution:.thumbnail)==nil {
                for url in covers.prefix(2) where PublicArtworkSession.allows(url) {
                    guard !Task.isCancelled else {return}
                    if (try? await ArtworkPool.shared.fetch(url,resolution:.thumbnail)) != nil {break}
                }
            }
            var images=[UIImage]()
            let pageSize=96
            let pages=(rows.count+pageSize-1)/pageSize
            for offset in stride(from:0,to:rows.count,by:pageSize) {
                let page=Array(rows.dropFirst(offset).prefix(pageSize))
                let paths=page.map{AchievementIcon.sources($0,appID:appID)}.filter{!$0.isEmpty}
                for start in stride(from:0,to:paths.count,by:6) {
                    guard !Task.isCancelled else {return}
                    let batch=paths.dropFirst(start).prefix(6).map {urls in
                        Task { @MainActor in
                            guard ArtworkPool.shared.preview(urls,resolution:.thumbnail)==nil else {return}
                            for url in urls where PublicArtworkSession.allows(url) {
                                if Task.isCancelled {return}
                                if (try? await ArtworkPool.shared.fetch(url,resolution:.thumbnail)) != nil {return}
                            }
                        }
                    }
                    for job in batch {await job.value}
                }
                guard !Task.isCancelled else {return}
                guard let image=poster(page,all:all,page:offset/pageSize+1,pages:pages,scale:pages<=3 ? 2:1) else {shareFailed=true;return}
                images.append(image)
                await Task.yield()
            }
            guard !Task.isCancelled else {return}
            shareImages=images;sharing=true
        }
    }
    @ToolbarContentBuilder private func tools(_ items:[AchievementItem],all:[AchievementItem])->some ToolbarContent {
        ToolbarItem(placement:.principal) {
            Picker("成就视图",selection:$wall) {
                Text("成就列表").tag(false)
                Text("成就墙").tag(true)
            }.pickerStyle(.segmented).frame(width:164)
        }
        ToolbarItemGroup(placement:.topBarTrailing) {
            if !wall {filters}
            Menu {
                if items.contains(where:{$0.unlocked==true && ($0.stamp ?? 0)>0}) {
                    Button("解锁时间轴",systemImage:"calendar") {timeline=true}
                }
                Button {showingOfficial=true} label:{Label("Steam 官方成就页",systemImage:"safari")}
                Button {retry+=1} label:{Label("重新加载",systemImage:"arrow.clockwise")}.disabled(loading)
                if wall && !items.isEmpty && items.count<=5000 {
                    Button {share(items,all:all)} label:{Label("分享成就墙",systemImage:"square.and.arrow.up")}
                        .disabled(preparing)
                }
                ShareLink(item:official) {Label("分享链接",systemImage:"link")}
            } label:{
                if preparing {ProgressView().controlSize(.small)} else {Image(systemName:"ellipsis.circle")}
            }.accessibilityLabel("更多成就操作").accessibilityIdentifier("achievement.actions")
        }
    }
    var body:some View {
        let current=identity==progressScope
        let merged=AchievementCatalogue.combined(current && !catalogue.isEmpty ? catalogue:initial,
                                                 personal:current && !progress.isEmpty ? progress:personalRows)
        let personal=account != nil || version != nil || earned != nil || !personalRows.isEmpty
        let rows=StoreSearch.verifiedProgress(merged,earned:earned,total:total)
        let incomplete=personal && rows.contains{$0.unlocked==nil}
        let items=wall ? rows:AchievementCatalogue.select(rows,mode:mode,query:query,order:order,rate:rate,showHidden:showHidden)
        ScrollView {
            LazyVStack(alignment:.leading,spacing:12) {
                heading(rows)
                if !wall {controls}
                if incomplete && !loading && !failed {
                    HStack {
                        Text("部分解锁状态未读取").foregroundStyle(.secondary)
                        Spacer()
                        Button("重试"){retry+=1}
                    }.font(PlayLogUI.secondaryFont)
                }
                if loading {ProgressView().frame(maxWidth:.infinity)}
                if failed && !loading {GameStateView("成就资料暂未更新"){retry+=1}}
                if items.isEmpty && !loading && !failed {
                    let empty=rows.isEmpty ? "暂无可读取的成就":(!personal && mode != "全部" ? "未入库，暂无个人进度":"暂无匹配成就")
                    GameStateView(empty,systemImage:"trophy")
                } else if wall && !items.isEmpty {
                    tiles(items).padding(8).background(Color(red:0.07,green:0.14,blue:0.21),in:.rect(cornerRadius:PlayLogUI.panelRadius))
                }
                else {
                    ForEach(items) {row in
                        GameArtworkLink {destination(row)} label:{AchievementLine(row:row,appID:appID)}.buttonStyle(.plain)
                        Divider()
                    }
                }
            }.padding(PlayLogUI.pageMargin)
        }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"游戏成就"))
         .onAppear {if !opened {opened=true;wall=startOnWall}}
         .toolbar {tools(items,all:rows)}
         .gameSelection(wall).gameSelection(mode)
         .navigationDestination(isPresented:$timeline){unlocks(items).toolbar(.hidden,for:.tabBar)}
         .searchable(text:$query,prompt:"搜索成就")
         .navigationDestination(isPresented:$showingOfficial) {
             DetailBrowser(title:"Steam 成就",url:playerPage).modifier(PlayLogTabVisibility(hidden:true))
         }
         .task(id:scope){await load()}.refreshable{await load()}
         .sheet(isPresented:$sharing,onDismiss:{shareImages=[]}) {AchievementShare(images:shareImages)}
         .onDisappear {shareTask?.cancel()}
         .onChange(of:identity) {_,_ in shareTask?.cancel();sharing=false;shareImages=[]}
         .alert("分享图片生成失败",isPresented:$shareFailed){Button("好",role:.cancel){}}
    }
}
