"""Exercise iOS library, lifetime and recommendation logic with Swift, offline.

Run python3 -m tests.integration.game_library. No app, UI framework or login.
"""
import subprocess

from tests.integration.game_accounts import model_sources
from tests.integration.game_recovery import ROOT, declaration


def main():
    activity = declaration("Library/Library.swift", "enum SteamActivityService ")
    parts = model_sources() + [
        declaration("Accounts/PlayerShelf.swift", "struct AccountLibraryOverview "),
        *(declaration("Library/Library.swift", name) for name in (
            "private func hours(", "struct SteamGameActivity:", "struct SteamAccountActivity:",
            "struct SteamObservation ", "enum ShelfReading ", "struct ShelfSelection:",
            "struct ShelfGame:", "struct ShelfQuery:", "struct ShelfResult ",
        )),
        "enum SteamActivityService {\n" + activity[activity.index("    static func index("):],
        *(declaration("Library/GameGroups.swift", name) for name in (
            "struct GroupMember:", "struct GameGroup:", "struct GroupSnapshot:",
        )),
        (ROOT / "Library/GameIdentity.swift").read_text(encoding="utf-8"),
        declaration("Library/LibraryIndex.swift", "struct VersionIndex "),
        declaration("App/PlayLog.swift", "func playedSeconds("),
        declaration("Journal/PlayerJournal.swift", "struct GameMetadata:"),
        declaration("Journal/Insights.swift", "struct ReportRanking:"),
        declaration("Journal/TodayModules.swift", "struct DayActivitySnapshot "),
        (ROOT / "PlayDays.swift").read_text(encoding="utf-8"),
        declaration("Journal/HomeSnapshot.swift", "struct PlayBreakdown:"),
        declaration("Journal/HomeSnapshot.swift", "struct LibraryPlaytime "),
        "enum PublicArtworkSession { static func allows(_ url: URL) -> Bool { fatalError() } }",
        "enum StoreArticle {}",
        declaration("Library/SteamStore.swift", "struct StoreItem:"),
        declaration("Library/DiscoveryFeed.swift", "enum DiscoveryFeed "),
        r"""
func copy(_ platform:String, _ id:String, _ title:String, _ minutes:Int?=nil) -> Session {
    Session(id:platform+id,title:title,platform:platform,device:"fixture",start:0,end:0,rev:1,
            account:"A",kind:"library",appId:id,minutes:minutes)
}
let steam=copy("Steam","71","Test Game™",120)
let gog=copy("GOG","71","test game",90)
let epic=copy("Epic","A1","测试游戏",5)
let dlc=copy("Epic","D1","Test Game")
let other=copy("GOG","201","Test Game II")
var account=BrowserProfile(site:.epic,alias:"A",id:UUID())
try account.receive([Candidate(title:epic.title,appId:"A1",cover:"",steamMetadataID:71),
                     Candidate(title:dlc.title,appId:"D1",cover:"",productKind:"dlc")])
let catalogue=CatalogueVersionIndex([account])
let rows=[steam,gog,epic,dlc,other]
func suggestions(_ source:[Session], _ groups:[GameGroup]=[]) -> VersionIndex {
    VersionIndex(.init(entries:source,snapshot:GroupSnapshot(groups:groups),catalogue:catalogue))
}
let index=suggestions(rows)
precondition(index.suggestions.count==1 && index.suggestions[0].choices.count==3)
precondition(index.source.snapshot.groups.isEmpty)
let keys=index.suggestions[0].choices.map(\.id)
let merged=index.merging(keys)!
precondition(merged.count==1 && merged[0].members.count==3)
precondition(suggestions(rows,merged).suggestions.isEmpty)
precondition(suggestions([steam,gog,copy("Steam","82",steam.title)]).suggestions.isEmpty)
precondition(suggestions([steam,copy("Steam","82",steam.title)]).suggestions.isEmpty)
precondition(suggestions([steam,copy("GOG","71","Test Game Deluxe")]).suggestions.isEmpty)
precondition(suggestions([steam,dlc]).suggestions.isEmpty)
var deleted=gog
deleted.deleted=true
var session=gog
session.kind=nil;session.start=20;session.end=100
precondition(suggestions([steam,deleted,session]).suggestions.isEmpty)
let many=(1...10000).map{copy("Steam",String($0),"Game \($0)")}
precondition(suggestions(many).suggestions.isEmpty)
print("PASS: cross-store matches, ambiguity, DLC, ownership, confirmed grouping and 10k singletons")

var steamAccount=BrowserProfile(site:.steam,alias:"A",id:UUID())
try steamAccount.receive([Candidate(title:steam.title,appId:"71",cover:"",minutes:120,earned:8,total:8)])
let same=BrowserProfile(site:.steam,alias:"waiting",id:UUID())
let accounts=[account,steamAccount,same]
let selected=ShelfSelection(steamAccount)
precondition(selected.player(in:accounts)?.id==steamAccount.id)
precondition(ShelfSelection.all.player(in:accounts)==nil)
precondition(ShelfSelection(platform:"全部",account:"A") == .all)
var profile=PersonalProfile(identity:PersonalIdentity(steam))
profile.rating=9;profile.collections=["Finished"]
let shelfRows=[steam,epic,gog,other,deleted,session]
let visible=ShelfSelection.visibleRows(shelfRows,hiding:[steamAccount])
precondition(visible==[epic,gog,other,session])
precondition(ShelfSelection.visibleRows(shelfRows,hiding:[]).count==5)
func shelf(_ selection:ShelfSelection,_ segment:String="拥有游戏",_ query:String="",_ collection:String="")->ShelfResult {
    ShelfQuery(entries:shelfRows,groups:merged,profiles:[profile],observations:[],
               platform:selection.platform,account:selection.account,order:"总时长",search:query,
               progressFilter:"",collectionFilter:collection,day:.now,
               catalogue:CatalogueVersionIndex(accounts),segment:segment).result()
}
precondition(shelf(.all).games.count==2 && shelf(.all).platformMinutes==120)
precondition(shelf(.all).seconds==80 && shelf(.all).count==1)
precondition(shelf(.all).perfect==1 && shelf(.all).earned==8)
precondition(shelf(selected).games.count==1 && shelf(selected).games.first?.rating==9)
precondition(shelf(selected,"我的评分").games.count==1 && shelf(selected,"完美通关").games.count==1)
precondition(shelf(ShelfSelection(account),"我的评分").games.isEmpty)
precondition(shelf(ShelfSelection(same)).games.isEmpty)
precondition(shelf(ShelfSelection(account),"拥有游戏","A1").games.count==1)
precondition(shelf(.all,"拥有游戏","","Finished").games.count==1)
precondition(shelf(.all).accountChoices==[["Epic","A"],["GOG","A"],["Steam","A"]])
print("PASS: unified profile shelf, scoped aliases, pending imports, merged totals, ratings, perfect and collection filters")

var cal=Calendar(identifier:.gregorian)
cal.timeZone=TimeZone(secondsFromGMT:0)!
let day=Date(timeIntervalSince1970:2*86400)
let midnight=Int(day.timeIntervalSince1970)
var night=session
night.start=midnight-1800;night.end=midnight+1200;night.achievement="Completed"
var incoming=steam
incoming.rev=0
var plan=AccountImport()
plan.changes=[incoming]
let saved=plan.rowsForSave(now:day)
let history=[night,deleted,gog]+saved
let snapshot=DayActivitySnapshot(rows:history,day:day,calendar:cal)
precondition(snapshot.plays==[night] && snapshot.imports==saved && snapshot.achievementNotes==[night])
let previous=DayActivitySnapshot(rows:history,day:day.addingTimeInterval(-86400),calendar:cal)
precondition(previous.plays==[night] && previous.imports.isEmpty && previous.achievementNotes.isEmpty)
precondition(daily(history,count:2,ending:day,calendar:cal).map(\.seconds)==[1800,1200])
print("PASS: history dates, midnight clipping, saved imports, achievement notes and unknown dates")

let summary=LibraryPlaytime(rows,identity:GameIdentity(rows,links:merged))
precondition(summary.seconds==7200 && summary.played==1 && summary.parts.count==1)
let expanded=(1...8).map{copy("GOG",String($0),"Entry \($0)",$0)}+[deleted,session]
let slices=LibraryPlaytime(expanded,identity:GameIdentity(expanded))
precondition(slices.played==8 && slices.seconds==36*60 && slices.parts.count==6)
precondition(slices.parts.reduce(0){$0+$1.value}==slices.seconds)
precondition(PlayBreakdown.times(rows,calendar:.current).allSatisfy{$0.value==0})
precondition(playedSeconds(rows+[session])==80)
print("PASS: lifetime slices, overlapping versions, no fabricated sessions or dates")

var sellers=(1...8).map{StoreItem(id:$0,name:"Title \($0)")}
sellers[0].comingSoon=true
sellers[1].productType="dlc"
sellers[2].searchPositivePercent=45
sellers[3].searchPositivePercent=90;sellers[3].reviewCount=13500
sellers[4].searchPositivePercent=80;sellers[4].reviewCount=23000
let section=["热销":sellers+[sellers[4]],"新品":[StoreItem(id:22,name:"Low reach")]]
let first=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:0)
let next=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:1)
precondition(first.map(\.id)==[4,5,6,7] && next.first?.id==5)
let empty=DiscoveryFeed.recommended(["新品":[sellers[3],sellers[5]]],owned:[],genres:[],period:0)
precondition(empty.map(\.id)==[4])
let last=DiscoveryFeed.recommended(section,owned:[4,5,6,7],genres:[],period:0)
precondition(last.map(\.id)==[8,4])
let combined=DiscoveryFeed.merge([StoreItem(id:2,name:"Item")],with:[sellers[1]],board:"热销")
precondition(DiscoveryFeed.recommended(["热销":combined],owned:[],genres:[],period:0).isEmpty)
print("PASS: top sellers, rated fallback, rotation and exclusions")
""",
    ]
    subprocess.run(["swift", "-"], input="\n".join(parts), text=True,
                   encoding="utf-8", cwd=ROOT.parent, check=True, timeout=120)


if __name__ == "__main__":
    main()
