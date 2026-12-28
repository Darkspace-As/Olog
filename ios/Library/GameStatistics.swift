import SwiftUI
import CryptoKit

/// Local sessions may overlap, including imported duplicates. A platform total
/// and a local interval union are alternative observations of the same play.
struct DetailPlaySummary {
    let total:Int?
    let fortnight:Int?
    let last:Int?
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
                    }.pickerStyle(.menu).padding(.horizontal,8)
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

    private var candidate:Candidate? {
        if let sourceProduct {return sourceProduct}
        guard let id=version?.appId else {return nil}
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
        if let item=candidate,let earned=item.earned,let total=item.total,total>=earned,earned>=0 {return (earned,total)}
        return (nil,platform=="Steam" ? game.achievementTotal:nil)
    }
    private var shortProgress:String {
        guard let total=progress.total else {return "—"}
        if total==0 {return "无成就"}
        return (progress.earned.map{String($0)} ?? "—")+"/\(total)"
    }
    private var preview:[SteamAchievement] {
        if let snapshot {
            return Array(SteamAchievementQuery.select(snapshot.entries,mode:"全部",query:"",order:.recent).prefix(5))
        }
        return (cache?.recent ?? []).prefix(5).map {
            SteamAchievement(id:$0.id,name:$0.name,description:"",icon:$0.icon,unlocked:true,unlockTime:$0.time,rarity:$0.rarity)
        }
    }
    @MainActor private func read() async {
        let scope=context.base==nil ? "local":context.archive
        if let sourceAccount {profile=sourceAccount}
        else if let scope,!account.isEmpty {
            let owner=account,site=platform
            let match=await Task.detached(priority:.utility) {
                (try? AccountLedger(scope:scope).read().accounts)?.first{$0.site.rawValue==site && $0.alias==owner}
            }.value
            guard !Task.isCancelled else {return}
            profile=match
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
        Color.black.frame(height:142)
            .overlay {
                GameCover(title:game.name,source:game.shots.first ?? game.header,steam:game.id)
                    .accessibilityHidden(true)
            }.clipped()
            .overlay(LinearGradient(colors:[.clear,.black.opacity(0.82)],startPoint:.top,endPoint:.bottom))
            .overlay(alignment:.bottomLeading) {
                HStack(spacing:12) {
                    if let profile {AccountBadge(profile:profile).overlay(Circle().stroke(.white.opacity(0.7),lineWidth:2))}
                    else {Image(systemName:"person.fill").frame(width:48,height:48).glassEffect(.regular, in: Circle())}
                    VStack(alignment:.leading,spacing:4) {
                        Text(profile?.nickname ?? profile?.remoteName ?? accountLabel).font(.headline).lineLimit(1)
                        Text(platform+" · "+game.name).font(.caption).lineLimit(1)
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
            NavigationLink {allAchievements} label:{metric(shortProgress,"成就进度")}.buttonStyle(.plain)
        }.modifier(PlayLogCard(inset:10))
    }
    private func metric(_ value:String,_ title:String)->some View {
        VStack(spacing:6) {
            Text(value).font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
    }
    @ViewBuilder private var allAchievements:some View {
        if let base=context.base,let version,canReadSteam {
            ScrollView {
                VStack(spacing:14) {
                    NavigationLink("Steam 公共成就目录") {publicCatalogue}.buttonStyle(.bordered)
                    SteamAchievements(base:base,key:context.key,versions:[version])
                }.padding(PlayLogUI.pageMargin)
            }.modifier(PlayLogPageSurface()).modifier(PlayLogPageChrome(title:"全部成就"))
        } else {publicCatalogue}
    }
    private var publicCatalogue:some View {SteamPublicAchievementsPage(appID:game.id,initial:game.achievementSamples,gateway:context.gateway(proof))}
    private var achievements:some View {
        VStack(alignment:.leading,spacing:12) {
            NavigationLink {allAchievements} label:{
                HStack {
                    Text("成就进度").font(.headline)
                    Text(shortProgress).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(canReadSteam ? "全部成就":"Steam 目录").font(.caption.bold())
                    Image(systemName:"chevron.right").font(.caption)
                }.frame(minHeight:36).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let earned=progress.earned,let total=progress.total,total>0 {
                ProgressView(value:Double(earned),total:Double(total)).tint(accent)
                    .accessibilityValue("\(earned) / \(total)")
            }
            if let snapshot {
                let rates=snapshot.entries.compactMap(\.rarity)
                if !rates.isEmpty {AchievementBands(rates:rates)}
            }
            if loading {ProgressView().controlSize(.small)}
            if unavailable || snapshot?.stale==true {
                HStack {
                    Text(snapshot==nil && cache==nil ? "未读到个人进度":"上次同步的进度").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试"){retry+=1}.font(.caption).buttonStyle(.bordered)
                }
            }
            if progress.earned==nil && !loading && !unavailable && progress.total != 0 {
                Text("暂无个人解锁记录").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(preview) {entry in
                HStack(spacing:10) {
                    PublicArtwork(url:URL(string:entry.icon),resolution:.thumbnail) {
                        Image(systemName:entry.unlocked ? "trophy.fill":"lock.fill").foregroundStyle(.secondary)
                    }.frame(width:40,height:40).clipShape(.rect(cornerRadius:8)).saturation(entry.unlocked ? 1:0)
                    VStack(alignment:.leading,spacing:4) {
                        Text(entry.name).font(.subheadline.bold()).lineLimit(1)
                        if entry.unlocked,let time=entry.unlockTime,time>0 {
                            Text(Date(timeIntervalSince1970:Double(time)),format:.dateTime.year().month().day().hour().minute())
                                .font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(entry.unlocked ? "已解锁":"未解锁").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let rate=entry.rarity {
                        VStack(alignment:.trailing,spacing:4) {
                            Text(String(format:"%.1f%%",rate)).font(.caption.monospacedDigit())
                            ProgressView(value:rate,total:100).tint(rate<=10 ? Color.orange:accent)
                        }.frame(width:57).accessibilityLabel("全球解锁率")
                    }
                }
            }
        }.modifier(PlayLogCard())
    }
    var body:some View {
        let info=DetailPlaySummary(rows:sessions,version:version,platform:observation?.game,candidate:candidate)
        VStack(alignment:.leading,spacing:14) {
            banner
            metrics(info)
            if version==nil && candidate==nil && sessions.isEmpty {
                Label("尚未入库，暂无个人游玩记录",systemImage:"books.vertical").font(.subheadline).foregroundStyle(.secondary)
            }
            if failed {Text("平台活动未刷新，显示已有记录").font(.caption).foregroundStyle(.secondary)}
            GameHistoryStrip(sessions:sessions,completions:completionDates,info:info)
            achievements
            if platform=="Steam" {
                DetailCollectibles(game:game,context:context,region:region,account:account,profile:profile,ownerID:sourceAccount?.id)
            }
        }.task(id:[refresh,retry]) {await read()}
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
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Label("通关",systemImage:"flag.checkered").font(.footnote.bold()).foregroundStyle(.orange)
                Text("游戏档案").font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(width:128,alignment:.leading).padding(.leading,3)
    }
    var body:some View {
        let timeline=events
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("游玩时间轴").font(.headline)
                Spacer()
                if !timeline.isEmpty {
                    NavigationLink {
                        List(timeline) { item in
                            VStack(alignment:.leading,spacing:6) {
                                Text(item.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                                if let end=item.end {
                                    Text("游玩 "+DetailPlaySummary.duration(end-item.stamp)+" · 至 "+Date(timeIntervalSince1970:Double(end)).formatted(date:.abbreviated,time:.shortened))
                                } else {Label("通关",systemImage:"flag.checkered")}
                            }
                        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"游玩时间轴"))
                    } label:{Text("全部 ›").font(.caption.bold()).frame(minHeight:32)}.buttonStyle(.plain)
                }
            }
            if timeline.isEmpty {
                Text("没有可定位到具体时间的场次").font(.caption).foregroundStyle(.secondary)
            } else {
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
            if info.total != nil {
                Text("总时长取自"+info.source+(info.source=="平台累计" && !sessions.isEmpty ? "，时间轴取自本地记录":""))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }.modifier(PlayLogCard())
    }
}

/// Only an account-scoped, manually entered count. No cookies or identities in defaults.
private struct DetailCollectibles:View {
    let game:StoreItem
    let context:GameContext
    let region:String
    let account:String
    let profile:BrowserProfile?
    let ownerID:UUID?
    @State private var saved=[String:Int]()
    private let pointsName="Steam 点数余额"
    private var scopeKey:String? {key(gameID:String(game.id))}
    private var balanceKey:String? {key(gameID:"balance")}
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
    private func entry(_ title:String,_ icon:String,_ url:URL)->some View {
        NavigationLink {DetailBrowser(title:title,url:url)} label:{
            HStack(spacing:7) {
                Image(systemName:icon)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.caption.bold())
                    Text(saved[title].map{"\($0) 件 · 自填"} ?? "—").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength:1)
                Image(systemName:"chevron.right").font(.caption2)
            }.padding(10).frame(maxWidth:.infinity).background(Color.secondary.opacity(0.07),in:.rect(cornerRadius:10))
        }.buttonStyle(.plain)
    }
    private var collection:some View {
        StoreCollectionScreen(parent:game,expansion:true,entries:context.rows,base:context.base,key:context.key,region:region)
    }
    var body:some View {
        let owned=matched
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("游戏收藏").font(.headline)
                Spacer()
                if let scopeKey {
                    NavigationLink {
                        ManualCollectionCounts(values:saved) { value in
                            saved=value
                            var here=value
                            let balance=here.removeValue(forKey:pointsName)
                            if let balanceKey {UserDefaults.standard.set(balance,forKey:balanceKey)}
                            if here.isEmpty {UserDefaults.standard.removeObject(forKey:scopeKey)}
                            else {UserDefaults.standard.set(here,forKey:scopeKey)}
                        }
                    } label:{Label("补录",systemImage:"pencil").font(.caption.bold()).frame(minHeight:32)}
                        .buttonStyle(.plain)
                }
            }
            NavigationLink {collection} label:{
                HStack {
                    Text("DLC").font(.subheadline.bold())
                    Text(count).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("全部 ›").font(.caption.bold())
                }.frame(minHeight:34).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !ids.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:8) {
                        ForEach(ids.prefix(10),id:\.self) { id in
                            let product=StoreItem(id:id,name:"DLC · \(id)")
                            NavigationLink {
                                AnyView(SteamDetail(seed:product,entries:context.rows,base:context.base,key:context.key,shopRegion:region))
                            } label:{
                                GameCover(title:product.name,source:product.header,steam:id,resolution:.thumbnail)
                                    .frame(width:120,height:60).clipShape(.rect(cornerRadius:8))
                                    .overlay(alignment:.bottomTrailing) {
                                        if owned.contains(id) {
                                            Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,.green).padding(4)
                                        }
                                    }
                            }.buttonStyle(.plain).accessibilityLabel(product.name)
                        }
                    }
                }
            }
            HStack {
                entry("游戏徽章","medal",URL(string:"https://steamcommunity.com/my/gamecards/\(game.id)/")!)
                entry("Steam 点数物品","sparkles",URL(string:"https://store.steampowered.com/points/shop/app/\(game.id)")!)
            }
            HStack {
                Text(pointsName)
                Spacer()
                Text(saved[pointsName].map{"\($0) · 自填"} ?? "—").monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }.modifier(PlayLogCard()).task(id:scopeKey) {
            saved=scopeKey.flatMap{UserDefaults.standard.dictionary(forKey:$0) as? [String:Int]} ?? [:]
            if let balanceKey {saved[pointsName]=UserDefaults.standard.object(forKey:balanceKey) as? Int}
        }
    }
}

private struct ManualCollectionCounts:View {
    @State private var draft:[String:String]
    let save:([String:Int])->Void
    @Environment(\.dismiss) private var dismiss
    private let fields=["DLC","游戏徽章","Steam 点数物品","Steam 点数余额"]
    init(values:[String:Int],save:@escaping ([String:Int])->Void) {
        _draft=State(initialValue:values.mapValues{String($0)})
        self.save=save
    }
    var body:some View {
        Form {
            Section {
                ForEach(fields,id:\.self) { name in
                    HStack {
                        Text(name)
                        TextField("未记录",text:Binding(get:{draft[name] ?? ""},set:{draft[name]=$0}))
                            .multilineTextAlignment(.trailing).keyboardType(.numberPad)
                    }
                }
            } footer:{Text("点数余额按账号保存，其他数量按游戏保存。仅保存在本机，留空可清除。")}
        }.modifier(PlayLogPageChrome(title:"拥有数量"))
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存"){save(draft.compactMapValues{Int($0)});dismiss()}
                        .disabled(draft.values.contains{!$0.isEmpty && !(0...1_000_000_000).contains(Int($0) ?? -1)})
                }
            }
    }
}
