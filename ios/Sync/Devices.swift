import SwiftUI
import Charts
import UIKit

private struct DeviceRow: Decodable, Identifiable {
    let id,name: String
    let created,seen,revoked: Int
}
private struct DeviceRole: Decodable { let owner: Bool; let id: String }
private struct DeviceToken: Decodable, Identifiable { let id,name,token: String }

struct Devices: View {
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    let base: URL
    let key: String
    @State private var role: DeviceRole?
    @State private var devices = [DeviceRow]()
    @State private var name = ""
    @State private var issued: DeviceToken?
    @State private var removal: DeviceRow?
    @State private var busy = false
    @State private var failure = ""
    @State private var copied = false

    @MainActor private func request<T: Decodable>(_ path:String,body:[String:String]? = nil) async throws -> T {
        guard base.scheme == "https" else { throw SyncProblem.rejected }
        var req = URLRequest(url:base.appending(path:path),timeoutInterval:20)
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        try Archive.protectVerified(&req,archive,proof)
        let (data,response) = try await URLSession.shared.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
        return try JSONDecoder().decode(T.self,from:data)
    }

    @MainActor private func load() async {
        guard !busy else { return }
        busy = true;failure = ""
        defer { busy = false }
        do {
            let current:DeviceRole = try await request("devices/me")
            role = current
            if current.owner { devices = try await request("devices") }
        } catch { failure = "设备连接状态暂不可读取。" }
    }

    @MainActor private func issue() async {
        guard !busy,role?.owner == true else { return }
        busy = true;failure = ""
        defer { busy = false }
        do {
            let token:DeviceToken = try await request("devices/issue",body:["name":name.trimmingCharacters(in:.whitespacesAndNewlines)])
            issued = token;name = "";copied = false
            devices = try await request("devices")
        } catch { failure = "无法创建连接码，请稍后重试。" }
    }

    @MainActor private func revoke(_ device:DeviceRow) async {
        guard !busy,role?.owner == true else { return }
        busy = true;failure = ""
        defer { busy = false }
        do {
            let _: [String:String] = try await request("devices/revoke",body:["id":device.id])
            devices = try await request("devices")
        } catch { failure = "无法确认撤销结果，请下拉刷新。" }
    }

    private func deviceRow(_ device: DeviceRow) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(device.name).bold()
                Spacer()
                Text(device.revoked == 1 ? "已撤销" : "有效").font(.caption).foregroundStyle(device.revoked == 1 ? Color.secondary : Color.teal)
            }
            let seen = Date(timeIntervalSince1970: Double(device.seen)).formatted(date: .abbreviated, time: .shortened)
            Text(device.seen > 0 ? "最近连接 " + seen : "从未连接")
                .font(.caption).foregroundStyle(.secondary)
            if device.revoked == 0 {
                Button("撤销连接",role:.destructive) { removal = device }.font(.caption)
            }
        }.padding(.vertical,4)
    }

    var body: some View {
        List {
            if let role {
                Section("当前连接") {
                    LabeledContent("权限",value:role.owner ? "档案所有者" : "授权设备")
                    if !role.owner { Text("此连接只能由档案所有者撤销。").font(.caption).foregroundStyle(.secondary) }
                }
                if role.owner {
                    Section {
                        TextField("设备名称",text:$name)
                        Button("生成新设备连接码") { Task { await issue() } }.disabled(busy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count>80)
                    } footer: {
                        Text("在新设备的多端同步设置中填写同一服务器地址与此连接码。它可以读取和编辑整个个人档案，但不能签发其他连接码。")
                    }
                    Section("已授权设备") {
                        if devices.isEmpty { Text("暂无独立授权设备").foregroundStyle(.secondary) }
                        ForEach(devices) { device in
                            deviceRow(device)
                        }
                    }
                }
            }
            if busy { ProgressView() }
            if !failure.isEmpty { Button(failure+" 重试") { Task { await load() } } }
        }.navigationTitle("设备授权").navigationBarTitleDisplayMode(.inline).toolbar(.hidden,for:.tabBar)
         .task { await load() }.refreshable { await load() }
         .sheet(item:$issued) { token in
            NavigationStack {
                Form {
                    Section {
                        Text(token.name).bold()
                        Text(token.token).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                        Button(copied ? "已复制" : "复制连接码") {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":token.token]],options:[.localOnly:true,.expirationDate:Date.now.addingTimeInterval(300)])
                            copied = true
                        }
                    } header: { Text("新设备连接码") } footer: { Text("只显示一次，请妥善保管。若不慎泄漏，请撤销设备授权并生成新码。") }
                }.navigationTitle("连接新设备").toolbar { Button("完成") { issued = nil } }
            }.presentationDetents([.medium,.large])
         }
         .alert("撤销此设备？",isPresented:Binding(get:{removal != nil},set:{if !$0 { removal = nil }}),presenting:removal) { device in
            Button("撤销",role:.destructive) { Task { await revoke(device) } }
            Button("取消",role:.cancel) {}
         } message: { device in Text("将阻止 "+device.name+" 的后续同步请求，已同步的数据不会删除。") }
    }
}

// Library ownership counts and actual journal intervals are separate metrics.
// In particular an imported library's "导入" device is never a hardware device.
struct RecordedPlatformStatistics {
    struct Bucket: Identifiable {
        let id:String
        let libraryCount,playCount,seconds:Int
    }
    let platforms,devices:[Bucket]
    let highlights:[HomeGame]
    let libraryCount,playCount,seconds:Int
    init(_ rows:[Session]) {
        let live=rows.filter{$0.deleted != true}
        let library=live.filter{$0.kind=="library"}
        let plays=live.filter(\.countsAsPlay)
        let identity=GameIdentity(live)
        let ranked=ReportRanking.make(identity.groups(plays),identity:identity)
        if ranked.isEmpty {
            highlights=identity.groups(library).values.compactMap { group in
                group.max {$0.end<$1.end}
            }.sorted { $0.end == $1.end ? $0.id<$1.id : $0.end>$1.end }
             .prefix(8).map { HomeGame(row:$0,subtitle:$0.platform) }
        } else {
            highlights=ranked.prefix(8).compactMap { item in
                item.rows.first.map { HomeGame(row:$0,subtitle:shortTime(item.seconds)) }
            }
        }
        func count(_ library:[Session])->Int {
            Set(library.map{[identity.key($0),$0.account ?? ""]}).count
        }
        func label(_ value:String)->String {
            let clean=value.trimmingCharacters(in:.whitespacesAndNewlines)
            return clean.isEmpty || clean=="导入" ? "未记录" : clean
        }
        platforms=Dictionary(grouping:library+plays){label($0.platform)}.map{ entry in
            Bucket(id:entry.key,libraryCount:count(entry.value.filter{$0.kind=="library"}),playCount:entry.value.filter(\.countsAsPlay).count,seconds:playedSeconds(entry.value))
        }.sorted{$0.seconds == $1.seconds ? $0.id<$1.id : $0.seconds>$1.seconds}
        devices=Dictionary(grouping:plays){label($0.device)}.map{entry in
            Bucket(id:entry.key,libraryCount:0,playCount:entry.value.count,seconds:playedSeconds(entry.value))
        }.sorted{$0.seconds == $1.seconds ? $0.id<$1.id : $0.seconds>$1.seconds}
        libraryCount=count(library);playCount=plays.count;seconds=playedSeconds(plays)
    }
}
struct DevicePlatformStatistics: View {
    let context:GameContext
    let scope:String?
    let catalogue:CatalogueVersionIndex
    @Environment(\.playlogAccent) private var accent
    private func time(_ seconds:Int)->String {"\(seconds/3600) 小时 \(seconds%3600/60) 分"}
    var body:some View {
        let stats=RecordedPlatformStatistics(context.rows)
        List {
            Section {
                PlayLogDetailMetrics(values:[(String(stats.libraryCount),"入库账号版本"),(time(stats.seconds),"记录时长"),(String(stats.playCount),"游玩场次")])
                    .modifier(PlayLogModuleRow())
            }
            if stats.libraryCount>0 {
                if let scope {
                    Section {
                        NavigationLink {
                            GameAssetView(context:context,scope:scope,catalogue:catalogue).id(scope)
                        } label:{Label("游戏资产与消费",systemImage:"chart.pie.fill")}
                         .accessibilityIdentifier("profile.assets")
                    }
                }
                Section("各平台入库版本") {
                    let items=stats.platforms.filter{$0.libraryCount>0}
                    Chart(items) { item in
                        BarMark(x:.value("平台",item.id),y:.value("入库版本",item.libraryCount))
                            .foregroundStyle(accent).cornerRadius(4)
                            .annotation(position:.top) {
                                Text(item.libraryCount.formatted()).font(.caption2.monospacedDigit())
                            }
                    }
                    .chartScrollableAxes(.horizontal)
                    .chartXVisibleDomain(length:min(5,items.count))
                    .chartYAxis(.hidden)
                    .frame(height:132).padding(.top,12)
                }
            }
            if !stats.highlights.isEmpty {
                Section {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:10) {
                            ForEach(stats.highlights) { game in
                                NavigationLink {HomeGameDetail(row:game.row,context:context)} label:{
                                    VStack(alignment:.leading,spacing:4) {
                                        HomeCover(row:game.row).frame(width:128,height:72).clipShape(.rect(cornerRadius:9))
                                        Text(game.row.title).font(.caption.bold()).lineLimit(1)
                                        Text(game.subtitle).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                    }.frame(width:128,alignment:.leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                } header: {Text(stats.playCount>0 ? "游玩最多" : "入库游戏")}
            }
            Section("按平台") {
                if stats.platforms.isEmpty {Text("暂无入库或游玩记录").foregroundStyle(.secondary)}
                ForEach(stats.platforms) {item in
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.id).font(.headline)
                        Text("\(item.libraryCount) 个入库版本 · \(item.playCount) 场").font(.caption).foregroundStyle(.secondary)
                        if stats.seconds>0 {ProgressView(value:Double(item.seconds),total:Double(stats.seconds))}
                        Text(time(item.seconds)).font(.subheadline.monospacedDigit())
                    }.padding(.vertical,4)
                }
            }
            Section("按设备") {
                if stats.devices.isEmpty {Text("尚无设备游玩场次").foregroundStyle(.secondary)}
                ForEach(stats.devices) {item in
                    LabeledContent {Text(time(item.seconds)).monospacedDigit()} label:{
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.id).font(.subheadline.bold())
                            Text("\(item.playCount) 场").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"设备与平台统计"))
    }
}


/// Keep the optional local ledger separate from credentials and transferable profile data.
private actor PurchaseFiles {
    static let shared=PurchaseFiles()
    enum Failure:Error {case damaged,changed}
    private func file(_ scope:String)->URL {
        let account=AccountLedger(scope:scope)
        return account.directory.appendingPathComponent("paid-v1-"+account.file.lastPathComponent)
    }
    func load(_ scope:String)throws->GamePurchases {
        let url=file(scope)
        let raw:Data
        do {raw=try Data(contentsOf:url)}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return GamePurchases()}
        let ledger=try JSONDecoder().decode(GamePurchases.self,from:raw)
        guard ledger.valid else {throw Failure.damaged}
        return ledger
    }
    func save(_ scope:String,original:GamePurchases,id:String,amount:Int?,kind:GamePurchases.Access?=nil)throws->GamePurchases {
        var next=try load(scope)
        guard next==original else {throw Failure.changed}
        next.record(id,amount:amount,kind:kind)
        guard next.valid else {throw Failure.damaged}
        let url=file(scope)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(next).write(to:url,options:[.atomic,.completeFileProtection])
        return next
    }
}

extension GamePurchases {
    static func local(_ scope:String) async throws ->Self {try await PurchaseFiles.shared.load(scope)}
}

private struct GameAssetView:View {
    let context:GameContext,scope:String,catalogue:CatalogueVersionIndex
    @EnvironmentObject private var groups:GameGroupsModel
    @EnvironmentObject private var journal:PlayerJournalModel
    @State private var ledger:GamePurchases?
    @State private var result:GameAssets?
    @State private var selectedCount:Int?
    @State private var failed=false
    @State private var reload=0
    private struct Input:Equatable {
        let rows:[Session],links:[GameGroup],profiles:[PersonalProfile],catalogue:CatalogueVersionIndex
        let purchases:GamePurchases?
    }
    private func overview(_ stats:GameAssets)->some View {
        VStack(alignment:.leading,spacing:14) {
            StatGrid(metrics:[("游戏",String(stats.games)),("入库版本",String(stats.copies.count)),("已玩",String(stats.played.count))])
            let parts=[
                PlayBreakdown(title:"已玩",value:stats.played.count),
                PlayBreakdown(title:"零时长",value:stats.waiting.count),
                PlayBreakdown(title:"待核实",value:stats.unknown.count)
            ]
            Chart(parts.filter{$0.value>0}) { item in
                SectorMark(angle:.value("游戏数",item.value),innerRadius:.ratio(0.72),angularInset:1.5)
                    .cornerRadius(4).foregroundStyle(by:.value("进度",item.title))
            }.chartForegroundStyleScale(["已玩":Color.accentColor,"零时长":Color.orange,"待核实":Color.secondary])
             .chartLegend(position:.bottom,alignment:.center)
             .chartAngleSelection(value:$selectedCount)
             .frame(height:184)
            if let i=PlayBreakdown.selectedIndex(selectedCount,in:parts) {
                let lists=[stats.played,stats.waiting,stats.unknown]
                let part=parts[i]
                NavigationLink {
                    HomeGameList(title:part.title,games:lists[i],context:context)
                } label:{
                    Text(part.title+" · \(part.value) 款").font(.subheadline.bold()).foregroundStyle(Color.accentColor)
                }.buttonStyle(.borderless)
            }
        }.padding(.vertical,6)
    }
    @ViewBuilder private func expense(_ stats:GameAssets)->some View {
        if let ledger {
            if stats.paidCount>0 {
                LabeledContent("已记录实付 · \(stats.paidCount) 份",value:currency(stats.paidCents))
                if let hourly=stats.hourlyCNY {
                    LabeledContent("每小时成本 · \(stats.timedCount) 份有平台时长",value:hourly.formatted(.currency(code:"CNY")))
                }
                ForEach(stats.spending) {part in
                    VStack(spacing:6) {
                        LabeledContent(part.title,value:currency(part.value)).font(.subheadline)
                        ProgressView(value:Double(part.value),total:Double(max(1,stats.paidCents)))
                    }
                }
            }
            NavigationLink {
                PurchaseEditor(rows:stats.copies,scope:scope,original:ledger) {updated in
                    self.ledger=updated
                }
            } label:{Label("获取方式与实付记录",systemImage:"receipt")}
        } else if failed {
            Button("消费记录读取失败，重试"){reload+=1}
        } else {ProgressView()}
    }
    var body:some View {
        let input=Input(rows:context.rows,links:groups.snapshot.groups,profiles:journal.profiles,catalogue:catalogue,purchases:ledger)
        List {
            if let result {
                Section {overview(result)}
                Section {expense(result)} header:{Text("消费分析")} footer:{Text("实付金额仅保存在本机，不计入账号估值。")}
            } else {ProgressView()}
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"游戏资产"))
         .toolbar(.hidden,for:.tabBar)
         .task(id:reload) {
             do {ledger=try await PurchaseFiles.shared.load(scope);failed=false}
             catch {failed=true}
         }
         .task(id:input) {
             let worker=Task.detached(priority:.userInitiated) {
                 GameAssets(rows:input.rows,links:input.links,profiles:input.profiles,catalogue:input.catalogue,
                            purchases:input.purchases ?? GamePurchases())
             }
             let next=await worker.value
             if !Task.isCancelled {result=next}
         }
    }
}

private func currency(_ cents:Int)->String {(Double(cents)/100).formatted(.currency(code:"CNY"))}

private struct PurchaseEditor:View {
    let rows:[Session],scope:String,original:GamePurchases
    let update:(GamePurchases)->Void
    @State private var ledger:GamePurchases?
    @State private var query=""
    @State private var recorded=false
    @State private var kind=GamePurchases.Access.purchased
    @State private var replaceAmount=false
    @State private var editing:Session?
    @State private var amount=""
    @State private var saving=false
    @State private var confirmDelete=false
    @State private var failed=false
    private var data:GamePurchases {ledger ?? original}
    private func save(_ row:Session,_ value:Int?,kind:GamePurchases.Access?=nil) {
        guard !saving else {return}
        saving=true
        Task {
            defer {saving=false}
            do {
                let next=try await PurchaseFiles.shared.save(scope,original:data,id:row.id,amount:value,kind:kind)
                ledger=next;update(next);editing=nil
            } catch {failed=true}
        }
    }
    var body:some View {
        let items=rows.filter{(!recorded || data.amounts[$0.id] != nil || data.access?[$0.id] != nil) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))}
        List {
            Toggle("仅看已记录",isOn:$recorded)
            ForEach(items) { row in
                Button {
                    amount=data.amounts[row.id].map{String(format:"%.2f",Double($0)/100)} ?? ""
                    kind=data.access?[row.id] ?? .purchased
                    editing=row
                } label:{
                    HStack {
                        VStack(alignment:.leading,spacing:5) {
                            Text(row.title).font(.headline)
                            Text([row.platform,row.account ?? ""].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(data.amounts[row.id].map(currency) ?? data.source(row.id)).foregroundStyle(Color.accentColor)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.searchable(text:$query,prompt:"搜索游戏")
         .modifier(PlayLogPageChrome(title:"实付记录")).toolbar(.hidden,for:.tabBar)
         .sheet(item:$editing) { row in
             NavigationStack {
                 Form {
                     Section(row.title) {
                         Picker("获取方式",selection:$kind) {
                             ForEach(GamePurchases.Access.allCases,id:\.self) {Text($0.rawValue).tag($0)}
                         }
                         if kind == .purchased {
                             TextField("实付金额（元，可留空）",text:$amount).keyboardType(.decimalPad)
                             if !amount.isEmpty && (GamePurchases.cents(amount) ?? 0)<=0 {
                                 Text("请输入大于零的金额，最多两位小数").font(.caption).foregroundStyle(.secondary)
                             }
                         }
                     }
                     if data.amounts[row.id] != nil || data.access?[row.id] != nil {
                         Button("移除这笔记录",role:.destructive){confirmDelete=true}
                     }
                 }.navigationTitle("获取方式与实付").navigationBarTitleDisplayMode(.inline)
                  .toolbar {
                      ToolbarItem(placement:.cancellationAction){Button("取消"){editing=nil}}
                      ToolbarItem(placement:.confirmationAction){
                          Button("保存"){
                              if kind == .purchased && !amount.isEmpty {save(row,GamePurchases.cents(amount),kind:kind)}
                              else if data.amounts[row.id] != nil {replaceAmount=true}
                              else {save(row,nil,kind:kind)}
                          }.disabled(kind == .purchased && !amount.isEmpty && (GamePurchases.cents(amount) ?? 0)<=0)
                      }
                  }.disabled(saving)
                  .confirmationDialog("更改来源将移除原实付金额",isPresented:$replaceAmount,titleVisibility:.visible){
                      Button("更改并移除金额",role:.destructive){save(row,nil,kind:kind)}
                      Button("取消",role:.cancel){}
                  }
                  .confirmationDialog("移除这笔记录？",isPresented:$confirmDelete,titleVisibility:.visible){
                      Button("移除",role:.destructive){save(row,nil)}
                  }.alert("保存失败，请返回游戏资产重新读取",isPresented:$failed){Button("好",role:.cancel){}}
             }.interactiveDismissDisabled(saving)
         }
    }
}
