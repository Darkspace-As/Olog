"""Exercise the actual Steam commit and supplementary phase with in-memory stores."""
import subprocess
from tests.integration.game_accounts import model_sources
from tests.integration.game_recovery import ROOT, declaration


def main():
    file = "Accounts/Accounts.swift"
    session = declaration(file, "struct SteamLoginSession:")
    methods = session[session.index("    private func importGames("):session.index("    private func finishPartial(")]
    pending = session[session.index("    private struct Supplement {"):session.index("    @State private var supplementedProfile:")]
    # Test-only IDs for the synthetic products. No production ledger or web data.
    sources = [s.replace("enum LocalJournal {", "enum DisabledJournal {")
               .replace('fatalError("use explicit fixture IDs")', 'Array(data)')
               for s in model_sources()]
    parts = sources + [
        declaration("Accounts/PlayerShelf.swift", "struct AccountLibraryOverview "),
        declaration("Library/Library.swift", "enum ShelfReading "),
        declaration("Accounts/PlayerShelf.swift", "struct AccountValue "),
        declaration(file, "struct SteamImportStatus "),
        r"""
enum LocalJournal {
    static var rows=[Session]()
    static var writes=0
    static var reject=false
    static func read() throws ->[Session] {rows}
    static func save(_ changes:[Session]) throws ->[Session] {
        precondition(Set(rows.map(\.id)).isDisjoint(with:changes.map(\.id)))
        if reject {throw LedgerError.invalid}
        rows+=changes
        writes+=1
        return rows
    }
}
enum QuoteError:Error {case noData}
@MainActor final class ReferencePrices {
    static let shared=ReferencePrices()
    var calls=0
    func quotes(_ ids:[Int]) async throws -> [Int:Int] {
        precondition([591,602].contains(LocalJournal.rows.count))
        calls+=1
        if calls==2 {throw CancellationError()}
        if calls==4 || calls==5 {throw QuoteError.noData}
        return Dictionary(uniqueKeysWithValues:ids.map{($0,100)})
    }
}
extension LibrarySite {
    func publicPlayer(_ value:String)->String? {value=="id/sample" ? value:nil}
}
extension BrowserProfile {
    static func missingStoreGames(_ ids:[Int]) async ->[Candidate] {
        ids.map{Candidate(title:"Recovered",appId:String($0),cover:"",productKind:$0>602 ? "dlc":"game")}
    }
    func preview(in browser:AccountReading,allowSubset:Bool=false) async throws ->AccountReading {browser}
}
@MainActor final class Driver {
    let profile:BrowserProfile
    let browser:AccountReading
    var local=true
    var status=SteamImportStatus()
    var written=[BrowserProfile]()
    var current=true
    var refuseSnapshot=false
    var countsAvailable=true
    init(_ read:AccountReading) {profile=read.profile;browser=read}
    func valid(_ ticket:UUID)->Bool {!Task.isCancelled}
    func isCurrent()->Bool {current}
    func save(_ value:BrowserProfile)->Bool {
        if refuseSnapshot {return false}
        written.append(value)
        return true
    }
    var owned:[Int]?
    func storeSnapshot(_ owner:String) async ->SteamStoreReading {
        precondition(owner=="id/sample" && LocalJournal.writes>=1)
        return countsAvailable ? SteamStoreReading(state:"matched",owned:owned,wishes:Array(700...711),wishCount:12,cart:0):SteamStoreReading(state:"login")
    }
    private var supplementedProfile:BrowserProfile?
    private var supplement:Supplement?
""",
        pending,
        methods,
        r"""
    func begin() async throws {try await importGames(UUID())}
    func resume() async throws {try await enrich(UUID())}
}
@MainActor func test() async throws {
    let old=BrowserProfile(site:.steam,alias:"fixture",id:UUID())
    let items=(1...602).map {Candidate(title:"Example",appId:String($0),cover:"",minutes:$0<=197 ? 20:nil)}
    func make(_ n:Int) throws ->Driver {
        try Driver(AccountReading(old,rows:Array(items.prefix(n)),owner:"id/sample",name:nil,expected:602))
    }
    let partial=try make(197)
    do {try await partial.begin();preconditionFailure()} catch is SteamReadFailure {}
    precondition(partial.written.isEmpty && LocalJournal.writes==0)
    let refused=try make(602)
    refused.refuseSnapshot=true
    do {try await refused.begin();preconditionFailure()} catch {}
    precondition(LocalJournal.rows.isEmpty && ReferencePrices.shared.calls==0)
    let stale=try make(602)
    stale.current=false
    do {try await stale.begin();preconditionFailure()} catch LedgerError.stale {}
    precondition(stale.written.isEmpty && LocalJournal.writes==0)
    LocalJournal.reject=true
    let disk=try make(602)
    do {try await disk.begin();preconditionFailure()} catch LedgerError.invalid {}
    precondition(!disk.status.committed && disk.written.last?.library.count==602 && LocalJournal.writes==0)
    LocalJournal.reject=false
    let full=try make(602)
    do {try await full.begin();preconditionFailure()} catch is CancellationError {}
    precondition(full.status.committed && !full.status.done && full.status.processed==40)
    precondition(full.written.last?.library.count==602 && LocalJournal.rows.count==602)
    try await full.resume()
    precondition(LocalJournal.writes==1 && full.status.done && full.status.supplementalIssue)
    precondition(full.written.last?.steamWishlistCount==12 && full.written.last?.steamCartCount==0)
    print("PASS: short read and failed snapshot leave journal untouched, 602 saved before pricing, interrupted batch resumes once")
    let reopened=try Driver(AccountReading(full.written.last!,rows:items,owner:"id/sample",name:nil,expected:602))
    reopened.countsAvailable=false
    try await reopened.begin()
    precondition(reopened.status.done && LocalJournal.writes==1 && LocalJournal.rows.count==602)
    precondition(reopened.written.last?.steamWishlistCount==12 && reopened.written.last?.steamCartCount==0)
    LocalJournal.rows=[];LocalJournal.writes=0
    let scan=try AccountReading(old,rows:Array(items.prefix(591)),owner:"id/sample",name:nil,expected:602,verifiedSubset:true)
    precondition((try? scan.checkedSteamOwner())==nil)
    let subset=Driver(scan)
    try await subset.begin()
    precondition(subset.status.done && subset.status.missing==11 && subset.status.read==591)
    precondition(LocalJournal.rows.count==591 && subset.written.last?.issue != nil)
    let reopenedPartial=try JSONDecoder().decode(BrowserProfile.self,from:JSONEncoder().encode(subset.written.last!))
    precondition(reopenedPartial.pendingSteamCount==11)
    let retry=try Driver(AccountReading(subset.written.last!,rows:items,owner:"id/sample",name:nil,expected:602))
    try await retry.begin()
    precondition(LocalJournal.rows.count==602 && LocalJournal.writes==2 && retry.status.missing==0)
    precondition(retry.written.last?.pendingSteamCount==nil)
    let shortAgain=try Driver(AccountReading(retry.written.last!,rows:Array(items.prefix(591)),owner:"id/sample",name:nil,expected:602,verifiedSubset:true))
    try await shortAgain.begin()
    precondition(shortAgain.written.last?.library.count==602 && LocalJournal.rows.count==602 && LocalJournal.writes==2)
    precondition(shortAgain.written.last?.pendingSteamCount==11)
    print("PASS: verified 591 saved, 11 backfilled once, subsequent short read preserves all 602")
    LocalJournal.rows=[];LocalJournal.writes=0
    let backfill=Driver(scan)
    backfill.owned=Array(1...604)
    try await backfill.begin()
    precondition(backfill.status.missing==0 && LocalJournal.rows.count==602 && backfill.written.last?.pendingSteamCount==nil)
    precondition(backfill.written.last?.steamWishlistIDs==Array(700...711))
    let unmatched=SteamStoreReading(state:"mismatch",owned:Array(1...604),wishCount:0,cart:7)
    var copy=backfill.written.last!
    unmatched.apply(to:&copy)
    precondition(copy.steamWishlistCount==12 && copy.steamCartCount==0 && unmatched.missing(in:scan.rows).isEmpty)
    SteamStoreReading(state:"matched",cart:2,cartTitles:["Sample A","Sample B"]).apply(to:&copy)
    precondition(copy.steamCartTitles?.count==2 && copy.steamCartCount==2)
    SteamStoreReading(state:"matched",cart:0).apply(to:&copy)
    precondition(copy.steamCartTitles==nil && copy.steamCartCount==0)
    let catalog=Data(#"{"response":{"store_items":[{"item_type":0,"type":0,"id":602,"appid":602,"name":"Game"},{"item_type":0,"type":4,"id":603,"appid":603,"name":"DLC"}]}}"#.utf8)
    precondition(SteamStoreReading.catalogue(catalog,requested:[602,603])?.map(\.id)==["602"])
    print("PASS: store matches 11 base games only, skips DLC and mismatched shop, saves real wishlist")
    print("PASS: stale profile refused, failed save leaves recoverable snapshot, re-read preserves counts and skips duplicates")
}
try await test()
""",
    ]
    subprocess.run(["swift", "-"], input="\n".join(parts), text=True, cwd=ROOT.parent, check=True, timeout=150)


if __name__ == "__main__":
    main()
