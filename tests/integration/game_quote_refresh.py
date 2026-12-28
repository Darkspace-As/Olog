"""Run the iOS refresh loop with in-memory quotes and no network or local journal."""
import subprocess
from tests.integration.game_recovery import ROOT, declaration


def main():
    source = (ROOT / "Library/PriceWatch.swift").read_text(encoding="utf-8")
    loop = source[source.index("    @MainActor func list("):source.index("    @MainActor func alerts(")]
    parts = [
        "import Foundation",
        declaration("Library/PriceWatch.swift", "struct PricePoint:"),
        declaration("Library/PriceWatch.swift", "struct PriceLow:"),
        declaration("Library/PriceWatch.swift", "struct WatchedGame:"),
        r"""
enum SyncProblem:Error {case rejected}
@MainActor enum SteamStore {
    enum Failure:Error {case invalid,throttled}
    struct Item {let id:Int}
    static var calls=[Int]()
    static var problem:Error = Failure.invalid
    static func details(_ id:Int,region:String) async throws -> Item {
        calls.append(id)
        if id==1 {throw problem}
        return Item(id:id)
    }
}
@MainActor enum LocalPriceBook {
    struct Book {
        var retryAfter:Int?
        var games=(1...10).map{WatchedGame(appid:$0,region:"cn",name:"item",image:"",added:1,checked:$0)}
    }
    static var book=Book()
    static func read() throws -> Book {book}
    static func write(_ value:Book) throws {book=value}
    static func observe(_ item:SteamStore.Item,region:String,in next:inout Book) {
        next.games[item.id-1].checked=Int(Date().timeIntervalSince1970)
    }
}
struct Fixture {
    var base:URL?=nil
    func request(_ path:String) async throws -> [WatchedGame] {fatalError("no remote requests")}
""",
        loop,
        r"""
}
@MainActor func verify() async throws {
    let client=Fixture()
    let rows=try await client.list(refresh:true)
    precondition(SteamStore.calls==Array(1...8) && rows[0].failed==1 && rows[1].checked>2)
    _=try await client.list(refresh:true)
    precondition(SteamStore.calls==Array(1...10))
    for error in [SteamStore.Failure.throttled as Error,URLError(.notConnectedToInternet)] {
        LocalPriceBook.book = .init()
        SteamStore.calls=[]
        SteamStore.problem=error
        _=try await client.list(refresh:true)
        _=try await client.list(refresh:true)
        precondition(SteamStore.calls==[1] && LocalPriceBook.book.retryAfter != nil)
    }
    LocalPriceBook.book = .init()
    SteamStore.calls=[]
    SteamStore.problem=CancellationError()
    do {_=try await client.list(refresh:true);preconditionFailure("ignored cancellation")}
    catch is CancellationError {}
    precondition(LocalPriceBook.book.games[0].failed==0 && SteamStore.calls==[1])
    print("PASS: delisted item skipped, 8-item cap, no starvation, offline and throttled backoff, cancellation")
}
try await verify()
""",
    ]
    subprocess.run(["swift", "-"], input="\n".join(parts), text=True, cwd=ROOT.parent, check=True, timeout=90)


if __name__ == "__main__":
    main()
