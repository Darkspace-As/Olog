import SwiftUI
import PhotosUI
import Vision
import CryptoKit

struct AccountPanel:View {
    @Environment(\.gameAutomaticRefreshAllowed) private var automaticAllowed
    @State private var profile:BrowserProfile
    @AppStorage("playlog.epic.showUncovered") private var includeMissing=true
    let base:URL?
    let key:String
    let sources:[ImportedLibrary]
    let viewer:GamePublicRunner.Viewer
    let alternatives:[BrowserProfile]
    let switchTo:(BrowserProfile)->Void
    let ledgerIsCurrent:()->Bool
    let save:(BrowserProfile)->Bool
    @State private var web:Bool
    @State private var nickname:String
    @State private var region:String
    @State private var player:String
    @State private var photo:PhotosPickerItem?
    @State private var message=""
    @State private var receipt:String?
    private func success(_ text:String) {
        message=text
        receipt=text
    }
    @State private var editingGame:Candidate?
    @State private var search=""
    @State private var timeFilter: AccountLibraryOverview.TimeFilter = .all
    private var searchTerm: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtering: Bool { !searchTerm.isEmpty || timeFilter != .all }
    @State private var confirm=false
    @State private var plan:AccountImport?
    @State private var comparison=0
    @State private var playback:AccountPlayback?
    @State private var profileGeneration = UUID()
    @State private var compareFailed=false

    init(profile:BrowserProfile,base:URL?,key:String,startWeb:Bool,sources:[ImportedLibrary] = [],viewer:GamePublicRunner.Viewer,alternatives:[BrowserProfile]=[],switchTo:@escaping (BrowserProfile)->Void={_ in},isCurrent:@escaping ()->Bool,save:@escaping (BrowserProfile)->Bool) {
        self.sources=sources;self.alternatives=alternatives;self.switchTo=switchTo
        self.viewer=viewer;self.base=base;self.key=key;self.ledgerIsCurrent=isCurrent;self.save=save
        _profile=State(initialValue:profile)
        let layoutKey=profile.site == .steam ? "playerGrid.v6":"playerGrid.v6."+profile.site.rawValue
        _grid=AppStorage(wrappedValue:profile.site != .epic,layoutKey)
        _nickname=State(initialValue:profile.nickname ?? "")
        _region=State(initialValue:profile.declaredRegion ?? "")
        _player=State(initialValue:profile.externalID ?? "")
        _web=State(initialValue:startWeb)
    }
    private var needsID:Bool {profile.site == .psn || profile.site == .xbox}
    private var displayLibrary:[Candidate] {
        let source=playback.map{profile.library.map($0.displayed)} ?? profile.library
        return profile.site == .epic && !includeMissing && !selectingGames ? source.filter(\.hasEpicCover):source
    }
    private var filtered:[Candidate] {
        AccountLibraryQuery.filtered(displayLibrary,search:search,time:timeFilter)
    }
    @discardableResult private func accept(_ value:BrowserProfile,compare:Bool=true) -> Bool {
        guard value.id == profile.id,save(value) else {message="保存失败，请重新进入账号页。";return false}
        profile=value
        profileGeneration = UUID()
        if compare {plan=nil;comparison+=1}
        return true
    }
    private func details() {
        var copy=profile
        copy.nickname=String(nickname.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        copy.declaredRegion=BrowserProfile.regions.contains(region) ? region:nil
        if needsID && copy.externalID==nil {
            guard let id=profile.site.publicPlayer(player) else {message="请输入有效的玩家 ID 或个人主页链接";return}
            copy.externalID=id
        }
        if accept(copy) {success("资料已保存")}
    }
    private func openWeb() {
        if needsID && profile.externalID==nil {
            guard let owner=profile.site.publicPlayer(player) else {message="请输入有效玩家 ID 或个人主页链接。";return}
            var copy=profile;copy.externalID=owner
            guard accept(copy) else {return}
        }
        web=true
    }
    private var canReadPublic:Bool {base==nil && profile.hasPublicRefresh}
    private func refreshAccount() {
        // A manual Steam update includes the store and requires this profile's
        // web session. Background refresh remains public and opt-in.
        if canReadPublic && profile.site != .steam {lookup=profile.externalID}
        else {openWeb()}
    }
    @State private var lookup:String?
    @State private var publicAssociation:String?
    @State private var askPublicAssociation=false
    @ViewBuilder private var publicLookup:some View {
        if base==nil && profile.externalID==nil && profile.site == .gog {
            Section {
                TextField("GOG 用户名或公开主页链接",text:$player)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if lookup != nil {
                    HStack {ProgressView();Text("正在检查公开游戏…");Spacer();Button("停止"){lookup=nil;publicAssociation=nil}}
                } else {
                    Button("读取公开游戏") {
                        guard let owner=GOGPublic.username(player) else {
                            message="请输入 GOG 用户名或 https://www.gog.com/u/ 下的公开主页链接。";return
                        }
                        message=""
                        if !profile.library.isEmpty {
                            publicAssociation=owner;askPublicAssociation=true
                        } else {lookup=owner}
                    }.disabled(player.isEmpty)
                }
            } header: {Text("公开资料")}
        }
    }
    @MainActor private func checkPublic() async {
        guard let owner=lookup else {return}
        guard !Task.isCancelled,scene == .active,ledgerIsCurrent() else {
            lookup=nil;publicAssociation=nil
            message="账号或页面已变化，请重新核对。"
            return
        }
        let generation = profileGeneration
        defer {if !Task.isCancelled && lookup==owner {lookup=nil;publicAssociation=nil}}
        @MainActor func isCurrent() -> Bool {
            guard !Task.isCancelled, lookup == owner, scene == .active else { return false }
            guard profileGeneration == generation else {
                GameDiagnostics.shared.record(.accountChanged)
                message = "读取期间账号已修改，保留最新选择，请重新读取。"
                return false
            }
            return true
        }
        let result: AccountReading
        do {
            let original=profile.externalID
            guard original==owner || (original==nil && (profile.library.isEmpty || publicAssociation==owner)) else {throw LedgerError.identity}
            if profile.site == .gog {result=try await profile.publicGOGPreview(owner:owner)}
            else {result=try await profile.publicSteamPreview(owner:owner)}
        } catch let delay as GOGPublic.Delay {
            guard isCurrent() else {return}
            message=delay.localizedDescription
            return
        } catch {
            guard isCurrent() else {return}
            GameDiagnostics.shared.record(.accountReadFailed)
            if profile.externalID==owner {
                var copy=profile
                let reason=ProfileAccess.reason(for:error)
                copy.failed(reason,message:"本次公开读取失败，已有游戏和时长保留。")
                _=accept(copy)
            }
            message="未读取到匹配的公开游戏。请检查用户名、游戏可见性与网络后重试。"
            return
        }
        guard isCurrent() else { return }
        var copy = result.profile
        guard accept(copy) else { return }
        do {
            let plan=result.automaticPlan(existing:try LocalJournal.read())
            if !plan.changes.isEmpty { _ = try LocalJournal.save(plan.rowsForSave()) }
            copy.acknowledge(plan)
            guard accept(copy) else {
                GameDiagnostics.shared.record(.accountImportFailed)
                message = "游戏库已更新，入库状态未保存。请重新进入账号页。"
                return
            }
            message = "本次读取 \(result.rows.count) 款 · 新增 \(plan.inserted) 款 · 更新 \(plan.updated) 款"
            if plan.conflicts>0 {message+=" · 跳过 \(plan.conflicts) 项冲突"}
            if let expected=result.expected,expected>result.rows.count {message+=" · 平台共 \(expected) 项，尚未读全"}
            else if plan.conflicts==0 {success(message)}
        } catch {
            GameDiagnostics.shared.record(.accountImportFailed)
            message = "已保存公开预览，游戏库写入未完成。请核对本机游戏或重试。"
        }
    }
    private var header:some View {
        Section {
            HStack(spacing:14) {
                PhotosPicker(selection:$photo,matching:.images) {
                    VStack {AccountBadge(profile:profile);Text("换头像").font(PlayLogUI.secondaryFont)}
                }.buttonStyle(.borderless)
                    .contextMenu {
                        if profile.portrait != nil {
                            Button("移除自选头像",systemImage:"person.crop.circle.badge.minus",role:.destructive) {
                                var copy=profile;copy.portrait=nil;accept(copy)
                            }
                        }
                    }
                VStack(alignment:.leading,spacing:4) {
                    Text(profile.display).font(PlayLogUI.sectionTitle)
                    Text(profile.site.rawValue+" · "+profile.alias).font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                    Text(profile.status).font(PlayLogUI.secondaryFont).foregroundStyle(profile.issue==nil ? Color.secondary : .orange)
                }
            }
            if let owner=profile.externalID {LabeledContent("玩家标识",value:owner)}
            if needsID && profile.externalID==nil {
                TextField(profile.site == .psn ? "PSN 在线 ID 或 PSNProfiles 链接" : "Xbox 玩家代号或主页链接",text:$player)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            TextField("为这个账号起个昵称",text:$nickname)
            Picker("账号地区（自填）",selection:$region) {
                Text("未提供").tag("")
                ForEach(BrowserProfile.regions,id:\.self){Text($0).tag($0)}
            }
            Button("保存昵称与资料") {details()}
        }
    }
    private var actions:some View {
        Section {
            if profile.library.isEmpty {
                Button {refreshAccount()} label:{
                    Label(profile.site == .steam ? "更新 Steam 游戏与商店":canReadPublic ? "更新公开游戏与时长":(profile.site == .psn ? "读取公开奖杯与游戏" :
                        (profile.site == .nintendo ? "登录 Nintendo 并读取购买记录" : (profile.site == .gog ? "登录 GOG 读取购买库":"打开网页并更新"))),systemImage:"arrow.clockwise")
                }.disabled(lookup != nil)
            }
            if canReadPublic && profile.site == .steam {
                Button {lookup=profile.externalID} label:{Label("仅更新公开游戏与时长",systemImage:"globe")}.disabled(lookup != nil)
            }
            if base==nil && profile.hasPublicRefresh {
                Toggle("自动更新公开游戏",isOn:Binding(get:{profile.publicRefreshEnabled},set:{ enabled in
                    guard !enabled || (!profile.needsPublicIdentity && profile.accessIssue?.requiresConfirmation != true) else {return}
                    var copy=profile;copy.automatic=enabled;accept(copy)
                })).disabled(profile.needsPublicIdentity || profile.accessIssue?.requiresConfirmation == true)
                    .accessibilityIdentifier("account.public.automatic")
                if profile.needsPublicIdentity {
                    Label("GOG 尚未返回玩家编号，请手动更新公开游戏",systemImage:"person.crop.circle.badge.questionmark")
                        .foregroundStyle(.secondary).font(PlayLogUI.bodyFont)
                } else if profile.accessIssue?.requiresConfirmation == true {
                    Label("请先手动更新并核对玩家，再重新开启",systemImage:"lock.circle")
                        .foregroundStyle(.orange).font(PlayLogUI.bodyFont)
                } else if profile.publicRefreshEnabled {
                    GamePublicStatusLabel(account:profile).font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if profile.site == .psn {Text("打开网页时，玩家 ID 会发送给第三方 PSNProfiles。仅可读取其公开展示的数据。")}
        }
    }
    @AppStorage private var grid:Bool
    @State private var ordering="时长"
    @State private var value=AccountValue()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var matchingArt=false
    @Environment(\.scenePhase) private var scene
    @MainActor private func fillCatalogueArtwork() async {
        // Restored accounts still need a fresh local read. Opening a detail
        // page must not override that consent boundary or the automatic checks switch.
        guard base == nil, !web, scene == .active, !matchingArt,
              automaticAllowed, profile.mayAutoMatchCatalogue else {return}
        guard ledgerIsCurrent() else {GameDiagnostics.shared.record(.accountChanged);return}
        let candidates=profile.catalogueCandidates()
        guard !candidates.isEmpty else {return}
        let read=profile.lastRead
        matchingArt=true
        var failures=0
        var changed=false
        defer {matchingArt=false;if changed {plan=nil;comparison+=1}}
        // Match exact, unique local Steam titles first. Avoid disclosing
        // game names when this device already has a safe link.
        let local=(try? LocalJournal.read()) ?? []
        let matches=await Task.detached(priority:.utility) {EpicCoverIndex(local)}.value
        let priority=candidates.sorted { a,b in
            if a.cover.isEmpty != b.cover.isEmpty {return a.cover.isEmpty}
            return (a.minutes ?? 0) > (b.minutes ?? 0)
        }
        let matched=priority.filter{matches.id($0) != nil}
        let pending=priority.filter{matches.id($0)==nil}
        let work=matched+pending
        var start=0
        while start<work.count {
            guard !Task.isCancelled,!web,scene == .active,profile.lastRead==read,
                  automaticAllowed,profile.mayAutoMatchCatalogue else {return}
            let generation=profileGeneration
            let stop=start<matched.count ? min(start+40,matched.count):min(start+3,work.count)
            let batch=Array(work[start..<stop])
            let results=await EpicCoverIndex.resolve(batch,using:matches)
            guard !Task.isCancelled,!web,scene == .active,profile.lastRead==read,
                  automaticAllowed,profile.mayAutoMatchCatalogue,generation==profileGeneration,
                  ledgerIsCurrent() else {return}
            if results.isEmpty {
                failures+=1
                if failures>=3 {GameDiagnostics.shared.record(.catalogueUnavailable);return}
            } else {
                var copy=profile
                do {
                    var edits=[Session]()
                    let journal=try LocalJournal.read()
                    for r in results {
                        try copy.completeCatalogue(r.game,steamID:r.id,artwork:r.image,nativeArtwork:r.native,steamTitle:r.name)
                        edits+=copy.catalogueArtwork(existing:journal,product:r.game.id)
                    }
                    guard accept(copy,compare:false) else {GameDiagnostics.shared.record(.accountChanged);return}
                    changed=true
                    if !edits.isEmpty {_ = try LocalJournal.save(edits)}
                    failures=0
                } catch {GameDiagnostics.shared.record(.accountImportFailed);return}
            }
            start=stop
            if start>matched.count {do {try await Task.sleep(for:.milliseconds(650))}catch{return}}
        }
    }
    @State private var selectingGames=false
    @State private var selectedGame:Candidate?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var widthClass
    private var showingGrid:Bool {grid && !textSize.isAccessibilitySize}
    private var results:[Candidate] {AccountLibraryQuery.ordered(filtered,by:ordering)}
    private func choose(_ game:Candidate) {
        var copy=profile;var ids=copy.checked
        if !ids.insert(game.id).inserted {ids.remove(game.id)}
        copy.selectedIDs=ids;accept(copy)
    }
    private var libraryControls:some View {
        VStack(spacing:PlayLogUI.small) {
            AccountLibraryToolbar(count:filtered.count,total:displayLibrary.filter(AccountLibraryOverview.included).count,
                                  search:$search,timeFilter:$timeFilter,ordering:$ordering,grid:$grid,
                                  selectGames:selectingGames ? nil : {selectingGames=true},site:profile.site)
            if selectingGames {
                HStack {
                    Button("完成选择") {selectingGames=false}
                    Spacer()
                    Button("全选当前结果") {
                        var copy=profile;copy.selectedIDs=copy.checked.union(filtered.map(\.id));accept(copy)
                    }
                    Button("清空") {var copy=profile;copy.selectedIDs=[];accept(copy)}
                }.font(.subheadline.weight(.medium))
            }
        }.buttonStyle(.borderless)
    }
    private var collection:some View {
        let items=results
        let longest=items.compactMap{ShelfReading.value(ordering,minutes:$0.minutes,recent:$0.fortnight,game:$0)}.max() ?? 0
        let expanded=selectingGames || filtering
        let columnCount=GameShelfDensity.columns(grid:showingGrid,portrait:true,regular:widthClass == .regular,accessibility:textSize.isAccessibilitySize)
        let visible=expanded ? items : Array(items.prefix(showingGrid ? 3*columnCount : 6))
        let columns=Array(repeating:GridItem(.flexible(),spacing:PlayLogUI.tight),count:columnCount)
        return LazyVGrid(columns:columns,spacing:showingGrid ? PlayLogUI.tight:PlayLogUI.standard){
            ForEach(visible) { game in
                Button {
                    if selectingGames {choose(game)} else {selectedGame=profile.library.first{$0.id==game.id}}
                } label:{
                    AccountGameTile(game:game,site:profile.site,grid:showingGrid,maxMinutes:longest,ordering:ordering,showAchievementBadge:!selectingGames)
                        .overlay(alignment:.topTrailing) {
                            if selectingGames {
                                Image(systemName:profile.checked.contains(game.id) ? "checkmark.circle.fill":"circle")
                                    .symbolRenderingMode(.palette).foregroundStyle(.white,profile.site.ink)
                                    .font(.title2).background(.black.opacity(0.55),in:Circle()).padding(5)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).contextMenu {
                    Button(profile.checked.contains(game.id) ? "取消选择":"选择入库"){choose(game)}
                    if profile.site.console {Button("编辑"){editingGame=game}}
                }
            }
            if items.isEmpty {Text("没有匹配的游戏").font(.footnote).foregroundStyle(.secondary)}
        }
    }
    private var dashboard:some View {
        let overview=AccountLibraryOverview(playback.map{profile.library.map($0.displayed)} ?? profile.library)
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:PlayLogUI.standard) {
                PlayerBanner(profile,value:value,playback:playback)
                if base == nil && (plan != nil || compareFailed) { importSummary }
                if lookup != nil {HStack {ProgressView();Text("正在读取公开游戏库");Spacer();Button("停止"){lookup=nil;publicAssociation=nil}}.font(PlayLogUI.secondaryFont)}
                if !message.isEmpty {Text(message).font(.footnote).foregroundStyle(.secondary)}
                if let issue=profile.issue,issue != profile.status,message.isEmpty {
                    Label(issue,systemImage:"exclamationmark.triangle").font(PlayLogUI.secondaryFont).foregroundStyle(.orange)
                }
                if profile.site == .steam && canReadPublic && profile.issue != nil {
                    Button {openWeb()} label:{Label("通过 Steam 登录更新",systemImage:"person.crop.circle.badge.checkmark")}
                        .disabled(lookup != nil)
                }
                if profile.site == .psn {Text("更新会将此 ID 发送给第三方 PSNProfiles。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
                let extras=profile.library.filter{$0.productKind=="dlc" || $0.productKind=="other"}
                if !extras.isEmpty {
                    NavigationLink {
                        List(extras) { game in
                            NavigationLink {
                                PlayerGamePage(profile:profile,game:game,local:base==nil) {candidate in
                                    match([candidate.id:candidate.cover])
                                }
                            } label:{
                                HStack {
                                    game.artwork(profile.site).frame(width:80,height:45).clipShape(.rect(cornerRadius:PlayLogUI.coverRadius))
                                    Text(game.displayTitle)
                                    Spacer()
                                    Text(game.productKind=="dlc" ? "DLC":"其他").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                                }
                            }
                        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"扩展与其他商品"))
                    } label:{PlayLogDisclosureRow(title:"扩展与其他商品",symbol:"square.on.square",detail:"\(extras.count) 项")}.buttonStyle(.plain)
                }
                libraryControls
                collection.animation(reduced ? nil:.snappy,value:showingGrid)
                if !filtering && !selectingGames && !overview.games.isEmpty {
                    NavigationLink {
                        AccountFullLibraryPage(profile:$profile,playback:playback,grid:$grid,local:base==nil,update:{candidate in
                            match([candidate.id:candidate.cover])
                        })
                    } label:{
                        HStack(spacing:5) {
                            Text("全部游戏")
                            Image(systemName:"chevron.right").font(.caption2.bold())
                        }.font(PlayLogUI.bodyFont).frame(maxWidth:.infinity,minHeight:44)
                            .background(.white.opacity(0.065),in:.rect(cornerRadius:PlayLogUI.compactRadius))
                    }.buttonStyle(.plain).accessibilityIdentifier("account.games.expand")
                }
                if !overview.games.isEmpty && !filtering && !selectingGames {
                    AccountTimeDistribution(overview:overview,value:value)
                    NavigationLink {
                        AccountAchievementList(profile: profile, local: base == nil, update: { candidate in
                            match([candidate.id:candidate.cover])
                        })
                    } label: {
                        VStack(alignment:.leading,spacing:8) {
                            AccountAchievementSummary(overview:overview,site:profile.site)
                            HStack {
                                Spacer()
                                Text(profile.site == .psn ? "全部奖杯":"全部成就")
                                Image(systemName:"chevron.right").font(PlayLogUI.noteFont)
                                Spacer()
                            }.font(.caption.bold()).foregroundStyle(.secondary).frame(minHeight:32)
                        }.padding(12).background(.white.opacity(0.05),in:.rect(cornerRadius:7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("account.achievements.all")
                }
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.bottom,PlayLogUI.section)
        }.background {
            ZStack {
                Color(red:0.065,green:0.087,blue:0.14)
                LinearGradient(colors:[profile.site.ink.opacity(0.22),.clear],startPoint:.top,endPoint:.center)
            }.ignoresSafeArea()
        }
        .modifier(LoadAccountValue(profile:profile,value:$value,matching:matchingArt))
        .environment(\.colorScheme,.dark)
        .toolbarColorScheme(.dark,for:.navigationBar)
        .safeAreaInset(edge:.bottom) {
            if base==nil && selectingGames {
                Button("核对入库 · \(profile.checked.count)") {reviewImport()}
                    .buttonStyle(.borderedProminent)
                    .disabled(plan?.changes.isEmpty != false || plan?.conflicts != 0)
                    .frame(maxWidth:.infinity).padding(10).modifier(PlayLogActionSurface())
            }
        }
    }
    @ViewBuilder private var importSummary:some View {
        if let plan {
            if plan.conflicts>0 || (!selectingGames && !plan.changes.isEmpty) {
                ImportSummary(plan:plan,selected:profile.checked.count,site:profile.site,review:reviewImport)
            }
        } else if compareFailed {
            Button("本机游戏库暂不可读取，点此重试") {comparison+=1}
        } else { GameLoadingLine("正在核对游戏库") }
    }
    @MainActor private func compareLibrary() async {
        guard base==nil,!profile.library.isEmpty else {return}
        let snapshot=profile, generation=comparison
        compareFailed=false
        do {
            let value=try await Task.detached(priority:.userInitiated) {
                let rows=try LocalJournal.read()
                return (snapshot.importPlan(existing:rows),AccountPlayback(snapshot,rows:rows))
            }.value
            guard !Task.isCancelled,generation==comparison else {return}
            plan=value.0
            playback=value.1
        } catch {
            guard !Task.isCancelled,generation==comparison else {return}
            compareFailed=true
        }
    }
    private func reviewImport() {
        guard let plan else {comparison+=1;return}
        if plan.conflicts>0 {message="本机有重复或冲突的商品标识，已停止写入。";return}
        if plan.changes.isEmpty {selectingGames=false;return}
        confirm=true
    }
    private func commitImport(onlyArt:Bool) {
        guard base==nil,let plan,plan.conflicts==0 else {return}
        do {
            guard ledgerIsCurrent() else {
                GameDiagnostics.shared.record(.accountChanged)
                message="账号已变化，游戏库未写入。请重新进入账号后核对。"
                self.plan=nil
                return
            }
            let current=profile.importPlan(existing:try LocalJournal.read())
            guard current==plan else {
                self.plan=current
                message="本机游戏库已变化，请重新核对。"
                return
            }
            let rows=onlyArt ? current.artworkOnly : current.rowsForSave()
            guard !rows.isEmpty else {return}
            _=try LocalJournal.save(rows)
            var copy=profile;copy.acknowledge(current,onlyArt:onlyArt)
            if accept(copy) {
                success(onlyArt ? "已更新 \(rows.count) 张封面" : "已保存 \(rows.count) 款游戏")
                selectingGames=false
            } else {
                message="游戏已写入，入库时间未能保存。请重新进入账号。"
                self.plan=nil;comparison+=1
            }
        } catch {message="写入游戏库失败，账号预览已保留。"}
    }
    private func match(_ art:[String:String])->Bool {
        var copy=profile
        do {
            guard art.values.allSatisfy({GameImages.steamID($0) != nil}) else {throw LedgerError.invalid}
            try copy.matchCovers(art)
            guard accept(copy) else {return false}
            success("封面已保存")
            return true
        } catch {message="无法保存所选封面。";return false}
    }
    private var manualEntry:some View {
        Button {editingGame=Candidate(title:"",appId:"",cover:"")} label:{
            Label("从截图识别或手动补充",systemImage:"text.viewfinder")
        }.disabled(needsID && profile.externalID==nil).accessibilityIdentifier("account.manual")
    }

    private var management:some View {
        List {
            header.disabled(lookup != nil)
            if profile.site == .epic {
                Section("游戏封面") {
                    Toggle("显示没有封面的游戏",isOn:$includeMissing).accessibilityIdentifier("epic.showUncovered")
                }
            }
            if !profile.library.isEmpty {
                Section {
                    NavigationLink {BattleCardSettings(profile:profile)} label:{
                        Label("战绩卡管理",systemImage:"rectangle.grid.1x2")
                    }.accessibilityIdentifier("account.cards")
                }
            }
            if !sources.isEmpty {
                Section("导入详情") {
                    ForEach(sources) { source in
                        LabeledContent(source.displayType,value:"\(source.games) 款")
                        if source.synced>0 {
                            LabeledContent("最近入库",value:Date(timeIntervalSince1970:Double(source.synced)).formatted())
                        }
                    }
                }
            }
            if !profile.library.isEmpty {publicLookup}
            if !message.isEmpty {Text(message).font(.footnote)}
            if !profile.library.isEmpty && canReadPublic {actions}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"账号设置"))
    }

    private var emptyAccount:some View {
        List {
            Section {
                PlayerBanner(profile).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            if needsID && profile.externalID==nil {
                Section("玩家标识") {
                    TextField(profile.site == .psn ? "PSN 在线 ID 或主页链接":"Xbox 玩家代号或主页链接",text:$player)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            if profile.site.console && base==nil {Section {manualEntry}}
            publicLookup
            if !message.isEmpty {Text(message).font(.footnote)}
            actions
        }.modifier(PlayLogListChrome())
    }

    var body:some View {
        Group {
            if profile.library.isEmpty {emptyAccount}
            else {dashboard}
        }.modifier(PlayLogPageChrome(title:profile.alias))
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                if !alternatives.isEmpty {
                    Menu {
                        ForEach(alternatives) { item in
                            Button(item.bannerTitle+" · "+item.alias) {switchTo(item)}
                        }
                    } label:{Label("切换账号",systemImage:"person.2")}
                    .disabled(lookup != nil || selectingGames || matchingArt)
                }
                if !profile.library.isEmpty {
                    if profile.site.console && base==nil {
                        Button {editingGame=Candidate(title:"",appId:"",cover:"")} label:{
                            Label("截图或补录",systemImage:"text.viewfinder")
                        }.accessibilityIdentifier("account.manual")
                    }
                    Button {refreshAccount()} label:{
                        Label(profile.accessIssue == .signIn ? "重新登录":"更新游戏",systemImage:"arrow.clockwise")
                    }.disabled(lookup != nil).accessibilityIdentifier("account.refresh")
                }
                NavigationLink {management} label:{Label("账号设置",systemImage:"slider.horizontal.3")}
                    .accessibilityIdentifier("account.manage")
            }
        }
        .navigationDestination(isPresented:Binding(get:{selectedGame != nil},set:{if !$0 {selectedGame=nil}})) {
            if let game=selectedGame {
                PlayerGamePage(profile:profile,game:game,local:base==nil) { candidate in
                    match([candidate.id:candidate.cover])
                }.toolbar(.hidden,for:.tabBar)
            }
        }
        .fullScreenCover(isPresented:$web) {
            if profile.site == .steam {
                NavigationStack {
                    SteamLoginSession(profile:profile,local:base==nil,isCurrent:ledgerIsCurrent,save:{accept($0)})
                }.id(profile.id)
            } else {
                LoginSheet(profile:profile,base:base,key:key,isCurrent:ledgerIsCurrent,save:{accept($0)}).id(profile.id)
            }
        }
        .sheet(item:$editingGame) { game in
            ConsoleEntry(game:game,site:profile.site) { entry in
                var copy=profile
                do { try copy.receive([entry]);return accept(copy) }
                catch {return false}
            }
        }
        .alert("关联已有 \(profile.site.rawValue) 账号？",isPresented:$askPublicAssociation) {
            Button("确认是同一个玩家") {lookup=publicAssociation}
            Button("取消",role:.cancel){publicAssociation=nil}
        } message:{Text("将按平台游戏 ID 补充此账号已有游戏和公开时长。不同玩家请新建账号；不会清空历史记录。")}
        .alert("更新 \(profile.alias) 的本机游戏库？",isPresented:$confirm) {
            Button("保存已选变更") {commitImport(onlyArt:false)}
            if let plan,plan.covers>0 {
                Button("仅更新 \(plan.covers) 张封面") {commitImport(onlyArt:true)}
            }
            Button("取消",role:.cancel){}
        } message:{ Text((plan?.summary ?? "")+"。不删除旧游戏，不改动游玩场次。") }
        .task(id:receipt) {
            guard let receipt else {return}
            do {try await Task.sleep(for:.seconds(3))}catch{return}
            guard !Task.isCancelled,self.receipt==receipt else {return}
            if message==receipt {message=""}
            self.receipt=nil
        }
        .task(id:comparison) {await compareLibrary()}
        .task(id:[String(web),String(automaticAllowed),String(describing:scene),profile.lastRead.map{String($0.timeIntervalSince1970)} ?? ""]) {
            while matchingArt && !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(100))}catch{return}
            }
            guard !Task.isCancelled else {return}
            await fillCatalogueArtwork()
        }
        .task(id:lookup) {await checkPublic()}
        .onChange(of: scene) { _, phase in
            if phase == .active && base==nil {
                GamePublicRunner.shared.register(viewer,editing:true)
                if !ledgerIsCurrent() {message="另一窗口已更新账号。请返回重新进入，原记录保留。"}
            } else {GamePublicRunner.shared.unregister(viewer)}
            if phase != .active && lookup != nil {
                lookup = nil
                publicAssociation = nil
                message = "已暂停公开读取，可重新更新。"
            }
        }
        .task(id:photo) {
            guard let photo else {return}
            do {
                guard let data=try await photo.loadTransferable(type:Data.self),data.count<=20_000_000,
                      let image=UIImage(data:data),!Task.isCancelled else {throw LedgerError.invalid}
                let size=CGSize(width:96,height:96)
                let picture=UIGraphicsImageRenderer(size:size).image { _ in image.draw(in:CGRect(origin:.zero,size:size)) }
                var copy=profile;copy.portrait=picture.jpegData(compressionQuality:0.8)
                accept(copy)
            } catch {message="请换用小于 20 MB 的照片。"}
        }
    }
}

private struct ConsoleEntry:View {
    @Environment(\.dismiss) private var dismiss
    let game:Candidate
    let site:LibrarySite
    let submit:(Candidate)->Bool
    @State private var title=""
    @State private var minutes=""
    @State private var earned=""
    @State private var total=""
    @State private var price=""
    @State private var tiers=["","","",""]
    @State private var score=""
    @State private var maxScore=""
    @State private var image:PhotosPickerItem?
    @State private var lines:[String]=[]
    @State private var error=""
    @State private var scanning=false

    private static func recognize(_ data:Data) async throws -> [String] {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages=["zh-Hans","en-US","ja-JP"]
        try VNImageRequestHandler(data:data,options:[:]).perform([request])
        return (request.results ?? []).prefix(100).compactMap{$0.topCandidates(1).first?.string}
    }
    private func save() {
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, [minutes,earned,total].allSatisfy({$0.isEmpty || Int($0) != nil}) else {error="请核对游戏名和数字";return}
        let digest=SHA256.hash(data:Data(name.lowercased().utf8)).map{String(format:"%02x",$0)}.joined()
        var updated=Candidate(title:name,appId:game.id.isEmpty ? "manual-"+digest:game.id,cover:game.cover,
                              minutes:Int(minutes),earned:Int(earned),total:Int(total))
        if !price.isEmpty {
            let raw=price.replacingOccurrences(of:",",with:".")
            guard raw.range(of:"^[0-9]{1,7}([.][0-9]{1,2})?$",options:.regularExpression) != nil,
                  let amount=Decimal(string:raw,locale:Locale(identifier:"en_US_POSIX")),amount<=1000000 else {
                error="请输入有效的人民币标价";return
            }
            updated.listCNY=NSDecimalNumber(decimal:amount*100).intValue
        }
        if site == .psn,tiers.contains(where:{!$0.isEmpty}) {
            let counts=tiers.compactMap{Int($0)}
            guard counts.count==4,counts.allSatisfy({(0...100000).contains($0)}) else {
                error="请填全四种奖杯的数量，未获得填 0";return
            }
            let sum=counts.reduce(0,+)
            guard updated.earned==nil || updated.earned==sum else {error="奖杯分项和已获得数量不一致";return}
            updated.earned=sum;updated.trophyTiers=counts
        }
        if site == .xbox {
            guard [score,maxScore].allSatisfy({$0.isEmpty || Int($0) != nil}) else {error="请核对成就点数";return}
            updated.points=Int(score);updated.maxPoints=Int(maxScore)
        }
        updated.productKind=game.productKind
        updated.fortnight=game.fortnight
        guard updated.valid,submit(updated) else { error="无法保存，请检查数据和已解锁数量。";return }
        dismiss()
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection:$image,matching:.images) {Label("选取游戏或成就截图",systemImage:"photo")}
                    if scanning {ProgressView()}
                    ForEach(Array(lines.enumerated()),id:\.offset) { _,line in
                        Button(line) {
                            if let range=line.range(of:#"\d+\s*/\s*\d+"#,options:.regularExpression),site != .nintendo {
                                let parts=line[range].replacingOccurrences(of:" ",with:"").split(separator:"/")
                                earned=String(parts[0]);total=String(parts[1])
                            } else {title=line}
                        }
                    }
                } footer:{Text("截图只在本机识别。点游戏名或 12/30 形式的进度填入下方，核对后保存。")}
                Section("核对数据") {
                    TextField("游戏名称",text:$title).accessibilityIdentifier("console.title")
                    TextField("累计分钟（可选）",text:$minutes).keyboardType(.numberPad).accessibilityIdentifier("console.minutes")
                    if site != .nintendo {
                        TextField(site == .psn ? "已获得奖杯":"已解锁成就",text:$earned).keyboardType(.numberPad)
                        TextField("总数",text:$total).keyboardType(.numberPad)
                    }
                    TextField("游戏标价（人民币，可选）",text:$price).keyboardType(.decimalPad)
                    if site == .psn {
                        DisclosureGroup("奖杯分项") {
                            ForEach(0..<4,id:\.self) { index in
                                TextField(["白金","金","银","铜"][index],text:$tiers[index]).keyboardType(.numberPad)
                            }
                        }
                    } else if site == .xbox {
                        TextField("已获成就点数",text:$score).keyboardType(.numberPad)
                        TextField("全部成就点数",text:$maxScore).keyboardType(.numberPad)
                    }
                    if !error.isEmpty {Text(error).foregroundStyle(.orange)}
                }
            }.navigationTitle(site.rawValue).toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction) {Button("保存"){save()}.accessibilityIdentifier("console.save")}
            }.onAppear {
                title=game.title;minutes=game.minutes.map(String.init) ?? ""
                if let cents=game.listCNY {price=String(format:"%.2f",Double(cents)/100)}
                if let existing=game.trophyTiers,existing.count==4 {tiers=existing.map{String($0)}}
                score=game.points.map(String.init) ?? "";maxScore=game.maxPoints.map(String.init) ?? ""
                earned=game.earned.map(String.init) ?? "";total=game.total.map(String.init) ?? ""
            }.task(id:image) {
                guard let image else {return}
                scanning=true;defer {scanning=false}
                do {
                    guard let data=try await image.loadTransferable(type:Data.self),data.count<=20_000_000 else {throw LedgerError.invalid}
                    let result=try await Self.recognize(data)
                    guard !Task.isCancelled else {return}
                    lines=result;error=result.isEmpty ? "未识别到文字，可手动填写。" : ""
                } catch {self.error="图片无法读取，请换一张截图。"}
            }
        }
    }
}

struct ImportSummary:View {
    let plan:AccountImport
    let selected:Int
    let site:LibrarySite
    let review:()->Void
    private var pending:String {
        var counts=[String]()
        if plan.inserted>0 {counts.append("新增 \(plan.inserted) 款")}
        if plan.updated>0 {counts.append("更新 \(plan.updated) 款")}
        return counts.joined(separator:" · ")
    }
    var body:some View {
        if plan.conflicts>0 {
            Label("\(plan.conflicts) 项标识冲突，已暂停写入",systemImage:"exclamationmark.triangle")
                .foregroundStyle(.orange).font(.footnote)
        } else if !plan.changes.isEmpty {
            Button(action:review) {
                ViewThatFits(in:.horizontal) {
                    HStack {
                        Label("核对入库",systemImage:"tray.and.arrow.down").fixedSize()
                        Spacer()
                        Text(pending).font(PlayLogUI.secondaryFont).fixedSize()
                    }
                    VStack(alignment:.leading,spacing:4) {
                        Label("核对入库",systemImage:"tray.and.arrow.down")
                        Text(pending).font(PlayLogUI.secondaryFont).fixedSize(horizontal:false,vertical:true)
                    }
                }.font(PlayLogUI.itemTitle).frame(maxWidth:.infinity,minHeight:34)
            }.buttonStyle(.glass).tint(site.ink)
                .accessibilityValue("已选 \(selected) 款").accessibilityIdentifier("account.review")
        }
    }
}
