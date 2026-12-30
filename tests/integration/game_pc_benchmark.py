"""Run with python3 -m tests.integration.game_pc_benchmark.

Synthetic Foundation model timings only, no claims about phone UI frame rates.
"""
import subprocess
import tempfile
from pathlib import Path

from tests.integration.game_pc_profile import foundation


RUNNER = r"""
import Dispatch

func measure<T>(_ task:()->T) ->(T,Double) {
    let t=DispatchTime.now().uptimeNanoseconds
    let result=task()
    return (result,Double(DispatchTime.now().uptimeNanoseconds-t)/1_000_000)
}

func bench(_ count:Int) {
    var games=[String:AgentRecord<AgentGame>]()
    var links=[String:AgentRecord<AgentProduct>]()
    var plays=[String:AgentRecord<AgentObservedSession>]()
    var online=[Session]()
    let epoch:Int64=1_800_000_000
    let window=ComputerPeriod(now:Date(timeIntervalSince1970:Double(epoch)))
    for i in 1...count {
        let key=String(i), title=(i%2==0 ? "探索之旅 ":"Orbit ")+String((i*7919)%count)
        let game=AgentGame(id:key,title:title,platform:"Local",enabled:true)
        games[key]=AgentRecord(cursor:1,row:game)
        links[key]=AgentRecord(cursor:1,row:AgentProduct(game_id:key,provider:"Steam",product_id:key,profile_id:nil))
        let end=epoch*1000-Int64(i)*60000
        let duration=Int64(i%811+1)*1000
        let play=AgentObservedSession(id:key,game_id:key,installation_id:key,end_reason:"exit",
            start_ms:end-duration,end_ms:end,observed_run_ms:duration,foreground_observed_ms:0,foreground_known_ms:0)
        plays[key]=AgentRecord(cursor:1,row:play)
        online.append(Session(id:key,title:title,platform:"Steam",device:"",start:0,end:0,rev:1,kind:"library",appId:key))
    }
    let archive=AgentDeviceArchive(games:games,installations:[:],products:links,sessions:plays,assets:[:],
        media_events:[:],save_versions:[:],steam_history:[:],steam_builds:[:],steam_shortcuts:[:],steam_details:[:],legacy:[:])
    let source=AgentArchiveIndex(version:1,receipts:[:],cursors:[:],devices:["demo":archive])
    var timings=[[Double]]()
    for _ in 0..<5 {
        let (snapshot,indexTime)=measure{ComputerSnapshot.make(source,receipts:[])}
        let (overview,overviewTime)=measure{ComputerOverview(snapshot.games,period:window)}
        let (sorted,sortTime)=measure{ComputerFilter().results(overview.lines,ratings:[:])}
        let (matches,searchTime)=measure{ComputerFilter(query:"探索之旅").results(overview.lines,ratings:[:])}
        let (editions,editionTime)=measure{GameEditionSet.catalogue(online,groups:[],games:snapshot.games)}
        precondition(snapshot.games.map{$0.game.id} == (1...count).map{String($0)})
        precondition(sorted.count==count && matches.count==count/2)
        precondition(zip(sorted,sorted.dropFirst()).allSatisfy{$0.item.playedMS >= $1.item.playedMS})
        precondition(editions.count==count && editions.allSatisfy{$0.count==2})
        timings.append([indexTime,overviewTime,sortTime,searchTime,editionTime])
    }
    let names=["snapshot","overview","total_sort","search_and_sort","combined"]
    print("games",count,"runs",timings.count)
    for (i,name) in names.enumerated() {
        let values=timings.map{$0[i]}.sorted()
        print(name,"median_ms",String(format:"%.2f",values[2]),"max_ms",String(format:"%.2f",values[4]))
    }
}
bench(1_000)
bench(10_000)
"""


def main():
    with tempfile.TemporaryDirectory() as folder:
        main_file = Path(folder) / "main.swift"
        binary = Path(folder) / "benchmark"
        main_file.write_text("\n".join(foundation() + [RUNNER]))
        subprocess.run(["swiftc", "-O", str(main_file), "-o", str(binary)], check=True, timeout=240)
        subprocess.run([str(binary)], check=True, timeout=180)


if __name__ == "__main__":
    main()
