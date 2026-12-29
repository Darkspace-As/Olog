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
                    Text(space.title).tag(space)
                }
            }.pickerStyle(.inline)
        } label:{
            HStack(spacing:4) {
                Text("我的").font(.headline).foregroundStyle(.primary)
                Image(systemName:"chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
            }.frame(minWidth:64,minHeight:36).contentShape(Rectangle())
        }.accessibilityLabel("我的").accessibilityValue(selection.title)
            .accessibilityIdentifier("profile.space")
    }
}

extension Notification.Name {
    static let computerVaultChanged=Self("playlog.computerVaultChanged")
}

private struct CollectionSummary:View {
    let name,icon:String
    let values:[(String,String)]
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label(name,systemImage:icon).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
            HStack(spacing:6) {
                ForEach(values.indices,id:\.self) { i in
                    VStack(alignment:.leading,spacing:4) {
                        Text(values[i].1).font(.title3.weight(.semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.65)
                        Text(values[i].0).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
    }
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
    let title,subtitle,detail:String
    let computer:ComputerGame?
    let platform:Session?
    var body:some View {
        HStack(spacing:12) {
            if let platform {
                HomeCover(row:platform).frame(width:86,height:52).clipShape(RoundedRectangle(cornerRadius:9))
            } else if let thumb=computer?.thumbnail {
                AgentThumbnail(digest:thumb)
            } else {
                Image(systemName:"gamecontroller.fill").font(.title2).foregroundStyle(.tint)
                    .frame(width:74,height:52).background(.tint.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
            }
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(detail).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
            Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
        }.padding(.vertical,6).contentShape(Rectangle())
    }
}

private func computerHours(_ ms:Int64)->String {
    if ms==Int64.max {return "超出上限"}
    if ms<60_000 && ms>0 {return "<1 分钟"}
    if ms<3_600_000 {return "\(ms/60_000) 分钟"}
    return String(format:"%.1f 小时",Double(ms)/3_600_000)
}

private enum ComputerSection:String,CaseIterable {
    case games="游戏", medals="成就", media="影像", saves="存档", notes="手记"
    func matches(_ game:ComputerGame)->Bool {
        switch self {
        case .games,.notes:return true
        case .media:return game.media>0
        case .saves:return game.saves>0
        case .medals:return game.medals>0
        }
    }
    func detail(_ game:ComputerGame)->String {
        switch self {
        case .games:return computerHours(game.playedMS)
        case .media:return "\(game.media) 项"
        case .saves:return "\(game.saves) 版"
        case .medals:return "\(game.medals) 份"
        case .notes:return ""
        }
    }
}

struct ComputerCollection:View {
    let snapshot:ComputerSnapshot
    @State private var device=""
    @State private var query=""
    @State private var section=ComputerSection.games
    private var devices:[String] {Set(snapshot.games.map(\.device)).sorted()}
    private var selected:[ComputerGame] {
        device.isEmpty ? snapshot.games:snapshot.games.filter{$0.device==device}
    }
    private func summary(_ games:[ComputerGame])->some View {
        let time=games.reduce(Int64(0)) { sum,game in
            let (value,overflow)=sum.addingReportingOverflow(game.playedMS)
            return overflow ? Int64.max:value
        }
        let heading=device.isEmpty ? "本地游戏":"电脑 "+String(device.prefix(8))
        return CollectionSummary(name:heading,icon:"desktopcomputer",
            values:[("游戏",String(games.count)),("观测时长",computerHours(time)),("存档版本",String(games.reduce(0){$0+$1.saves}))])
    }
    private func controls(_ devices:[String])->some View {
        HStack {
            CollectionSearch(query:$query)
            if devices.count>1 {
                Menu {
                    Picker("设备",selection:$device) {
                        Text("全部电脑").tag("")
                        ForEach(devices,id:\.self) {id in Text("电脑 "+String(id.prefix(8))).tag(id)}
                    }
                } label:{Image(systemName:"desktopcomputer").frame(width:40,height:40)}
                .accessibilityLabel("选择设备").accessibilityIdentifier("computer.device")
            }
        }
    }
    var body:some View {
        let games=selected
        let filtered=games.filter{section.matches($0) && (query.isEmpty || $0.game.title.localizedStandardContains(query))}
        ScrollView {
            LazyVStack(alignment:.leading,spacing:10) {
                summary(games).accessibilityIdentifier("computer.summary")
                if let warning=snapshot.warning {Label(warning,systemImage:"exclamationmark.triangle").font(.footnote)}
                if snapshot.games.isEmpty {
                    GameStateView("暂无本地游戏",systemImage:"externaldrive")
                } else {
                    Picker("电脑档案",selection:$section) {
                        ForEach(ComputerSection.allCases,id:\.self) {Text($0.rawValue).tag($0)}
                    }.pickerStyle(.segmented)
                    controls(devices)
                    if filtered.isEmpty {GameStateView(query.isEmpty ? "暂无"+section.rawValue:"没有匹配的游戏",systemImage:"tray")}
                    ForEach(filtered) { game in
                        PlayLogRootLink {
                            ComputerDestination(item:game,section:section)
                        } label:{
                            CollectionRow(title:game.game.title,subtitle:game.deviceName,detail:section.detail(game),computer:game,platform:nil)
                        }.buttonStyle(.plain).accessibilityIdentifier("computer.game."+game.id)
                    }
                }
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.vertical,8)
        }.scrollDismissesKeyboard(.interactively)
        .onChange(of:devices) { _,ids in if !ids.contains(device) {device=""} }
    }
}

private struct ComputerDestination:View {
    let item:ComputerGame
    let section:ComputerSection
    var body:some View {
        switch section {
        case .games:
            AgentGamePage(device:item.device,game:item.game,archive:item.archive,allowProjection:false,onProject:{})
        case .notes:
            ComputerNoteEditor(device:item.device,game:item.game)
        case .medals,.media,.saves:
            List {
                AgentGameResources(archive:item.archive,game:item.game,focus:section.rawValue)
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:item.game.title))
        }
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
    private func read()throws->String {
        guard let data=try TransferDisk.readIfPresent(file,limit:1_048_576) else {return ""}
        guard let value=String(data:data,encoding:.utf8) else {throw AgentImportError.invalid("手记格式异常")}
        return value
    }
    private func save() {
        do {
            guard let initial,try read()==initial else {error="手记已发生变化，请重新打开";return}
            let data=Data(draft.utf8)
            guard data.count<=1_048_576 else {error="手记超过 1 MB";return}
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:file,options:[.atomic,.completeFileProtection])
            dismiss()
        } catch {self.error="无法保存，内容已留在编辑框中"}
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
            do {draft=try read();initial=draft} catch {self.error="无法读取原手记，已暂停编辑"}
        }
    }
}

struct CombinedCollection:View {
    let context:GameContext
    let games:[ComputerGame]
    let groups:[GameGroup]
    @State private var query=""
    @State private var multiple=false
    @State private var catalogue=[GameEditionSet]()
    var body:some View {
        let filtered=catalogue.filter { work in
            if multiple && work.count<2 {return false}
            if query.isEmpty || work.title.localizedStandardContains(query) {return true}
            return work.local.contains{$0.game.title.localizedStandardContains(query)}
                || work.online.contains{$0.title.localizedStandardContains(query)}
        }
        ScrollView {
            LazyVStack(alignment:.leading,spacing:10) {
                CollectionSummary(name:"全部游戏",icon:"square.stack.3d.up",
                    values:[("游戏",String(catalogue.count)),("平台版本",String(catalogue.reduce(0){$0+$1.online.count})),("本地版本",String(games.count))])
                    .accessibilityIdentifier("combined.summary")
                HStack {
                    CollectionSearch(query:$query)
                    Toggle("多版本",isOn:$multiple).toggleStyle(.button).font(.subheadline).accessibilityIdentifier("多版本")
                }
                if filtered.isEmpty {GameStateView(catalogue.isEmpty ? "暂无游戏":"没有匹配的游戏",systemImage:"books.vertical")}
                ForEach(filtered) { item in
                    PlayLogRootLink {
                        EditionsDestination(item:item,context:context)
                    } label:{
                        CollectionRow(title:item.title,subtitle:item.sources,detail:item.count>1 ? "\(item.count) 个版本":"",
                                      computer:item.local.first,platform:item.online.first)
                    }.buttonStyle(.plain).accessibilityIdentifier("combined.work")
                }
            }.padding(.horizontal,PlayLogUI.pageMargin).padding(.vertical,8)
        }.scrollDismissesKeyboard(.interactively)
        .task(id:Input(rows:context.rows,groups:groups)) {
            let entries=context.rows,links=groups,computer=games
            let list=await Task.detached(priority:.userInitiated) {
                GameEditionSet.catalogue(entries,groups:links,games:computer)
            }.value
            if !Task.isCancelled {catalogue=list}
        }
    }
    private struct Input:Equatable {let rows:[Session],groups:[GameGroup]}
}

private struct EditionsDestination:View {
    let item:GameEditionSet
    let context:GameContext
    var body:some View {
        if item.count==1,let version=item.online.first {
            HomeGameDetail(row:version,context:context)
        } else if item.count==1,let game=item.local.first {
            ComputerDestination(item:game,section:.games)
        } else {
            List {
                if !item.online.isEmpty {
                    Section("平台版本") {
                        ForEach(item.online) { version in
                            NavigationLink {
                                HomeGameDetail(row:version,context:context)
                            } label:{
                                VStack(alignment:.leading,spacing:5) {
                                    Text(version.title).font(.headline)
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
                                ComputerDestination(item:version,section:.games)
                            } label:{LabeledContent(version.deviceName,value:computerHours(version.playedMS))}
                        }
                    }
                }
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:item.title))
        }
    }
}
