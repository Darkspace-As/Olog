import SwiftUI

struct ComputerTimeline:View {
    let work:GameEditionSet
    @State private var source=ComputerHistory.Source.all
    @State private var loaded:(Input,ComputerHistory)?
    private var history:ComputerHistory? {
        loaded?.0==Input(source:source,revision:revision) ? loaded?.1:nil
    }
    @State private var selected:Date?
    @State private var revision=0
    private struct Input:Equatable {
        let source:ComputerHistory.Source,revision:Int
    }

    private var filters:some View {
        Section {
            if !work.local.isEmpty && !work.online.isEmpty {
                Picker("时间线来源",selection:$source) {
                    ForEach(ComputerHistory.Source.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            }
            if let history {
                if let minutes=history.platformMinutes {
                    LabeledContent(work.online.count>1 ? "平台累计 · 最长版本":"平台累计",value:shelfHours(minutes))
                }
                LabeledContent("连续场次去重时长",value:computerHours(history.distinctMS))
                if history.truncated {Text("部分超长场次未逐日展开，总时长保留完整区间。").font(.footnote)}
                if history.days.count>1 {
                    Menu {
                        Button("全部日期"){selected=nil}
                        ForEach(history.days) { day in
                            if let date=day.id {
                                Button(date.formatted(date:.abbreviated,time:.omitted)){selected=date}
                            }
                        }
                    } label:{
                        Label(selected?.formatted(date:.abbreviated,time:.omitted) ?? "全部日期",systemImage:"calendar")
                            .frame(minHeight:44)
                    }
                }
            }
        }
    }
    private func entry(_ icon:String,_ name:String,_ detail:String,_ event:ComputerHistory.Event)->some View {
        HStack(spacing:12) {
            Image(systemName:icon).foregroundStyle(.tint).frame(width:26)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(PlayLogUI.itemTitle)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if event.at>0 {Text(agentDate(event.at/1000)).font(.caption2).foregroundStyle(.secondary)}
            }
        }.padding(.vertical,3)
    }
    @ViewBuilder private func row(_ event:ComputerHistory.Event)->some View {
        switch event.kind {
        case .platform(let session):
            let title=session.platform+" · "+computerHours(event.through.map{$0-event.at})
            entry("gamecontroller.fill",title,session.note ?? session.title,event)
        case .play(let game,let session):
            NavigationLink {AgentSessionList(sessions:[session])} label:{
                entry("desktopcomputer",event.through==nil ? "断续观测":"本地游玩",
                      game.deviceName+" · "+computerHours(event.through.map{$0-event.at} ?? session.observed_run_ms),event)
            }
        case .image(let game,let asset,let archived):
            NavigationLink {
                AgentAssetPage(asset:asset,events:game.archive.media_events.values.map(\.row).filter{$0.asset_id==asset.id})
            } label:{
                entry("photo",asset.kind=="recording" ? "录像":asset.kind=="artwork" ? "素材":"截图",
                      game.deviceName+(archived ? " · 归档时间":"")+(asset.object==nil ? " · 仅索引":""),event)
            }
        case .save(let game,let save):
            NavigationLink {
                AgentSavePage(version:save,assets:game.archive.assets.values.map(\.row).filter{$0.game_id==game.game.id})
            } label:{
                entry("archivebox.fill","存档版本",game.deviceName+" · \(save.file_count) 个文件",event)
            }
        case .award(let game,let sheet,let award):
            NavigationLink {AgentMedalPage(sheet:sheet,title:"本地成就")} label:{
                entry("trophy.fill",award.name,game.deviceName+" · "+String(sheet.profile_id.prefix(8)),event)
            }
        case .note(let game):
            NavigationLink {ComputerNoteEditor(device:game.device,game:game.game)} label:{
                entry("square.and.pencil","手记更新",game.deviceName,event)
            }
        }
    }
    var body:some View {
        List {
            filters
            if let history {
                if history.days.isEmpty {GameStateView("暂无时间线记录",systemImage:"calendar")}
                ForEach(history.days.filter{ selected==nil || selected==$0.id }) { day in
                    Section {
                        ForEach(day.events) { item in row(item) }
                    } header:{
                        HStack {
                            Text(day.id?.formatted(date:.abbreviated,time:.omitted) ?? "时间未知")
                            Spacer()
                            if let ms=day.distinctMS {Text(computerHours(ms)).monospacedDigit()}
                        }
                    }
                }
            } else {ProgressView()}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"游玩时间线"))
            .onChange(of:source){_,_ in selected=nil}
            .onAppear{revision+=1}
            .task(id:Input(source:source,revision:revision)) {
                let data=work, mode=source
                let result=await Task.detached(priority:.userInitiated) {
                    var notes=[String:Date]()
                    for game in data.local {
                        let name=agentHash(Data(game.id.utf8))+".txt"
                        let url=URL.applicationSupportDirectory.appending(path:"PlayLogComputerNotes").appending(path:name)
                        if let info=try? FileManager.default.attributesOfItem(atPath:url.path),
                           info[.type] as? FileAttributeType == .typeRegular,
                           (info[.size] as? NSNumber)?.intValue ?? 0 > 0,
                           let date=info[.modificationDate] as? Date {notes[game.id]=date}
                    }
                    return ComputerHistory(work:data,source:mode,notes:notes)
                }.value
                guard !Task.isCancelled else {return}
                if !result.days.contains(where:{$0.id==selected}) {selected=nil}
                loaded=(Input(source:mode,revision:revision),result)
            }
    }
}
