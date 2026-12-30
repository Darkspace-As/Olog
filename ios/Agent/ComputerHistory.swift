import Foundation

/// Session overlap is resolved only for intervals actually observed end to end.
/// Discontinuous samples stay visible with their measured duration.
struct ComputerHistory {
    enum Source:String,CaseIterable {case all="全部", online="平台", local="本地"}
    enum Kind {
        case platform(Session)
        case play(ComputerGame,AgentObservedSession)
        case image(ComputerGame,AgentAsset,archived:Bool)
        case save(ComputerGame,AgentSave)
        case award(ComputerGame,AgentMedalSheet,AgentMedal)
        case note(ComputerGame)
    }
    struct Event:Identifiable {
        let id:String
        let at:Int64
        let through:Int64?
        let kind:Kind
        var isLocal:Bool {
            if case .platform = kind {return false}
            return true
        }
    }
    struct Day:Identifiable {
        let id:Date?
        let events:[Event]
        let distinctMS:Int64?
    }
    let events:[Event]
    let platformMinutes:Int?
    let distinctMS:Int64?
    let days:[Day]
    let truncated:Bool

    static func union(_ sorted:[Event],within:Range<Int64>?=nil)->Int64? {
        var last:Int64=0, sum:Int64=0, found=false
        for event in sorted {
            guard let through=event.through else {continue}
            let start=max(event.at,within?.lowerBound ?? 0)
            let end=min(through,within?.upperBound ?? Int64.max)
            guard end>start else {continue}
            found=true
            if end>last {
                sum=ComputerPeriod.sum(sum,end-max(start,last))
                last=end
            }
        }
        return found ? sum:nil
    }

    static func collect(_ work:GameEditionSet,notes:[String:Date]) ->[Event] {
        var list=[Event]()
        func add(_ id:String,_ second:Int64,_ kind:Kind) {
            let ms=second>0 && second<253402300800 ? second*1000:0
            list.append(Event(id:id,at:ms,through:nil,kind:kind))
        }
        for row in work.sessions where row.countsAsPlay && row.end<253402300800 {
            list.append(Event(id:"p:"+row.id,at:Int64(row.start)*1000,through:Int64(row.end)*1000,kind:.platform(row)))
        }
        for game in work.local {
            let key=game.id+":", archive=game.archive
            for row in game.observations {
                let complete=row.start_ms>=0 && row.end_ms>row.start_ms && row.end_ms<253402300800000 &&
                    row.observed_run_ms==row.end_ms-row.start_ms
                let start=row.start_ms>=0 && row.start_ms<253402300800000 ? row.start_ms:0
                list.append(Event(id:key+"p:"+row.id,at:start,through:complete ? row.end_ms:nil,kind:.play(game,row)))
            }
            var captures=[String:Int64]()
            for record in archive.media_events.values where record.row.game_id==game.game.id {
                if let at=record.row.captured_at,at>0 {
                    captures[record.row.asset_id]=min(captures[record.row.asset_id] ?? at,at)
                }
            }
            for record in archive.assets.values where record.row.game_id==game.game.id {
                let asset=record.row
                if ["screenshot","recording","artwork"].contains(asset.kind) {
                    add(key+"m:"+asset.id,captures[asset.id] ?? asset.created_at,.image(game,asset,archived:captures[asset.id]==nil))
                }
            }
            for record in archive.save_versions.values where record.row.game_id==game.game.id {
                let save=record.row
                add(key+"s:"+save.id,save.created_at,.save(game,save))
            }
            for sheet in archive.medals(for:game.game.id) {
                for award in sheet.entries where award.state=="unlocked" {
                    add(key+"a:"+sheet.id+":"+award.id,award.unlocked_at ?? 0,.award(game,sheet,award))
                }
            }
            if let date=notes[game.id] {add(key+"note",Int64(date.timeIntervalSince1970),.note(game))}
        }
        return list.sorted{$0.at==$1.at ? $0.id<$1.id:$0.at<$1.at}
    }

    init(work:GameEditionSet, source:Source, notes:[String:Date]=[:], calendar:Calendar = .current) {
        let rows=Self.collect(work,notes:notes).filter {
            source == .all || ($0.isLocal ? source == .local:source == .online)
        }
        events=rows
        platformMinutes=source == .local ? nil:work.online.compactMap(\.minutes).filter{$0>=0}.max()
        distinctMS=Self.union(rows)
        var groups=[Date:[Event]](), undated=[Event]()
        var remaining=100_000,limited=false
        for event in rows {
            guard event.at>0 else {undated.append(event);continue}
            let start=Date(timeIntervalSince1970:Double(event.at)/1000)
            var day=calendar.startOfDay(for:start)
            groups[day,default:[]].append(event)
            if let end=event.through {
                // Do not expand malformed, centuries-long intervals into millions of rows.
                for _ in 0..<366 {
                    guard let next=calendar.date(byAdding:.day,value:1,to:day),
                          Int64(next.timeIntervalSince1970)*1000<end else {break}
                    if remaining==0 {limited=true;break}
                    remaining-=1
                    groups[next,default:[]].append(event)
                    day=next
                }
                if let next=calendar.date(byAdding:.day,value:1,to:day),Int64(next.timeIntervalSince1970)*1000<end {limited=true}
            }
        }
        var result=[Day]()
        for date in groups.keys.sorted(by:>) {
            guard let items=groups[date],let end=calendar.date(byAdding:.day,value:1,to:date) else {continue}
            let range=(Int64(date.timeIntervalSince1970)*1000)..<(Int64(end.timeIntervalSince1970)*1000)
            let clipped=items.map { row -> Event in
                guard let finish=row.through else {return row}
                return Event(id:row.id,at:max(row.at,range.lowerBound),through:min(finish,range.upperBound),kind:row.kind)
            }
            result.append(Day(id:date,events:Array(clipped.reversed()),distinctMS:Self.union(items,within:range)))
        }
        if !undated.isEmpty {result.append(Day(id:nil,events:undated,distinctMS:nil))}
        truncated=limited
        days=result
    }
}
