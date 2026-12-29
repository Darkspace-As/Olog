import SwiftUI
import CryptoKit

/// Local sessions may overlap, including imported duplicates. A platform total
/// and a local interval union are alternative observations of the same play.
struct DetailPlaySummary {
    let total:Int?
    let fortnight:Int?
    let last:Int?
    let first:Int?
    let plays:Int
    let longest:Int?
    let days:Int
    let source:String
    init(rows:[Session],version:Session?,platform:SteamGameActivity?,candidate:Candidate?=nil,now:Date = .now) {
        let end=Int(now.timeIntervalSince1970)
        let since=end-14*86400
        let played=rows.filter{$0.countsAsPlay && $0.start<end}.map { row in
            var play=row;play.end=min(play.end,end);return play
        }
        let minutes=platform?.minutes ?? version?.minutes ?? candidate?.minutes
        let known=minutes.flatMap{(0...100_000_000).contains($0) ? $0*60:nil}
        total=known ?? (played.isEmpty ? nil:playedSeconds(played))
        source=known==nil ? "本地场次":"平台累计"
        fortnight=platform?.recentMinutes.map{$0*60} ?? (played.isEmpty ? nil:playedSeconds(played,since:since))
        last=([platform?.lastPlayed,played.map(\.start).max()].compactMap{$0}.filter{$0>0 && $0<=end}).max()
        first=played.map(\.start).min()
        plays=played.count
        longest=played.map{$0.end-$0.start}.max()
        days=Set(played.map{Calendar.current.startOfDay(for:$0.date)}).count
    }
    static func duration(_ seconds:Int?)->String {
        guard let seconds else {return "—"}
        if seconds<3600 {return seconds>0 && seconds<60 ? "<1分":"\(seconds/60)分"}
        return String(format:"%.1fh",Double(seconds)/3600)
    }
}

struct GameStatistics:View {
    let game:StoreItem
    let context:GameContext
    let region:String
    let platform:String
    let versions:[Session]
    let sessions:[Session]
    let sourceAccount:BrowserProfile?
    let sourceProduct:Candidate?
    let activity:[SteamAccountActivity]
    let failed:Bool
    let refresh:Int
    @State private var selection:String?
    private var accounts:[String] {
        if let sourceAccount {return [sourceAccount.alias]}
        var seen=Set<String>()
        return (versions+sessions).map{$0.account ?? ""}.filter{seen.insert($0).inserted}
    }
    private func label(_ account:String)->String {
        if account.isEmpty {return "未标记账号"}
        return account.range(of:"^[0-9]{17}$",options:.regularExpression)==nil ? account:"Steam · "+String(account.suffix(6))
    }

    var body:some View {
        let all=accounts
        let account=selection.flatMap{all.contains($0) ? $0:nil} ?? all.first ?? ""
        let version=versions.first{($0.account ?? "")==account}
        let rows=sessions.filter{($0.account ?? "")==account}
        let observation=SteamActivityService.index(activity)[account]?[String(game.id)]
        ScrollView {
            LazyVStack(alignment:.leading,spacing:16) {
                if all.count>1 {
                    Picker("选择账号",selection:Binding(get:{account},set:{selection=$0})) {
                        ForEach(all,id:\.self){name in Text(label(name)).tag(name)}
                    }.pickerStyle(.menu).padding(.horizontal,PlayLogUI.tight)
                        .glassEffect(.regular, in:RoundedRectangle(cornerRadius:6))
                }
                GamePlayerPanel(game:game,context:context,region:region,platform:platform,account:account,
                                accountLabel:account.isEmpty ? "本机档案":label(account),
                                version:version,sessions:rows,sourceAccount:sourceAccount,sourceProduct:sourceProduct,observation:observation,
                                failed:failed,refresh:refresh)
                    .id([account,version?.id ?? "",String(game.id),platform])
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.vertical,12)
        }.modifier(PlayLogPageSurface())
    }
}

private struct GamePlayerPanel:View {
    let game:StoreItem
    let context:GameContext
    let region:String
    let platform:String
    let account:String
    let accountLabel:String
    let version:Session?
    let sessions:[Session]
    let sourceAccount:BrowserProfile?
    let sourceProduct:Candidate?
    let observation:SteamObservation?
    let failed:Bool
    let refresh:Int
    @EnvironmentObject private var journal:PlayerJournalModel
    @Environment(\.playlogProof) private var proof
    @Environment(\.playlogAccent) private var accent
    @State private var profile:BrowserProfile?
    @State private var snapshot:AchievementSnapshot?
    @State private var cache:CachedAchievement?
    @State private var loading=false
    @State private var unavailable=false
    @State private var retry=0
    @State private var localProgress=[AchievementItem]()
    @State private var catalogue=[AchievementItem]()
    @State private var loadingCatalogue=false
    @State private var catalogueFailed=false
    private var hasPersonal:Bool {version != nil || sourceProduct != nil || !sessions.isEmpty}
    private var availableCatalogue:[AchievementItem] {catalogue.isEmpty ? game.achievementSamples:catalogue}
    private var durationLabel:String? {
        guard hasPersonal else {return nil}
        let summary=DetailPlaySummary(rows:sessions,version:version,platform:observation?.game,candidate:candidate)
        return summary.total.map{DetailPlaySummary.duration($0)}
    }
    @MainActor private func readCatalogue() async {
        loadingCatalogue=true;catalogueFailed=false
        defer {if !Task.isCancelled {loadingCatalogue=false}}
        do {
            let result=try await AchievementCatalogue.read(game.id,gateway:context.gateway(proof),initial:availableCatalogue)
            guard !Task.isCancelled else {return}
            catalogue=result
        } catch {
            guard !Task.isCancelled else {return}
            catalogueFailed=true
        }
    }

    private var candidate:Candidate? {
        if let sourceProduct {return sourceProduct}
        guard version != nil || !sessions.isEmpty else {return nil}
        let id=version?.appId ?? String(game.id)
        return profile?.library.first{$0.appId==id}
    }
    private var canReadSteam:Bool {
        platform=="Steam" && context.base != nil && version?.appId==String(game.id) &&
            account.range(of:"^[0-9]{17}$",options:.regularExpression) != nil
    }
    private var completionDates:[Int] {
        guard sourceAccount==nil,journal.matchesDetail(context.scope) else {return []}
        return Array(Set(journal.profiles(for:sessions+[version].compactMap{$0}).flatMap(\.completionDates))).filter{$0>0}.sorted()
    }
    private var progress:(earned:Int?,total:Int?) {
        if let snapshot,!snapshot.entries.isEmpty {
            return (snapshot.entries.filter(\.unlocked).count,snapshot.entries.count)
        }
        if let cache {return (cache.unlocked,cache.total)}
        if !localProgress.isEmpty,localProgress.allSatisfy({$0.unlocked != nil}),candidate?.total==nil || candidate?.total==localProgress.count {
            return (localProgress.filter{$0.unlocked==true}.count,localProgress.count)
        }
        if let item=candidate,let earned=item.earned,let total=item.total,total>=earned,earned>=0 {return (earned,total)}
        return (nil,platform=="Steam" ? game.achievementTotal:nil)
    }
    private var shortProgress:String {
        guard let total=progress.total else {return "—"}
        if total==0 {return "无成就"}
        return (progress.earned.map{String($0)} ?? "—")+"/\(total)"
    }
    private var individual:[AchievementItem] {
        if let snapshot {return AchievementCatalogue.personal(snapshot,appID:game.id)}
        if !localProgress.isEmpty {return localProgress}
        return (cache?.recent ?? []).enumerated().map { index,row in
            var item=AchievementItem(id:index,name:row.name,description:"",icon:row.icon,percent:row.rarity)
            item.apiName=row.id;item.unlocked=true;item.stamp=row.time
            return item
        }
    }
    @MainActor private func read() async {
        let scope=context.base==nil ? "local":context.archive
        if let sourceAccount {profile=sourceAccount}
        else if let scope,hasPersonal {
            let owner=account,site=platform,product=String(game.id)
            let match=await Task.detached(priority:.utility) {
                let candidates=((try? AccountLedger(scope:scope).read().accounts) ?? []).filter {
                    $0.site.rawValue==site && (owner.isEmpty ? $0.library.contains(where:{$0.id==product}):$0.alias==owner)
                }
                return candidates.count==1 ? candidates.first:nil
            }.value
            guard !Task.isCancelled else {return}
            profile=match
        }
        if context.base==nil,platform=="Steam",let profile,let owner=AchievementCatalogue.owner(profile,appID:game.id) {
            loading=true;unavailable=false
            defer {if !Task.isCancelled {loading=false}}
            let rows=try? await profile.personalAchievements(game.id,owner:owner,earned:progress.earned,total:progress.total)
            guard !Task.isCancelled else {return}
            if let rows,rows.contains(where:{$0.unlocked != nil}) {localProgress=rows}
            unavailable=progress.earned.map{$0>0 && (rows?.filter{$0.unlocked==true}.count ?? 0)<$0} ?? (rows==nil)
            return
        }
        guard canReadSteam,let base=context.base,let number=UInt32(exactly:game.id) else {return}
        loading=true;unavailable=false
        defer {if !Task.isCancelled {loading=false}}
        do {
            let value=try await AchievementSnapshot.fetch(base:base,key:context.key,archive:context.archive,
                                                          proof:proof,account:account,number:number)
            try Task.checkCancellation()
            snapshot=value
        } catch {
            guard !Task.isCancelled else {return}
            unavailable=true
            if snapshot==nil {
                let rows=try? await journal.achievementCenter(expected:context.scope)
                guard !Task.isCancelled else {return}
                cache=rows?.first{$0.uid==account && $0.appId==String(game.id)}
            }
        }
    }

    private var banner:some View {
        Color(uiColor:.secondarySystemGroupedBackground).frame(height:112)
            .overlay {
                GameCover(title:game.name,source:game.shots.first ?? game.header,steam:game.id)
                    .accessibilityHidden(true)
            }.clipped()
            .overlay(LinearGradient(colors:[.clear,.black.opacity(0.82)],startPoint:.top,endPoint:.bottom))
            .overlay(alignment:.bottomLeading) {
                HStack(spacing:12) {
                    if let profile {AccountBadge(profile:profile,preferPlatform:true).overlay(Circle().stroke(.white.opacity(0.7),lineWidth:2))}
                    else {Image(systemName:"person.fill").frame(width:44,height:44).background(.white.opacity(0.15),in:Circle())}
                    VStack(alignment:.leading,spacing:4) {
                        Text(profile?.platformName ?? accountLabel).font(PlayLogUI.sectionTitle).lineLimit(1)
                        Text(platform+" · "+game.name).font(PlayLogUI.secondaryFont).lineLimit(1)
                    }.foregroundStyle(.white)
                }.padding(14)
            }
            .clipShape(.rect(cornerRadius:8))
    }
    private func metrics(_ info:DetailPlaySummary)->some View {
        let last=info.last.map{Date(timeIntervalSince1970:Double($0)).formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits))} ?? "—"
        return HStack(spacing:3) {
            metric(DetailPlaySummary.duration(info.total),"游玩时长")
            metric(DetailPlaySummary.duration(info.fortnight),"两周内时长")
            metric(last,"最后运行")
            NavigationLink {allAchievements()} label:{metric(shortProgress,"成就进度")}.buttonStyle(.plain)
        }.modifier(PlayLogCard(inset:10))
    }
    private func metric(_ value:String,_ title:String)->some View {
        VStack(spacing:6) {
            Text(value).font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(PlayLogUI.noteFont).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
    }
    private func allAchievements(wall:Bool=false)->some View {
        SteamPublicAchievementsPage(appID:game.id,initial:availableCatalogue,gateway:context.gateway(proof),
                                    title:game.name,account:platform=="Steam" ? profile:nil,
                                    version:platform=="Steam" ? version:nil,duration:durationLabel,
                                    earned:platform=="Steam" ? progress.earned:nil,
                                    total:platform=="Steam" ? progress.total:game.achievementTotal,
                                    personalRows:individual,startOnWall:wall)
    }
    private var achievements:some View {
        let list=StoreSearch.verifiedProgress(AchievementCatalogue.combined(availableCatalogue,personal:individual),
                                              earned:platform=="Steam" ? progress.earned:nil,total:progress.total)
        let ordered=AchievementCatalogue.select(list,mode:"全部",query:"",order:.recent,rate:.all,showHidden:true)
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:14) {
                Text(hasPersonal ? "成就进度":"成就").font(.title3.bold())
                Spacer()
                NavigationLink {allAchievements(wall:true)} label:{
                    Label("成就墙",systemImage:"square.grid.3x3.fill").font(PlayLogUI.bodyFont)
                }.accessibilityIdentifier("stats.wall")
                NavigationLink {allAchievements()} label:{
                    Text("全部 ›").font(PlayLogUI.itemTitle)
                }.accessibilityIdentifier("stats.achievements")
            }.frame(minHeight:44)
            NavigationLink {allAchievements()} label:{
                HStack(spacing:12) {
                    GameCover(title:game.name,source:game.header,steam:game.id,resolution:.thumbnail)
                        .frame(width:88,height:54).clipShape(.rect(cornerRadius:9))
                    VStack(alignment:.leading,spacing:6) {
                        Text(game.name).font(PlayLogUI.sectionTitle).lineLimit(2)
                        HStack {
                            if let durationLabel {Text(durationLabel).foregroundStyle(.secondary)}
                            Spacer()
                            if let total=progress.total ?? game.achievementTotal {
                                Text(progress.earned == nil ? "\(total) 项":shortProgress).bold()
                            } else if !list.isEmpty {Text("\(list.count) 项")}
                        }.font(.subheadline.monospacedDigit())
                        if let n=progress.earned,let total=progress.total,total>0 {
                            ProgressView(value:Double(min(n,total)),total:Double(total)).tint(accent)
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(PlayLogCard(inset:12))
            if loading || loadingCatalogue {ProgressView().controlSize(.small)}
            if unavailable || catalogueFailed || snapshot?.stale==true {
                HStack {
                    Text(unavailable || snapshot?.stale==true ? "个人进度未更新":"成就资料未更新").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试"){retry+=1}.font(PlayLogUI.secondaryFont).buttonStyle(.bordered)
                }
            } else if list.isEmpty && !loading && !loadingCatalogue {
                Text("暂无成就").foregroundStyle(.secondary)
            }
            if !ordered.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:11) {
                        ForEach(ordered.prefix(20)) {row in
                            NavigationLink {
                                AchievementDetails(row:row,appID:game.id,version:platform=="Steam" ? version:nil)
                            } label:{AchievementIcon(row:row,appID:game.id,side:56)}
                                .buttonStyle(.plain).accessibilityLabel(row.name)
                        }
                    }.padding(.vertical,4)
                }
            }
        }
    }
    var body:some View {
        let info=DetailPlaySummary(rows:sessions,version:version,platform:observation?.game,candidate:candidate)
        LazyVStack(alignment:.leading,spacing:14) {
            if hasPersonal {
                banner
                metrics(info)
                if let first=info.first {
                    HStack {
                        Text("首次记录 "+Date(timeIntervalSince1970:Double(first)).formatted(.dateTime.year().month().day()))
                        Spacer()
                        Text("\(info.plays) 场 · \(info.days) 天").monospacedDigit()
                    }.font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).padding(.horizontal,4)
                }
                if failed {Text("平台活动未刷新，显示已有记录").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
                if !sessions.isEmpty || !completionDates.isEmpty {
                    GameHistoryStrip(sessions:sessions,completions:completionDates,info:info)
                }
            }
            achievements
            if platform=="Steam" {
                DetailCollectibles(game:game,context:context,region:region,account:account,profile:profile,ownerID:sourceAccount?.id)
            }
        }.task(id:[refresh,retry]) {await read()}
         .task(id:[refresh,retry]) {await readCatalogue()}
    }
}


private struct GameHistoryStrip:View {
    struct Event:Identifiable {
        let id:String
        let stamp:Int
        let end:Int?
        var date:Date {Date(timeIntervalSince1970:Double(stamp))}
    }
    let sessions:[Session]
    let completions:[Int]
    let info:DetailPlaySummary
    @Environment(\.playlogAccent) private var accent
    private var events:[Event] {
        let play=sessions.map {Event(id:"play/"+$0.id,stamp:$0.start,end:$0.end)}
        let done=completions.map {Event(id:"end/"+String($0),stamp:$0,end:nil)}
        return (play+done).sorted{$0.stamp>$1.stamp}
    }
    private func event(_ item:Event)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(item.date,format:.dateTime.month().day().hour().minute())
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height:2)
                .overlay(alignment:.leading){Circle().fill(item.end==nil ? Color.orange:accent).frame(width:9,height:9)}
            if let end=item.end {
                Label(DetailPlaySummary.duration(end-item.stamp),systemImage:"play.fill").font(.footnote.bold())
                Text("游玩至 "+Date(timeIntervalSince1970:Double(end)).formatted(date:.omitted,time:.shortened))
                    .font(PlayLogUI.noteFont).foregroundStyle(.secondary)
            } else {
                Label("通关",systemImage:"flag.checkered").font(.footnote.bold()).foregroundStyle(.orange)
                Text("游戏档案").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
            }
        }.frame(width:128,alignment:.leading).padding(.leading,3)
    }
    var body:some View {
        let timeline=events
        VStack(alignment:.leading,spacing:10) {
            if !timeline.isEmpty {
                    NavigationLink {
                        List(timeline) { item in
                            VStack(alignment:.leading,spacing:6) {
                                Text(item.date.formatted(date:.abbreviated,time:.shortened)).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                if let end=item.end {
                                    Text("游玩 "+DetailPlaySummary.duration(end-item.stamp)+" · 至 "+Date(timeIntervalSince1970:Double(end)).formatted(date:.abbreviated,time:.shortened))
                                } else {Label("通关",systemImage:"flag.checkered")}
                            }
                        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"游玩时间轴"))
                    } label:{
                        HStack {Text("游玩时间轴").font(.title3.bold());Spacer();Text("全部 ›").font(PlayLogUI.bodyFont).foregroundStyle(.tint)}
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
            }
            if !timeline.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:0) {
                        ForEach(timeline.prefix(24)) {item in event(item)}
                    }
                }
            }
            if !sessions.isEmpty {
                Divider()
                HStack {
                    Text("\(sessions.count) 场")
                    Spacer()
                    Text("\(info.days) 个活跃日")
                    Spacer()
                    Text("单次最长 "+DetailPlaySummary.duration(info.longest))
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }.modifier(PlayLogCard())
    }
}

/// Retain existing account-specific counts while opening the full catalogue directly.
private struct DetailCollectibles:View {
    let game:StoreItem
    let context:GameContext
    let region:String
    let account:String
    let profile:BrowserProfile?
    let ownerID:UUID?
    @State private var saved=[String:Int]()
    @State private var expansions=[Int:StoreItem]()
    private var scopeKey:String? {key(gameID:String(game.id))}
    private func key(gameID:String)->String? {
        if context.base != nil && context.archive==nil {return nil}
        let location=context.base.map{Archive.scope($0.absoluteString,context.archive ?? "")} ?? "local"
        let parts=[location,ownerID?.uuidString ?? account,gameID]
        let token=parts.map{"\($0.utf8.count):\($0)"}.joined()
        return "playlog.steam.collections."+SHA256.hash(data:Data(token.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    private var ids:[Int] {
        var seen=Set<Int>()
        return game.dlc.filter{$0 != game.id && $0>0 && $0<=Int(UInt32.max) && seen.insert($0).inserted}
    }
    private var matched:Set<Int> {
        let rows=context.rows.filter{($0.account ?? "")==account}
        var catalog=Set(rows.compactMap(\.ownedSteamID))
        if let profile {catalog.formUnion(profile.library.compactMap{Int($0.appId)})}
        return catalog.intersection(ids)
    }
    private var count:String {
        if let value=saved["DLC"] {return String(value)+" 款 · 自填"}
        if matched.isEmpty {return ids.isEmpty ? "—":"已列出 \(ids.count) 款"}
        return "已匹配 \(matched.count) / \(ids.count)"
    }
    private func row(_ title:String,_ symbol:String,_ value:String?=nil)->some View {
        HStack(spacing:8) {
            Image(systemName:symbol).foregroundStyle(.tint).frame(width:22)
            Text(title).font(PlayLogUI.sectionTitle)
            if let value,value != "—" {Text(value).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
            Spacer(minLength:4)
            Text("全部").font(PlayLogUI.bodyFont)
            Image(systemName:"chevron.right").font(.caption.bold())
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func entry(_ title:String,_ symbol:String,_ url:URL)->some View {
        SteamCollectibleShelf(title:title,appID:game.id,official:url,owner:AchievementCatalogue.owner(profile,appID:game.id),profile:profile) {
            row(title,symbol,saved[title].map{"\($0) 件"})
        }
    }
    private var collection:some View {
        StoreCollectionScreen(parent:game,expansion:true,entries:context.rows,base:context.base,key:context.key,region:region)
    }
    var body:some View {
        let owned=matched
        VStack(alignment:.leading,spacing:8) {
            NavigationLink {collection} label:{row("DLC","square.stack.3d.up",count)}
                .buttonStyle(.plain).accessibilityIdentifier("stats.dlc")
            if !ids.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:8) {
                        ForEach(ids.prefix(6),id:\.self) { id in
                            let product=expansions[id] ?? StoreItem(id:id,name:"DLC · \(id)")
                            NavigationLink {
                                AnyView(SteamDetail(seed:product,entries:context.rows,base:context.base,key:context.key,shopRegion:region))
                            } label:{
                                VStack(alignment:.leading,spacing:5) {
                                GameCover(title:product.name,source:product.header,steam:id,resolution:.thumbnail)
                                    .frame(width:144,height:78).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                                    .overlay(alignment:.bottomTrailing) {
                                        if owned.contains(id) {
                                            Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,.green).padding(4)
                                        }
                                    }
                                Text(product.name).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).lineLimit(1).frame(width:144,alignment:.leading)
                                }
                            }.buttonStyle(.plain).accessibilityLabel(product.name+(owned.contains(id) ? "，已拥有":""))
                        }
                    }
                }
            }
        }.modifier(PlayLogCard(inset:12)).task(id:ids) {
            expansions=[:]
            for id in ids.prefix(6) {
                guard !Task.isCancelled else {return}
                if let item=try? await SteamStore.details(id,region:region),item.id==id,!Task.isCancelled {expansions[id]=item}
            }
        }.task(id:scopeKey) {
            saved=scopeKey.flatMap{UserDefaults.standard.dictionary(forKey:$0) as? [String:Int]} ?? [:]
        }
        let cardsOwner=AchievementCatalogue.owner(profile,appID:game.id) ?? "my"
        entry("游戏徽章","medal",URL(string:"https://steamcommunity.com/\(cardsOwner)/gamecards/\(game.id)/")!)
            .accessibilityIdentifier("stats.badges")
        entry("Steam 点数物品","sparkles",URL(string:"https://store.steampowered.com/points/shop/app/\(game.id)")!)
            .accessibilityIdentifier("stats.points")
    }
}

private struct SteamCollectibleShelf<Heading:View>:View {
    let title:String
    let appID:Int
    let official:URL
    let owner:String?
    let profile:BrowserProfile?
    @State private var retry=0
    @ViewBuilder let heading:()->Heading
    @State private var items=[StoreSearch.Collectible]()
    @State private var loading=true
    private func card(_ item:StoreSearch.Collectible)->some View {
        VStack(spacing:5) {
            let backup=URL(string:"https://cdn.fastly.steamstatic.com/steamcommunity/public/images/items/\(appID)/"+item.icon.lastPathComponent)
            PublicArtwork(url:item.icon,fallback:backup,fit:true,resolution:.thumbnail) {
                Image(systemName:"photo").foregroundStyle(.secondary)
            }.frame(width:68,height:68)
                .overlay(alignment:.bottomTrailing) {
                    if item.earned==true {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,.green).accessibilityLabel("已获得")
                    }
                }
            Text(item.name).font(PlayLogUI.secondaryFont).lineLimit(2)
            if let points=item.points {Text("\(points) 点").font(PlayLogUI.noteFont).foregroundStyle(.secondary)}
        }.frame(width:88)
    }
    @ViewBuilder private var catalogue:some View {
        if items.isEmpty {DetailBrowser(title:title,url:official)}
        else {
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:94))],spacing:16) {
                    ForEach(items) { item in card(item) }
                }.padding()
            }.modifier(PlayLogPageChrome(title:title)).modifier(PlayLogPageSurface())
                .toolbar {ToolbarItem(placement:.topBarTrailing) {
                    NavigationLink {DetailBrowser(title:title,url:official)} label:{Label("Steam 官方页面",systemImage:"safari")}
                }}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            NavigationLink {catalogue} label:{heading()}.buttonStyle(.plain)
            if loading {ProgressView().controlSize(.small)}
            else if items.isEmpty {
                HStack {
                    Text("暂未读到图鉴").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试"){retry+=1}.font(.caption.bold())
                }
            }
            if !items.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(alignment:.top,spacing:6) {
                        ForEach(items.prefix(12)) { item in
                            NavigationLink {catalogue} label:{card(item)}.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.modifier(PlayLogCard(inset:12))
        .task(id:[String(appID),owner ?? "",profile?.id.uuidString ?? "",title,String(retry)]) {
            items=[];loading=true
            let badges=title=="游戏徽章"
            async let definitions=try? await StoreSearch.shop(appID,badges:badges,owner:owner)
            var observed=[StoreSearch.Collectible]()
            if badges,let profile,let owner,
               let html=try? await profile.communityRows(appID,owner:owner,badges:true),
               let rows=try? StoreSearch.gameBadges(html,appID:appID),!Task.isCancelled {
                observed=rows;items=rows
            }
            let page=await definitions
            guard !Task.isCancelled else {return}
            items=StoreSearch.badgeProgress(page ?? [],observed:observed)
            loading=false
        }
    }
}
