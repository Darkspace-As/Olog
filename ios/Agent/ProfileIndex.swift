import Foundation

// Indexes, not ownership records. A product link describes the work, never a purchase.
struct ComputerGame: Identifiable {
    let device:String
    let game:AgentGame
    let archive:AgentDeviceArchive
    let product:GroupMember?
    let playedMS:Int64
    let latest:Int64
    let media,saves,medals:Int
    let thumbnail:String?
    var observations=[AgentObservedSession]()
    var bestSheet:AgentMedalSheet?=nil
    var id:String {device+":"+game.id}
    var deviceName:String {"电脑 "+String(device.prefix(8))}
}

struct ComputerSnapshot {
    let revision=UUID()
    var games=[ComputerGame]()
    var activity=[Session]()
    var warning:String?
    static func read() async throws -> Self {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture=simulatorFixture(ProcessInfo.processInfo.arguments) {return fixture}
        #endif
        let index=try await AgentVault.shared.read()
        guard !index.devices.isEmpty else {return Self()}
        let receipts=try? ProjectionReceiptStore.local.read()
        var result=make(index,receipts:receipts ?? [])
        if receipts==nil {
            result.activity=[]
            result.warning="回执读取失败，已暂停合并电脑场次"
        }
        return result
    }

    static func make(_ index:AgentArchiveIndex,receipts:Set<String>)->Self {
        var result=Self()
        for device in index.devices.keys.sorted() {
            guard let archive=index.devices[device] else {continue}
            let plays=Dictionary(grouping:archive.sessions.values.map(\.row),by:\.game_id)
            let products=Dictionary(grouping:archive.products.values.map(\.row),by:\.game_id)
            let media=Dictionary(grouping:archive.assets.values.map(\.row).filter{
                ["screenshot","recording","artwork"].contains($0.kind)
            },by:\.game_id)
            let saves=Dictionary(grouping:archive.save_versions.values.map(\.row),by:\.game_id)
            let sheets=Dictionary(grouping:(archive.achievements ?? [:]).values.map(\.row),by:\.game_id)
            for game in archive.gameList {
                let sessions=plays[game.id] ?? []
                let links=Set((products[game.id] ?? []).compactMap { value -> GroupMember? in
                    guard ["Steam","Epic","GOG"].contains(value.provider),!value.product_id.isEmpty else {return nil}
                    return GroupMember(platform:value.provider.lowercased(),appId:value.product_id)
                })
                let images=media[game.id] ?? []
                let thumb=images.filter{$0.thumbnail != nil}.max{$0.created_at<$1.created_at}?.thumbnail
                let ms=sessions.reduce(Int64(0)) { sum,item in
                    let (value,overflow)=sum.addingReportingOverflow(item.observed_run_ms)
                    return overflow ? Int64.max:value
                }
                let local=ComputerGame(device:device,game:game,archive:archive,product:links.count==1 ? links.first:nil,
                    playedMS:ms,latest:(sessions.map(\.end_ms).max() ?? 0)/1000,media:images.count,
                    saves:saves[game.id]?.count ?? 0,medals:sheets[game.id]?.count ?? 0,thumbnail:thumb,
                    observations:sessions,bestSheet:AgentMedalSheet.representative(sheets[game.id] ?? []))
                result.games.append(local)
                for item in sessions {
                    // Keep exact milliseconds in the archive. Only place a continuous
                    // interval on the shared second-resolution calendar.
                    guard item.start_ms>=0,item.end_ms>item.start_ms,item.end_ms<253402300800000,
                          item.observed_run_ms==item.end_ms-item.start_ms,item.observed_run_ms>=1000 else {continue}
                    let id="agent-"+agentHash(Data((device+":"+item.id).utf8))
                    if receipts.contains(id) {continue}
                    let start=Int(item.start_ms/1000)
                    result.activity.append(Session(id:id,title:game.title,platform:"本地",device:local.deviceName,
                        start:start,end:start+Int(item.observed_run_ms/1000),rev:0,appId:"pc:"+local.id))
                }
            }
        }
        result.activity.sort { $0.start==$1.start ? $0.id<$1.id:$0.start<$1.start }
        result.games.sort{ $0.latest==$1.latest ? $0.id<$1.id:$0.latest>$1.latest }
        return result
    }

    // Read-only overlay. Never add to a journal, a transfer payload or an account.
    func supplement(_ rows:[Session])->[Session] {
        guard !activity.isEmpty else {return []}
        let fixed=rows.filter(\.countsAsPlay).sorted{$0.start<$1.start}
        var seen=Set(rows.map(\.id)),cursor=0,last=0
        return activity.filter { item in
            guard seen.insert(item.id).inserted,item.start>=last else {return false}
            while cursor<fixed.count && fixed[cursor].end<=item.start {cursor+=1}
            guard cursor==fixed.count || fixed[cursor].start>=item.end else {return false}
            last=item.end
            return true
        }
    }
}

struct GameEditionSet:Identifiable {
    let id,title:String
    var online=[Session]()
    var local=[ComputerGame]()
    var latest=0
    var count:Int {online.count+local.count}
    var sources:String {
        var names=Set(online.map(\.platform)).sorted()
        if !local.isEmpty {names.append("本地")}
        return names.joined(separator:" · ")
    }
    static func catalogue(_ rows:[Session],groups:[GameGroup],games:[ComputerGame])->[Self] {
        let identity=GameIdentity(rows,links:groups)
        let owned=rows.filter{$0.kind=="library" && $0.deleted != true}.sorted{$0.id<$1.id}
        var keys=[GroupMember:String]()
        var result=[String:Self]()
        for (key,versions) in identity.groups(owned) {
            var item=Self(id:key,title:identity.title(versions))
            item.online=versions
            result[key]=item
            for version in versions {
                if let id=version.appId,!id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                   let member=identity.member(version) {keys[member]=key}
            }
        }
        for row in rows where row.countsAsPlay {
            let key=identity.key(row)
            if let last=result[key]?.latest,row.end>last {result[key]?.latest=row.end}
        }
        for game in games {
            let key=game.product.map { keys[$0] ?? "product:\($0.platform):\($0.appId)" } ?? "pc:"+game.id
            var next=result[key] ?? Self(id:key,title:game.game.title)
            next.latest=max(next.latest,Int(game.latest))
            next.local.append(game)
            result[key]=next
        }
        return result.values.sorted {
            if $0.latest != $1.latest {return $0.latest>$1.latest}
            let order=$0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id<$1.id:order == .orderedAscending
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension ComputerSnapshot {
    /// In-memory simulator fixtures. Never import test records into the vault.
    static func simulatorFixture(_ arguments: [String], now: Date = .now) -> Self? {
        if arguments.contains("-PlayLogEmptyComputerTest") { return Self() }
        guard arguments.contains("-PlayLogComputerShelfTest") else { return nil }
        let end = Int64(now.timeIntervalSince1970 - 60) * 1000
        let game = AgentGame(id: "game", title: "Orbit 01", platform: "Local", enabled: true)
        let session = AgentObservedSession(id: "one", game_id: game.id, installation_id: "one", end_reason: "exit",
            start_ms: end - 5_400_000, end_ms: end, observed_run_ms: 5_400_000,
            foreground_observed_ms: 0, foreground_known_ms: 0)
        let award = AgentMedal(id: "one", name: "首次出发", description: "", progress: "", state: "unlocked",
            hidden: false, observed_at: end / 1000, unlocked_at: end / 1000)
        let sheet = AgentMedalSheet(game_id: game.id, profile_id: "one", product_id: "50", source: "cache",
            observed_at: end / 1000, read_at: end / 1000, earned: 1, total: 1, complete: true, entries: [award])
        let archive = AgentDeviceArchive(achievements: ["one": AgentRecord(cursor: 1, row: sheet)],
            games: ["one": AgentRecord(cursor: 1, row: game)], installations: [:], products: [:],
            sessions: ["one": AgentRecord(cursor: 1, row: session)], assets: [:], media_events: [:],
            save_versions: [:], steam_history: [:], steam_builds: [:], steam_shortcuts: [:], steam_details: [:], legacy: [:])
        return make(AgentArchiveIndex(version: 1, receipts: [:], cursors: [:], devices: ["fixture": archive]), receipts: [])
    }
}
#endif
