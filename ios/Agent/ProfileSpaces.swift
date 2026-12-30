import SwiftUI

private enum ComputerLibraryKey:EnvironmentKey {
    static let defaultValue=ComputerSnapshot()
}
extension EnvironmentValues {
    var computerLibrary:ComputerSnapshot {
        get {self[ComputerLibraryKey.self]}
        set {self[ComputerLibraryKey.self]=newValue}
    }
}

enum ProfileSpace:String,CaseIterable {
    case combined, platform, computer
    var icon:String {
        switch self {
        case .combined: return "square.stack.3d.up.fill"
        case .platform: return "gamecontroller.fill"
        case .computer: return "desktopcomputer"
        }
    }
    var title:String {
        switch self {
        case .combined: return "全部游戏"
        case .platform: return "平台游戏"
        case .computer: return "本地游戏"
        }
    }
}

struct ProfileSpaceMenu:View {
    @Binding var selection:ProfileSpace
    var body:some View {
        Menu {
            Picker("查看范围",selection:$selection) {
                ForEach(ProfileSpace.allCases,id:\.self) { space in
                    Label(space.title,systemImage:space.icon).tag(space)
                }
            }.pickerStyle(.inline)
        } label:{
            HStack(spacing:5) {
                Image(systemName:selection.icon).font(.subheadline.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text("我的").font(.headline).foregroundStyle(.primary)
            }.frame(minWidth:72,minHeight:44).contentShape(Rectangle())
        }.menuIndicator(.hidden).accessibilityLabel("我的").accessibilityValue(selection.title)
            .accessibilityHint("切换平台、本地或全部游戏")
            .accessibilityIdentifier("profile.space")
    }
}

extension Notification.Name {
    static let computerVaultChanged=Self("playlog.computerVaultChanged")
}

private struct CollectionSearch:View {
    @Binding var query:String
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索游戏",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button {query=""} label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("清空")
            }
        }.font(.subheadline).padding(.horizontal,12).frame(minHeight:40).glassEffect()
    }
}

private struct CollectionRow:View {
    let item:GameEditionSet
    let ledger:GamePurchases?
    @Environment(\.dynamicTypeSize) private var size

    private var platformTime:String? {
        guard let minutes=item.online.compactMap(\.minutes).max(),minutes>=0 else {return nil}
        let label=item.online.count>1 ? "平台最长":"平台"
        return label+" "+shelfHours(minutes)
    }
    private var localTime:String? {
        let values=item.local.compactMap(\.totalMS)
        guard !values.isEmpty else {return nil}
        let label=values.count==item.local.count ? "本地":"本地已知"
        return label+" "+computerHours(values.reduce(0,ComputerPeriod.sum))
    }
    var body:some View {
        let times=[platformTime,localTime].compactMap{$0}.joined(separator:"  ·  ")
        HStack(spacing:12) {
            Group {
                if let platform=item.online.first {HomeCover(row:platform)}
                else if let game=item.local.first {ComputerArt(item:game)}
            }.frame(width:size.isAccessibilitySize ? 72:104,height:58)
             .clipShape(.rect(cornerRadius:PlayLogUI.compactRadius))
            VStack(alignment:.leading,spacing:5) {
                Text(item.title).font(PlayLogUI.itemTitle).lineLimit(size.isAccessibilitySize ? nil:2)
                HStack(spacing:6) {
                    Text(item.sources).font(.caption).foregroundStyle(.secondary)
                    if item.count>1 {
                        Text("\(item.count) 个版本").font(.caption2.bold()).foregroundStyle(.tint)
                            .padding(.horizontal,6).padding(.vertical,3).background(.tint.opacity(0.09),in:.capsule)
                    }
                }
                if let ledger {
                    let labels=Set(item.online.map { row in
                        ledger.source(row.id)+(ledger.amounts[row.id].map{" · "+computerMoney($0)} ?? "")
                    }).subtracting(["平台库"])
                    if !labels.isEmpty {
                        Text(labels.sorted().joined(separator:" · ")).font(.caption2.weight(.medium)).foregroundStyle(.tint)
                    }
                }
                if !times.isEmpty {Text(times).font(PlayLogUI.columnFont).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
        }.padding(.vertical,4).contentShape(Rectangle()).accessibilityElement(children:.combine)
    }
}

// Kept separate from the read-only Agent ledger and keyed by source, even for
// two versions with identical titles. Never decode an error as an empty note.
struct ComputerNoteEditor:View {
    let device:String,game:AgentGame
    @Environment(\.dismiss) private var dismiss
    @State private var draft=""
    @State private var error=""
    @State private var initial:String?
    private var file:URL {
        let key=agentHash(Data((device+":"+game.id).utf8))
        return URL.applicationSupportDirectory.appending(path:"PlayLogComputerNotes").appending(path:key+".txt")
    }
    private var note:ComputerNoteFile {ComputerNoteFile(url:file)}
    private func save() {
        do {
            guard let initial else {return}
            try note.save(draft,expecting:initial)
            dismiss()
        } catch TransferFailure.changedFile {error="手记已发生变化，请重新打开"}
        catch TransferFailure.large {error="手记超过 1 MB"}
        catch {self.error="无法保存，内容已留在编辑框中"}
    }
    var body:some View {
        Form {
            Section(game.title) {
                TextEditor(text:$draft).frame(minHeight:220).disabled(initial==nil).accessibilityLabel("游戏感想")
                if !error.isEmpty {Text(error).foregroundStyle(.red)}
            }
        }.modifier(PlayLogPageChrome(title:"本机手记"))
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("保存"){save()}.disabled(initial==nil || initial==draft)
            }
        }.task {
            guard initial==nil else {return}
            do {draft=try note.read();initial=draft} catch {self.error="无法读取原手记，已暂停编辑"}
        }
    }
}

struct CombinedCollection:View {
    let context:GameContext
    let games:[ComputerGame]
    let groups:[GameGroup]
    let ledgerScope:String?
    @AppStorage private var mappings:Data
    @State private var ledger:GamePurchases?
    @State private var readFailed=false
    init(context:GameContext,games:[ComputerGame],groups:[GameGroup],ledgerScope:String?) {
        self.context=context; self.games=games; self.groups=groups; self.ledgerScope=ledgerScope
        let key=agentHash(Data((ledgerScope ?? "unavailable").utf8))
        _mappings=AppStorage(wrappedValue:Data(),"playlog.pc.editions."+key)
    }
    @State private var query=""
    @State private var scope=EditionScope.all
    @State private var loaded:Input?
    @State private var catalogue=[GameEditionSet]()
    var body:some View {
        let request=Input(rows:context.rows,groups:groups,choices:mappings)
        let works=loaded==request ? catalogue:[]
        let filtered=works.filter { work in
            guard scope.includes(work) else {return false}
            if query.isEmpty || work.title.localizedStandardContains(query) {return true}
            return work.local.contains{$0.game.title.localizedStandardContains(query)}
                || work.online.contains{$0.title.localizedStandardContains(query)}
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:10) {
                let online=works.reduce(0){$0+$1.online.count}
                ProfileBanner(values:[("游戏作品",String(works.count)),("平台版本",String(online)),("本地版本",String(games.count))]) {
                    Label("全部游戏",systemImage:ProfileSpace.combined.icon)
                } art:{
                    if let game=works.first?.online.first {
                        GameCover(title:game.title,source:game.cover ?? "",steam:game.platform=="Steam" ? Int(game.appId ?? ""):nil,
                                  shape:.hero,placeholderTitle:false)
                    } else if let game=works.first?.local.first {ComputerArt(item:game,hero:true)}
                }.accessibilityIdentifier("combined.summary")
                Picker("版本范围",selection:$scope) {
                    ForEach(EditionScope.allCases,id:\.self) { tab in
                        Text(tab.rawValue).tag(tab).accessibilityIdentifier(tab.rawValue)
                    }
                }.pickerStyle(.segmented).frame(minHeight:44)
                CollectionSearch(query:$query)
                if readFailed {Label("获取方式读取失败",systemImage:"exclamationmark.triangle").font(.footnote)}
                if !mappings.isEmpty && request.overrides==nil {Text("关联记录无法读取，本地版本已暂时分开显示").font(.footnote)}
                if loaded != request {ProgressView().frame(maxWidth:.infinity)}
                else if filtered.isEmpty {GameStateView(catalogue.isEmpty ? "暂无游戏":"没有匹配的游戏",systemImage:"books.vertical")}
                ForEach(filtered) { item in
                    PlayLogRootLink {
                        EditionsDestination(item:item,context:context,ledgerScope:ledgerScope)
                    } label:{
                        CollectionRow(item:item,ledger:ledger)
                    }.buttonStyle(.plain).accessibilityIdentifier("combined.work")
                }
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.vertical,8)
        }.scrollDismissesKeyboard(.interactively)
        .toolbar {
            if !games.isEmpty && ledgerScope != nil {
                ToolbarItem(placement:.topBarLeading) {
                    PlayLogRootLink {
                        ComputerMatchList(games:games,rows:context.rows,data:$mappings)
                    } label:{Label("本地版本关联",systemImage:"link")}
                    .accessibilityIdentifier("combined.links")
                }
            }
        }
        .task(id:ledgerScope) {
            ledger=nil;readFailed=false
            guard let ledgerScope else {return}
            do {
                let saved=try await GamePurchases.local(ledgerScope)
                if !Task.isCancelled {ledger=saved}
            } catch {if !Task.isCancelled {readFailed=true}}
        }
        .task(id:request) {
            let entries=context.rows,links=groups,computer=games
            let list=await Task.detached(priority:.userInitiated) {
                GameEditionSet.catalogue(entries,groups:links,games:computer,choices:request.overrides ?? Dictionary(uniqueKeysWithValues:computer.map{($0.id,LocalEditionChoice.separate)}))
            }.value
            if !Task.isCancelled {catalogue=list;loaded=request}
        }
    }
    private struct Input:Equatable {
        let rows:[Session],groups:[GameGroup],choices:Data
        var overrides:[String:LocalEditionChoice]? {ComputerMatchList.decode(choices)}
    }
}

private struct EditionsDestination:View {
    let item:GameEditionSet
    let context:GameContext
    let ledgerScope:String?
    @EnvironmentObject private var personal:ComputerPersonal
    @State private var ledger:GamePurchases?
    var body:some View {
        content.task(id:ledgerScope) {
            ledger=nil
            guard let ledgerScope else {return}
            let value=try? await GamePurchases.local(ledgerScope)
            if !Task.isCancelled {ledger=value}
        }
    }
    @ViewBuilder private var content:some View {
        if item.count==1,let version=item.online.first {
            HomeGameDetail(row:version,context:context,ledger:ledger,work:item.count==1 ? item:nil)
        } else if item.count==1,let game=item.local.first {
            ComputerDetail(item:game)
        } else {
            List {
                Section {
                    NavigationLink {
                        ComputerTimeline(work:item)
                    } label:{Label("游玩时间线",systemImage:"clock.arrow.circlepath")}
                    .accessibilityIdentifier("combined.timeline")
                }
                if !item.online.isEmpty {
                    Section("平台版本") {
                        ForEach(item.online) { version in
                            NavigationLink {
                                HomeGameDetail(row:version,context:context,ledger:ledger,work:item.count==1 ? item:nil)
                            } label:{
                                VStack(alignment:.leading,spacing:5) {
                                    Text(version.title).font(.headline)
                                    if let ledger {
                                        let price=ledger.amounts[version.id].map{computerMoney($0)} ?? ""
                                        Text([ledger.source(version.id),price].filter{!$0.isEmpty}.joined(separator:" · "))
                                            .font(.caption.weight(.medium)).foregroundStyle(.tint)
                                    }
                                    Text([version.platform,version.account ?? ""].filter{!$0.isEmpty}.joined(separator:" · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !item.local.isEmpty {
                    Section("本地版本") {
                        ForEach(item.local) { version in
                            NavigationLink {
                                ComputerDetail(item:version)
                            } label:{
                                ComputerRecordRow(item:version,detail:computerHours(version.totalMS)+(personal.ratings[version.id].map{" · ★ \($0)/10"} ?? ""))
                            }
                        }
                    }
                }
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:item.title))
        }
    }
}

private struct ComputerMatchList:View {
    let games:[ComputerGame],rows:[Session]
    @Binding var data:Data
    @State private var query=""
    @State private var editing:ComputerGame?
    @State private var undo:(Data,Data)?
    @State private var failure=false

    nonisolated static func decode(_ data:Data)->[String:LocalEditionChoice]? {
        if data.isEmpty {return [:]}
        return try? JSONDecoder().decode([String:LocalEditionChoice].self,from:data)
    }

    private func choose(_ game:ComputerGame,_ choice:LocalEditionChoice?) {
        guard var map=Self.decode(data) else {failure=true;return}
        map[game.id]=choice
        guard let encoded=try? JSONEncoder().encode(map),encoded.count<=1_000_000 else {failure=true;return}
        undo=(data,encoded)
        data=encoded
        editing=nil
    }
    private func label(_ game:ComputerGame,_ choices:[String:LocalEditionChoice],_ products:[GroupMember:Session])->String {
        switch choices[game.id] {
        case nil:return "自动匹配"
        case .separate:return "单独显示"
        case .product(let product):return products[product]?.title ?? "关联版本不可见"
        }
    }
    var body:some View {
        let targets=ComputerMatchList.products(rows)
        let map=Self.decode(data)
        List {
            if let undo,undo.1==data {
                Button("撤销上次关联调整"){data=undo.0;self.undo=nil}
            }
            if let map {
                ForEach(games.filter{query.isEmpty || $0.game.title.localizedStandardContains(query)}) { game in
                    Button {editing=game} label:{
                        ComputerRecordRow(item:game,detail:label(game,map,targets))
                    }.buttonStyle(.plain)
                }
            } else {Text("无法读取已有版本关联")}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"本地版本关联"))
            .searchable(text:$query,prompt:"搜索本地游戏")
            .sheet(item:$editing) { game in
                ComputerMatchPicker(game:game,products:targets,current:map?[game.id]) { choice in choose(game,choice) }
                .alert("无法保存版本关联",isPresented:$failure){Button("好",role:.cancel){}}
            }
    }
    private static func products(_ rows:[Session])->[GroupMember:Session] {
        let identity=GameIdentity(rows)
        var targets=[GroupMember:Session]()
        for row in rows where row.kind=="library" && row.deleted != true {
            guard let raw=row.appId else {continue}
            let id=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !id.isEmpty else {continue}
            if let key=identity.member(row) {targets[key]=row}
        }
        return targets
    }
}

private struct ComputerMatchPicker:View {
    let game:ComputerGame
    let products:[GroupMember:Session]
    let current:LocalEditionChoice?
    let choose:(LocalEditionChoice?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var search=""
    var body:some View {
        let matches=products.keys.filter{key in
            search.isEmpty || key.appId==search || products[key]?.title.localizedStandardContains(search)==true
        }.sorted{(products[$0]?.title ?? "") < (products[$1]?.title ?? "")}
        NavigationStack {
            List {
                Section {
                    Button {choose(nil)} label:{Label("自动匹配",systemImage:current==nil ? "checkmark.circle.fill":"circle")}
                    Button {choose(.separate)} label:{Label("单独显示",systemImage:current == .separate ? "checkmark.circle.fill":"circle")}
                }
                Section("关联到平台游戏") {
                    ForEach(matches,id:\.self){ key in
                        if let row=products[key] {
                            Button {choose(.product(key))} label:{
                                HStack {
                                    VStack(alignment:.leading) {
                                        Text(row.title)
                                        Text(row.platform+" · "+key.appId).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if current == .product(key) {Image(systemName:"checkmark")}
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.searchable(text:$search,prompt:"游戏名或商品编号")
                .navigationTitle(game.game.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}
