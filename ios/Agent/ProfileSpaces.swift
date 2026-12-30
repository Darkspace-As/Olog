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

struct CombinedCollection: View {
    let context: GameContext
    let snapshot: ComputerSnapshot
    let groups: [GameGroup]
    let ledgerScope: String?
    let catalogue: CatalogueVersionIndex
    @Bindable var state: ShelfWorkspace
    @AppStorage private var mappings: Data
    @AppStorage(LocalGameMarks.key) private var localLabels = Data()
    @AppStorage("playlog.shelf.combined.mode") private var mode = "list"
    @EnvironmentObject private var personal: ComputerPersonal
    @State private var ledger: GamePurchases?
    @State private var readFailed = false
    @State private var invalidLinks = false
    @State private var invalidMarks = false
    @State private var retry = 0
    @Environment(\.dynamicTypeSize) private var size
    @State private var period = ComputerPeriod()
    @Environment(\.scenePhase) private var phase
    @State private var loaded: Input?
    @State private var summary: WorkSummary?
    @State private var applied: Request?
    @State private var results = [WorkLine]()
    private var games: [ComputerGame] { snapshot.games }
    private var filter: WorkFilter { state.combined }

    init(context: GameContext, snapshot: ComputerSnapshot, groups: [GameGroup], ledgerScope: String?,
         catalogue: CatalogueVersionIndex, state: ShelfWorkspace) {
        self.context = context; self.snapshot = snapshot; self.groups = groups
        self.ledgerScope = ledgerScope; self.catalogue = catalogue; self.state = state
        let key = agentHash(Data((ledgerScope ?? "unavailable").utf8))
        _mappings = AppStorage(wrappedValue: Data(), "playlog.pc.editions." + key)
    }

    private struct Input: Equatable {
        let rows: [Session], groups: [GameGroup], choices: Data
        let marks: Data
        let revision: UUID, catalogue: CatalogueVersionIndex, period: ComputerPeriod
        let quotes: [GroupMember:Int], ledger: GamePurchases?
    }
    private struct Request: Equatable {
        let input: Input, filter: WorkFilter
    }
    private func update(_ request: Request) async {
        let input = request.input
        if loaded != input {
            let local = games
            let choices = ComputerMatchList.decode(input.choices)
            invalidLinks = choices == nil
            let worker = Task.detached(priority: .userInitiated) {
                let separate = choices ?? Dictionary(uniqueKeysWithValues: local.map { ($0.id,LocalEditionChoice.separate) })
                let works = GameEditionSet.catalogue(input.rows, groups: input.groups, games: local, choices: separate)
                let tags = LocalGameMarks.decode(input.marks)
                let rows = works.map {
                    WorkLine($0, catalogue: input.catalogue, period: input.period, quotes: input.quotes, ledger: input.ledger, marked: tags ?? [])
                }
                return (WorkSummary(rows), tags == nil)
            }
            let data = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            summary = data.0; invalidMarks = data.1; loaded = input
        }
        guard let lines = summary?.lines else { return }
        if !request.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        let worker = Task.detached(priority: .userInitiated) { request.filter.results(lines) }
        let rows = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        results = rows; applied = request
    }

    @ViewBuilder private func art(_ item: GameEditionSet, hero: Bool = false) -> some View {
        if let game = item.online.first {
            GameCover(title: game.title, source: game.cover ?? "", steam: game.platform == "Steam" ? Int(game.appId ?? "") : nil,
                      shape: hero ? .hero : .wide, placeholderTitle: false)
        } else if let game = item.local.first { ComputerArt(item: game, hero: hero) }
    }
    private func hero(_ info: WorkSummary) -> some View {
        let count = info.lines.count
        let label = info.priced > 0 && info.priced < count ? "部分估值" : "参考估值"
        let time = info.measured > 0 && info.measured < count ? "已知时长" : "作品时长"
        return ProfileBanner(values: [(label,computerMoney(info.value)),(time,ProfileMetric.time(info.played)),
                                   ("游戏作品",count.formatted())]) {
                Label("全部游戏", systemImage: ProfileSpace.combined.icon)
            } art: {
                if let first = info.lines.first { art(first.work, hero: true) }
            }
            .accessibilityIdentifier("combined.summary")
    }
    private func highlights(_ info: WorkSummary) -> some View {
        ShelfHighlights(count: info.leaders.count) {
            ForEach(info.leaders) { line in
                PlayLogRootLink(coverZoom: true) {
                    EditionsDestination(item: line.work, context: context, ledgerScope: ledgerScope)
                } label: {
                    ShelfHighlight(title: line.work.title, symbol: "clock", value: ProfileMetric.time(line.total)) {
                        art(line.work)
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("combined.card." + line.id)
            }
        }
    }

    private func scopeStats(_ info: WorkSummary) -> some View {
        let stats: [(String,Int)] = [("平台版本",info.platforms), ("本地版本",info.desktops),
                                     ("多版本作品",info.multiple), ("全成就",info.perfect)]
        return PlayLogRootLink {
            WorkBreakdown(info: info)
        } label: {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: size.isAccessibilitySize ? 1 : (size >= .xxLarge ? 2 : 4))) {
                ForEach(stats.indices, id: \.self) { i in
                    VStack(spacing: 3) {
                        Text(stats[i].1.formatted()).font(PlayLogUI.valueFont)
                        Text(stats[i].0).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 44)
                }
            }.padding(.vertical, 6).background(Color.secondary.opacity(0.095), in: .rect(cornerRadius: PlayLogUI.controlRadius))
        }.buttonStyle(.plain).accessibilityIdentifier("combined.breakdown").accessibilityHint("查看来源分布和成就概览")
    }
    private func controls(_ info: WorkSummary) -> some View {
        let scope = Binding<String>(get: { filter.scope.rawValue }, set: { value in
            state.combined.scope = EditionScope(rawValue: value) ?? .all
        })
        let scoped = !filter.source.isEmpty || filter.awardsOnly
        return VStack(spacing: 2) {
            ShelfTabs(title: "版本范围", labels: EditionScope.allCases.map(\.rawValue), selection: scope)
            ShelfControls(query: $state.combined.query, order: $state.combined.order, prefix: "combined",
                          filtered: scoped, filterValue: filter.source) {
                Button("清除筛选") { state.combined = WorkFilter(order: filter.order) }
                Button("最近活动") { state.combined.order = ProfileMetric.nextOrder("最近活动", current: filter.order) }
                Toggle("成就进度已知", isOn: $state.combined.awardsOnly)
                Picker("包含来源", selection: $state.combined.source) {
                    Text("所有来源").tag("")
                    ForEach(info.distribution.indices, id: \.self) { i in
                        let item = info.distribution[i]
                        Text(item.0 + " · " + String(item.1)).tag(item.0)
                    }
                }.pickerStyle(.inline)
            }
        }
    }
    private func row(_ line: WorkLine) -> some View {
        let work = line.work
        let source = work.sources + (work.count > 1 ? " · \(work.count) 个版本" : "")
        let online = work.online.count > 1 ? "平台最长 " : "平台 "
        let pc = work.local.count > 1 ? "本地最长 " : "本地 "
        let recorded = line.recordedMS.map { "已记录 " + ProfileMetric.time($0) }
        let times = [line.platform.map { online + ProfileMetric.time($0) } ?? recorded, line.local.map { pc + ProfileMetric.time($0) }]
        let versions = work.count > 1 ? times.compactMap { $0 }.joined(separator: " · ") : (line.platform == nil && recorded != nil ? "场次记录" : "")
        return PlayLogRootLink(coverZoom: true) {
            EditionsDestination(item: work, context: context, ledgerScope: ledgerScope)
        } label: {
            ShelfReadingRow(mode: mode, title: work.title, order: filter.order, total: line.total, recent: line.recent,
                            awards: line.awards, source: source, status: line.labels.joined(separator: " · "), extra: versions) {
                art(work)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("combined.work")
    }
    private var empty: some View {
        Group {
            if filter.scope == .all && filter.query.isEmpty && filter.source.isEmpty && !filter.awardsOnly {
                GameStateView("暂无游戏", systemImage: "books.vertical")
            } else {
                GameStateView("没有匹配的游戏", systemImage: "magnifyingglass", action: "清除搜索与筛选") {
                    state.combined = WorkFilter(order: filter.order)
                }
            }
        }
    }
    private func loadLedger() async {
        guard let ledgerScope else { return }
        do {
            let saved = try await GamePurchases.local(ledgerScope)
            if !Task.isCancelled { ledger = saved; readFailed = false }
        } catch {
            if !Task.isCancelled { ledger = nil; readFailed = true }
        }
    }
    var body: some View {
        let input = Input(rows: context.rows, groups: groups, choices: mappings, marks: localLabels, revision: snapshot.revision,
                          catalogue: catalogue, period: period, quotes: personal.quotes, ledger: ledger)
        let request = Request(input: input, filter: filter)
        ScrollView {
            VStack(alignment: .leading, spacing: PlayLogUI.tight) {
                if let warning = snapshot.warning { Label(warning, systemImage: "exclamationmark.triangle").font(.footnote) }
                if readFailed { Button("获取方式读取失败，重试") { retry += 1 }.font(.footnote) }
                if invalidLinks {
                    Text("关联记录无法读取，本地版本已暂时分开显示").font(.footnote)
                }
                if loaded == input, let info = summary {
                    if invalidMarks { Text("假入库标记读取失败").font(.footnote) }
                    hero(info)
                    if !info.leaders.isEmpty { highlights(info) }
                    if !info.lines.isEmpty { scopeStats(info) }
                    controls(info)
                    if applied != request { GameLoadingLine("正在整理游戏库") }
                    else if results.isEmpty { empty }
                    else { ShelfGrid(mode: mode) { ForEach(results) { line in row(line) } } }
                } else { GameLoadingLine("正在整理游戏库") }
            }.padding(.horizontal, PlayLogUI.pageMargin).padding(.vertical, 8)
        }.scrollDismissesKeyboard(.interactively)
            .modifier(ShelfScroll(anchor: state.allScroll, ready: request == applied,
                                  reset: [filter.query,filter.scope.rawValue,filter.source,String(filter.awardsOnly),mode]))
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if !games.isEmpty && ledgerScope != nil {
                        PlayLogRootLink {
                            ComputerMatchList(games: games, rows: context.rows, data: $mappings)
                        } label: { Label("本地版本关联", systemImage: "link") }
                            .accessibilityIdentifier("combined.links")
                    }
                    ShelfLayoutMenu(selection: $mode, prefix: "combined")
                }
            }
            .task(id: retry) { await loadLedger() }
            .task(id: request) { await update(request) }
            .onChange(of: snapshot.revision) { _,_ in period = ComputerPeriod() }
            .onChange(of: phase) { _,value in if value == .active { period = ComputerPeriod() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in period = ComputerPeriod() }
    }
}

private struct WorkBreakdown: View {
    let info: WorkSummary
    var body: some View {
        List {
            Section("版本分布") {
                ForEach(info.distribution.indices, id: \.self) { i in
                    let pair = info.distribution[i]
                    LabeledContent(pair.0, value: pair.1.formatted())
                }
                LabeledContent("多版本作品", value: info.multiple.formatted())
            }
            Section("作品统计") {
                LabeledContent("游戏作品", value: info.lines.count.formatted())
                LabeledContent("已知时长的作品", value: info.measured.formatted())
                LabeledContent("有参考价格的作品", value: info.priced.formatted())
                LabeledContent("成就进度已知", value: info.lines.filter { $0.awards.ratio != nil }.count.formatted())
                LabeledContent("至少一版全成就", value: info.perfect.formatted())
            }
            Section("统计口径") {
                Text("同一作品的总时长和两周时长各取最长的已知记录。参考估值取该作品最高的已知价格，与实付金额分开。")
                Text("成就采用完成比例最高的一份完整记录，不跨版本相加。").font(.subheadline)
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title: "来源与成就"))
    }
}

private struct EditionsDestination:View {
    @AppStorage(LocalGameMarks.key) private var localLabels = Data()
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
                    let marks=LocalGameMarks.decode(localLabels)
                    Section("本地版本") {
                        if marks == nil { Text("假入库标记读取失败").font(.footnote) }
                        ForEach(item.local) { version in
                            NavigationLink {
                                ComputerDetail(item:version)
                            } label:{
                                ComputerRecordRow(item:version,detail:(marks?.contains(version.id) == true ? "假入库 · ":"")+computerHours(version.totalMS)+(personal.ratings[version.id].map{" · ★ \($0)/10"} ?? ""))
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
