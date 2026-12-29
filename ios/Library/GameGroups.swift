import SwiftUI

struct GroupMember: Codable, Hashable {
    let platform, appId: String
}

struct GameGroup: Codable, Identifiable, Equatable {
    let id, title: String
    let members: [GroupMember]
}

struct GroupSnapshot: Codable, Equatable {
    var revision = 0
    var groups: [GameGroup] = []

    // The Python service normalizes platform names and trims product IDs.
    // Check uniqueness on the same keys without rewriting legacy metadata.
    var valid: Bool {
        guard revision >= 0, revision < Int.max else { return false }
        var ids = Set<String>()
        var used = Set<GroupMember>()
        for group in groups {
            guard !group.id.isEmpty, ids.insert(group.id).inserted,
                  !group.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  group.members.count >= 2 else { return false }
            for member in group.members {
                let platform = member.platform.trimmingCharacters(in: .whitespacesAndNewlines)
                    .precomposedStringWithCompatibilityMapping.lowercased()
                let app = member.appId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !platform.isEmpty, !app.isEmpty,
                      used.insert(GroupMember(platform: platform, appId: app)).inserted else { return false }
            }
        }
        return true
    }

    func accepts(_ incoming: Self) -> Bool {
        incoming.valid && (incoming.revision > revision || incoming == self)
    }
}

struct GroupSnapshotCache {
    let defaults: UserDefaults
    let key: String

    func read() throws -> GroupSnapshot {
        guard let value = defaults.object(forKey: key) else { return GroupSnapshot() }
        guard let data = value as? Data else { throw SyncProblem.rejected }
        let result = try JSONDecoder().decode(GroupSnapshot.self, from: data)
        guard result.valid else { throw SyncProblem.rejected }
        return result
    }

    func save(_ next: GroupSnapshot, replacing current: GroupSnapshot) throws {
        guard current.accepts(next), try read() == current else { throw SyncProblem.conflict }
        guard next != current else { return }
        let bytes = try JSONEncoder().encode(next)
        defaults.set(bytes, forKey: key)
        guard defaults.data(forKey: key) == bytes else { throw SyncProblem.rejected }
    }
}

// A group is presentation metadata, not a rewritten game or session.
// A stale editor cannot replace a newer revision from another device.
@MainActor final class GameGroupsModel: ObservableObject {
    @Published private(set) var snapshot = GroupSnapshot()
    @Published private(set) var busy = false
    @Published private(set) var error = ""
    private var scope = ""
    private var credential = ""
    private var base: URL?
    private var archive: String?
    private var proof: Archive.Proof?
    private var generation = UUID()
    private var configured = false
    @Published private(set) var needsReload = false
    private var cache: GroupSnapshotCache {
        GroupSnapshotCache(defaults: .standard, key: "playlog.groups." + scope)
    }

    func configure(_ base: URL?,key: String,archive: String? = nil,proof: Archive.Proof? = nil) {
        let paused = self.proof != nil && proof == nil
        self.proof = proof
        let scope = base.map { Archive.scope($0.absoluteString,archive ?? "") } ?? "local"
        if configured, self.scope == scope,credential == key {
            if paused { generation=UUID();busy=false }
            if !busy {reload()}
            return
        }
        generation = UUID()
        configured = true
        self.scope = scope
        self.base = base
        self.archive = archive
        credential = key
        busy = false
        snapshot = GroupSnapshot()
        reload()
    }

    func reload() {
        guard configured, !busy else { return }
        do {
            snapshot = try cache.read()
            needsReload = false
            error = ""
        } catch {
            needsReload = true
            self.error = "版本分组暂时无法读取，已暂停写入并保留原数据。"
        }
    }

    private func persist(_ value: GroupSnapshot) throws {
        do {
            try cache.save(value, replacing: snapshot)
            snapshot = value
        } catch {
            needsReload = true
            throw error
        }
    }

    func refresh() async {
        guard let base, !busy, !needsReload else { return }
        let id = generation
        busy = true
        defer { if id == generation { busy = false } }
        do {
            var request = URLRequest(url:base.appending(path:"game-groups"),timeoutInterval:15)
            request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
            try Archive.protectVerified(&request,archive,proof)
            let (data,response) = try await URLSession.shared.data(for:request)
            guard id == generation else { return }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            try persist(JSONDecoder().decode(GroupSnapshot.self,from:data))
            error = ""
        } catch { if id == generation { self.error = "版本暂时无法同步，已保留原有档案。" } }
    }

    func replace(_ groups: [GameGroup],revision: Int) async -> Bool {
        guard configured, !needsReload else { return false }
        guard !busy,revision == snapshot.revision else {
            error = "版本已更新，请重新选择。"
            return false
        }
        let next = GroupSnapshot(revision:revision,groups:groups)
        guard next.valid else { error = "版本分组存在重复或缺失的商品。"; return false }
        guard let base else {
            do {
                try persist(GroupSnapshot(revision:revision+1,groups:groups))
                error = ""
                return true
            } catch {
                self.error = "分组已变化或暂时无法保存，请重新读取后再试。"
                return false
            }
        }
        let id = generation
        busy = true
        defer { if id == generation { busy = false } }
        do {
            var request = URLRequest(url:base.appending(path:"game-groups"),timeoutInterval:20)
            request.httpMethod = "POST"
            request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
            try Archive.protectVerified(&request,archive,proof)
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONEncoder().encode(next)
            let (data,response) = try await URLSession.shared.data(for:request)
            guard id == generation else { return false }
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 200 || status == 409 else { throw SyncProblem.rejected }
            try persist(JSONDecoder().decode(GroupSnapshot.self,from:data))
            error = status == 409 ? "其他设备已修改版本，请重新选择。" : ""
            return status == 200
        } catch {
            if id == generation { self.error = "暂时无法保存，请检查网络后重试。" }
            return false
        }
    }
}

@MainActor struct VersionGroupsView: View {
    let entries: [Session]
    let catalogue: CatalogueVersionIndex
    let local: Bool
    let ledgerScope: String?
    let reloadRemote:(String?) async -> [Session]?
    @EnvironmentObject private var model: GameGroupsModel
    @State private var refreshedRows: [Session]?
    @State private var refreshedCatalogue: CatalogueVersionIndex?
    @State private var refreshing=false
    @State private var refreshFailed=false
    @State private var scan=0
    @State private var query = ""
    @State private var selection = [String]()
    @State private var confirmMerge = false
    @State private var undo: GameGroup?
    @State private var undoRevision = 0
    @State private var index: VersionIndex?
    private var input: VersionIndex.Input {
        .init(entries:refreshedRows ?? entries, snapshot:model.snapshot, catalogue:refreshedCatalogue ?? catalogue)
    }
    private var searching:Bool {StoreSearch.nonemptyQuery(query) != nil}
    private var confirmation:String {
        guard let index else {return ""}
        let keys=Set(selection)
        return index.choices.filter{keys.contains($0.id)}.map{$0.title+" · "+$0.platforms}.joined(separator:"\n")
    }

    private func refresh() async {
        guard !refreshing,!model.busy else {return}
        refreshing=true
        defer {refreshing=false}
        model.reload()
        // The host verifies the archive and refreshes both events and groups.
        let remoteRows = local ? nil : await reloadRemote(ledgerScope)
        let onDevice=local, scope=ledgerScope
        let (rows,info)=await Task.detached(priority:.userInitiated) {
            let rows: [Session]? = onDevice ? (try? LocalJournal.read()) : remoteRows
            let info=scope.flatMap {try? AccountLedger(scope:$0).read()}.map{CatalogueVersionIndex($0.accounts)}
            return (rows,info)
        }.value
        guard !Task.isCancelled else {return}
        refreshFailed=rows==nil || !model.error.isEmpty
        if let rows {refreshedRows=rows}
        if let info {refreshedCatalogue=info}
        query=""
        scan+=1
    }
    private struct Scan:Equatable {
        let input:VersionIndex.Input
        let number:Int
    }
    @ViewBuilder private func matches(_ index:VersionIndex) -> some View {
        if searching {
            Section("搜索结果") {
                let results=index.matching(query)
                ForEach(results) {choiceRow($0)}
                if results.isEmpty {Text("没有匹配的游戏").foregroundStyle(.secondary)}
            }
        } else if !index.suggestions.isEmpty {
            Section("可合并") {
                ForEach(index.suggestions) { item in
                    Button {
                        selection=item.choices.map(\.id)
                        confirmMerge=true
                    } label:{
                        HStack(spacing:10) {
                            let first=item.choices[0]
                            GameCover(title:item.title,source:first.cover,steam:first.steam,resolution:.thumbnail)
                                .frame(width:62,height:36).clipShape(.rect(cornerRadius:6))
                            VStack(alignment:.leading,spacing:4) {
                                Text(item.title).font(PlayLogUI.itemTitle).foregroundStyle(.primary).lineLimit(2)
                                Text(item.platforms).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("合并").font(PlayLogUI.bodyFont)
                        }.contentShape(Rectangle())
                    }.accessibilityIdentifier("versions.match."+item.id)
                }
            }
        } else if model.snapshot.groups.isEmpty {
            GameStateView("暂无可合并的版本",systemImage:"square.stack")
        }
    }

    private func merge() async {
        guard !refreshing, !refreshFailed, !model.needsReload, let index, index.source == input,
              let groups = index.merging(selection) else { return }
        if await model.replace(groups,revision:index.source.snapshot.revision) { selection = [] }
    }
    var body: some View {
        List {
            if !model.error.isEmpty { Text(model.error).font(.footnote).foregroundStyle(.orange) }
            if model.needsReload {
                Button("重新读取版本分组") { model.reload() }
            }
            if refreshFailed {Text("游戏库暂不可读取").foregroundStyle(.secondary)}
            if let index, index.source == input, !refreshing { matches(index).disabled(model.needsReload || refreshFailed) }
            else { GameLoadingLine("正在匹配游戏版本") }
            if !searching && !model.snapshot.groups.isEmpty {
                Section("已合并") {
                    ForEach(model.snapshot.groups) { group in
                        HStack {
                            VStack(alignment:.leading,spacing:4) {
                                Text(group.title).font(PlayLogUI.sectionTitle)
                                Text("\(group.members.count) 个版本 · "+Set(group.members.map(\.platform)).sorted().joined(separator:" / "))
                                    .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("解除合并") { undoRevision = model.snapshot.revision;undo = group }.font(PlayLogUI.secondaryFont).buttonStyle(.borderless).disabled(model.needsReload)
                        }
                    }
                }
            }
        }
        .searchable(text:$query,prompt:"手动查找版本")
        .safeAreaInset(edge:.bottom) {
            if searching && !selection.isEmpty {
                Button("合并所选版本（\(selection.count)）") { confirmMerge = true }
                    .buttonStyle(.glassProminent).frame(maxWidth:.infinity).padding(12)
                    .disabled(selection.count < 2 || index?.source != input || model.needsReload || refreshFailed)
            }
        }
        .navigationTitle("版本管理").navigationBarTitleDisplayMode(.inline).toolbar(.hidden,for:.tabBar)
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                Button("刷新匹配",systemImage:"arrow.clockwise"){Task {await refresh()}}
                    .accessibilityIdentifier("versions.refresh")
            }
        }
        .disabled(model.busy || refreshing)
        .onChange(of:searching) { _,_ in selection=[] }
        .task(id:Scan(input:input,number:scan)) {
            let source = input
            selection = []
            confirmMerge = false
            index=nil
            let worker = Task.detached(priority:.userInitiated) { VersionIndex(source) }
            let result = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            guard !Task.isCancelled, source == input else { return }
            index = result
        }
        .alert("合并所选版本？",isPresented:$confirmMerge) {
            Button("合并") { Task { await merge() } }
            Button("取消",role:.cancel) {if !searching {selection=[]}}
        } message: { Text(confirmation) }
        .alert("解除合并？",isPresented:Binding(get:{undo != nil},set:{if !$0 {undo=nil}}),presenting:undo) { group in
            Button("解除合并",role:.destructive) { Task {
                _ = await model.replace(model.snapshot.groups.filter{$0.id != group.id},revision:undoRevision)
            } }
            Button("取消",role:.cancel) {}
        } message: { _ in Text("各版本将恢复独立显示。") }
    }
    private func choiceRow(_ item:VersionIndex.Choice) -> some View {
        Button {
            if let position = selection.firstIndex(of:item.id) { selection.remove(at:position) }
            else { selection.append(item.id) }
        } label: {
            HStack {
                GameCover(title:item.title,source:item.cover,steam:item.steam,resolution:.thumbnail)
                    .frame(width:62,height:36).clipShape(.rect(cornerRadius:6))
                VStack(alignment:.leading,spacing:4) {
                    Text(item.title).font(PlayLogUI.itemTitle).foregroundStyle(.primary)
                    Text(item.platforms).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:selection.contains(item.id) ? "checkmark.circle.fill":"circle")
                    .foregroundStyle(selection.contains(item.id) ? Color.accentColor : Color.secondary)
            }
        }.buttonStyle(.plain)
    }
}
