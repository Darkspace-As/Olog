"""Exercise iOS library, lifetime and recommendation logic with Swift, offline.

Run python3 -m tests.integration.game_library. No app, UI framework or login.
"""
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from tests.integration.game_accounts import model_sources
from tests.integration.game_recovery import ROOT, declaration


def main():
    activity = declaration("Library/Library.swift", "enum SteamActivityService ")
    profile = (ROOT / "Accounts/PlatformProfiles.swift").read_text(encoding="utf-8")
    owner = profile.index("    func publicPlayer(")
    parts = model_sources() + [
        "extension LibrarySite {\n" + profile[owner:profile.index("\n}", owner)+2],
        *(declaration("Library/PriceWatch.swift", name) for name in (
            "struct PricePoint:", "struct PriceLow:", "struct WatchedGame:",
        )),
        declaration("Library/Library.swift", "enum WishSelection "),
        declaration("Library/ProfileMetrics.swift", "enum ProfileMetric "),
        *(declaration("Library/SteamAchievements.swift", name) for name in (
            "struct SteamAchievement:", "enum AchievementRate:", "enum SteamAchievementQuery ",
            "struct AchievementSnapshot:",
        )),
        "typealias AchievementItem = StoreSearch.PublicAchievement",
        """enum SteamStore {
            typealias Object = [String:Any]
            enum Failure:Error {case invalid}
            struct Gateway {
                func read(_ path:String,_ query:[String:String]) async throws -> Object { fatalError("no network") }
            }
        }""",
        declaration("Library/SteamAchievements.swift", "enum AchievementCatalogue "),
        declaration("Accounts/PlayerShelf.swift", "struct AccountLibraryOverview "),
        *(declaration("Library/Library.swift", name) for name in (
            "private func hours(", "struct SteamGameActivity:", "struct SteamAccountActivity:",
            "struct SteamObservation ", "enum ShelfReading ", "struct ShelfSelection:",
            "struct ShelfArtIndex ", "struct ShelfGame:", "struct ShelfQuery:", "struct ShelfResult ", "struct ShelfOverview ", "func shelfHours(",
        )),
        "enum SteamActivityService {\n" + activity[activity.index("    static func index("):],
        *(declaration("Library/GameGroups.swift", name) for name in (
            "struct GroupMember:", "struct GameGroup:", "struct GroupSnapshot:",
        )),
        (ROOT / "Library/GameIdentity.swift").read_text(encoding="utf-8"),
        declaration("Library/LibraryIndex.swift", "struct VersionIndex "),
        declaration("App/PlayLog.swift", "func playedSeconds("),
        declaration("Journal/PlayerJournal.swift", "struct GameMetadata:"),
        declaration("Journal/PlayerJournal.swift", "struct CachedAchievement:"),
        declaration("Journal/PlayerJournal.swift", "struct AchievementTotals "),
        declaration("Journal/HomeDashboard.swift", "struct AchievementSummary "),
        declaration("Journal/Insights.swift", "struct ReportRanking:"),
        *(declaration("Journal/Insights.swift", name) for name in (
            "struct UsageBar:", "struct ReportBreakdown ", "struct UsageReportInput:", "struct UsageReportResult ", "struct CareerEvents ",
        )),
        declaration("Journal/TodayModules.swift", "enum RecentPlayPreview "),
        *(declaration("Journal/TodayModules.swift", name) for name in (
            "enum WidgetGroup:", "enum TodayModule:", "struct TodayLayout:", "struct HomeBlock:",
        )),
        declaration("Library/Library.swift", "struct ShelfPositionMemory "),
        declaration("Library/DetailContent.swift", "enum DetailHighlights "),
        declaration("Journal/TodayModules.swift", "struct DayActivitySnapshot "),
        declaration("Journal/TodayModules.swift", "struct FootprintDay:"),
        (ROOT / "PlayDays.swift").read_text(encoding="utf-8"),
        declaration("Journal/Insights.swift","func shortTime("),
        declaration("Library/LibraryIndex.swift","struct RecordingChoice:"),
        declaration("Journal/Recaps.swift","struct NextPlay:"),
        (ROOT / "Journal/HomeSnapshot.swift").read_text(encoding="utf-8"),
        "enum PublicArtworkSession { static func allows(_ url: URL) -> Bool { fatalError() } }",
        "enum StoreArticle {}",
        declaration("Library/SteamStore.swift", "struct StoreItem:"),
        declaration("Journal/HomeGames.swift", "struct GOGMatch:"),
        declaration("Library/Discover.swift", "struct DetailAccountScope "),
        declaration("Library/DiscoveryFeed.swift", "enum DiscoveryFeed "),
        declaration("Library/DiscoveryFeed.swift", "struct RecommendationPages "),
        declaration("Accounts/PlayerShelf.swift","struct AccountPlayback "),
        declaration("Accounts/PlayerShelf.swift","struct AccountValue "),
        declaration("Accounts/PlayerShelf.swift","struct AccountPriceInput:"),
        declaration("Accounts/PlayerShelf.swift","struct PlayerStats "),
        declaration("Library/Library.swift","private actor ShelfCoverSearch "),
        """actor ReferencePrices {
            static let shared=ReferencePrices()
            private var calls=0
            func quotes(_ ids:[Int],refresh:Bool) async throws ->[Int:Int] {
                calls+=1
                if calls==3 {throw LedgerError.stale}
                return Dictionary(uniqueKeysWithValues:ids.map{($0,refresh ? 8000:7000)})
            }
            func count()->Int {calls}
        }""",
        declaration("Accounts/PlayerShelf.swift","@MainActor final class AccountPriceBook "),
        r"""
do {
    let html=#"<div class="achieveRow" data-api-name="KEY"><img src="bad" data-src="//cdn.fastly.steamstatic.com/steamcommunity/public/images/apps/42/h.jpg"><h3>启航</h3><h5>A &amp; B</h5><span class="achieveUnlockTime">已解锁 2026</span><div class="achievePercent">5,3%</div></div><div class="achieveRow hidden"><img src="https://invalid.example/apps/42/wrong.jpg"><h3>隐藏成就</h3></div>"#
    let url=URL(string:"https://steamcommunity.com/id/owner/stats/slug/")!
    precondition(StoreSearch.statisticsPath(url,appID:42,owner:"id/owner",html:html))
    precondition(!StoreSearch.statisticsPath(url,appID:42,owner:"id/another",html:html))
    precondition(!StoreSearch.statisticsPath(url,appID:43,owner:"id/owner",html:html))
    let publicRows=try StoreSearch.parseAchievements(html,appID:42)
    let mine=try StoreSearch.parseAchievements(html,appID:42,personal:true)
    precondition(publicRows.count==2 && publicRows.allSatisfy{$0.unlocked==nil})
    precondition(publicRows[0].icon != nil && publicRows[1].icon==nil && publicRows[1].hidden)
    precondition(publicRows[0].percent==5.3 && publicRows[0].description=="A & B")
    precondition(mine[0].unlocked==true && mine[1].unlocked==nil)
    precondition(StoreSearch.verifiedProgress(mine,earned:1,total:3)[1].unlocked==nil)
    let verified=StoreSearch.verifiedProgress(mine,earned:1,total:2)
    precondition(verified[1].unlocked==false)
    let times=try StoreSearch.parseAchievements(#"<div class="achieveRow"><h3>x</h3><span class="achieveUnlockTime">12 月 27 日 下午 2:10</span></div><div class="achieveRow" data-unlocked="false"><h3>y</h3></div>"#,appID:42,personal:true)
    precondition(times[0].unlocked==true && times[0].sortTime != nil && times[1].unlocked==false)
    precondition(StoreSearch.verifiedProgress(publicRows,earned:1,total:2).allSatisfy{$0.unlocked==nil})
    precondition(StoreSearch.verifiedProgress(publicRows,earned:2,total:2).allSatisfy{$0.unlocked==true})
    var translated=mine[0];translated.apiName=nil;translated.name="Start"
    precondition(AchievementCatalogue.combined(publicRows,personal:[translated])[0].unlocked==true)
    let unlocked=AchievementCatalogue.select(verified,mode:"已完成",query:"",order:.recent,rate:.all,showHidden:true)
    precondition(unlocked.count==1 && unlocked.first?.name=="启航")
    let locked=AchievementCatalogue.select(verified,mode:"未完成",query:"",order:.recent,rate:.all,showHidden:true)
    precondition(locked.count==1 && locked[0].hidden)
    let filtered=AchievementCatalogue.select(verified,mode:"全部",query:"B",order:.rare,rate:.ten,showHidden:false)
    precondition(filtered.count==1 && filtered[0].name=="启航")
    let raw=[AchievementItem(id:0,name:"KEY",description:"",icon:nil,percent:5.3,apiOnly:true),
             AchievementItem(id:1,name:"OTHER",description:"",icon:nil,percent:4,apiOnly:true)]
    let mix=AchievementCatalogue.combined(raw,personal:[mine[0]])
    precondition(mix.count==2 && mix[0].icon != nil && mix[0].unlocked==true && mix[1].unlocked==nil)
    var player=BrowserProfile(site:.steam,alias:"local",id:UUID())
    try player.receive([Candidate(title:"Title",appId:"42",cover:"")],owner:"id/owner")
    precondition(AchievementCatalogue.owner(player,appID:42)=="id/owner")
    precondition(AchievementCatalogue.owner(player,appID:43)==nil)
    let avatar="https://avatar.gog-statics.com/player.jpg"
    precondition(PublicPlayerCard.avatarURL(avatar,site:.gog) != nil && PublicPlayerCard.avatarURL(avatar,site:.epic)==nil)
    precondition(PublicPlayerCard.avatarURL("https://evil.example/a.jpg",site:.steam)==nil)
    print("PASS: personal and public achievements, lazy icons, owner, wall, locked/unknown and hidden rows")
}
do {
    let a=WatchedGame(appid:1,region:"cn",name:"A",image:"",added:1,comingSoon:true)
    let b=WatchedGame(appid:2,region:"cn",name:"B",image:"",added:2,price:PricePoint(stamp:3,currency:"CNY",amount:27,label:"27"))
    precondition(WishSelection.apply([a,b],query:"",filter:"全部",order:"添加时间").first?.appid==2)
    precondition(WishSelection.apply([a,b],query:"a",filter:"即将推出",order:"名称").count==1)
    precondition(WishSelection.apply([a,b],query:"",filter:"有价格",order:"价格↑").map{$0.appid}==[2])
    precondition(WishSelection.apply([a,b],query:"",filter:"全部",order:"价格↑").first?.appid==2)
    print("PASS: wishlist compact search, filtering, price and added order")
}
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
var otherAccount=steam
otherAccount.id="second";otherAccount.account="B";otherAccount.minutes=6000
let sourceRows=[steam,otherAccount,gog]
let aScope=DetailAccountScope(platform:"Steam",versions:[steam],account:nil)
let bScope=DetailAccountScope(platform:"Steam",versions:[otherAccount],account:nil)
precondition(aScope.scoped(sourceRows).compactMap(\.minutes).max()==120)
precondition(bScope.scoped(sourceRows).compactMap(\.minutes).max()==6000)
precondition(DetailAccountScope(platform:"Steam",versions:[steam,otherAccount],account:nil).copies(sourceRows,products:["71"]).count==2)
precondition(DetailAccountScope(platform:"Steam",versions:[],account:same).copies(sourceRows,products:["71"]).isEmpty)
let owner="id/fixture"
let complete=try AccountReading(steamAccount,rows:steamAccount.library,owner:owner,name:nil,expected:1)
let confirmed=try complete.checkedSteamOwner()
precondition(confirmed==owner)
let partial=try AccountReading(steamAccount,rows:steamAccount.library,owner:owner,name:nil,expected:602)
precondition((try? partial.checkedSteamOwner())==nil)
let unknown=try AccountReading(steamAccount,rows:steamAccount.library,owner:nil,name:nil)
precondition((try? unknown.checkedSteamOwner())==nil)
print("PASS: detail scopes, preview vs owned, missing owner and partial Steam refused")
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

do {
    var a=BrowserProfile(site:.steam,alias:"A",id:UUID())
    var b=BrowserProfile(site:.steam,alias:"B",id:UUID())
    try a.receive([Candidate(title:steam.title,appId:"71",cover:"",minutes:120,earned:2,total:10,fortnight:7)])
    try b.receive([Candidate(title:steam.title,appId:"71",cover:"",minutes:6000,earned:10,total:10,fortnight:3)])
    var sharedPlay=otherAccount
    sharedPlay.kind=nil;sharedPlay.id="session-B";sharedPlay.start=10;sharedPlay.end=310
    let many=ShelfGame("copies",[steam,otherAccount],0,catalogue:CatalogueVersionIndex([a,b]))
    precondition(many.record==nil && many.playback.recent==420_000)
    var short=sharedPlay
    short.end=short.start+59
    let brief=ShelfGame("brief",[short],0)
    precondition(brief.playback.total==59_000 && brief.metric("两周时长")==59_000)
    var zero=otherAccount
    zero.minutes=0
    let split=ShelfGame("zero",[zero,sharedPlay],0)
    precondition(split.playback.total==0 && split.playback.recent==nil)
    precondition(split.durationColumns("记录近两周↑").recent==300_000)
    print("PASS: paired duration sources, sub-minute precision and merged fortnight fallback")
    var filtered=ShelfQuery(entries:[steam,otherAccount,sharedPlay],groups:[],profiles:[],observations:[],
        platform:"全部",account:"",order:"总时长",search:"",progressFilter:"",collectionFilter:"",
        day:.now,catalogue:CatalogueVersionIndex([a,b]),acquisitionIDs:[steam.id])
    var huge=steam
    huge.minutes=Int.max
    var small=copy("Steam","9999","Second product")
    small.minutes=1
    let overflow=ShelfQuery(entries:[huge,small],groups:[],profiles:[],observations:[],
        platform:"全部",account:"",order:"总时长",search:"",progressFilter:"",collectionFilter:"",day:.now)
    let combined=overflow.result()
    let oversized=ShelfOverview(combined,quotes:[:])
    precondition(combined.platformMinutes==Int.max && oversized.durationMS==Int64.max)
    precondition(oversized.shares.first?.durationMS==Int64.max)
    var corrupt=short
    corrupt.end=Int.max
    precondition(ShelfGame("corrupt",[corrupt],0).playback.total==nil)
    print("PASS: invalid timestamps excluded, platform and library totals saturate on overflow")
    let selected=filtered.result()
    precondition(selected.games.count==1 && selected.games[0].playback.total==7_200_000 && selected.games[0].sessions.isEmpty)
    precondition(selected.games[0].bestAward?.earned==2 && selected.games[0].metric("成就")==20000)
    filtered.segment="完美通关"
    precondition(filtered.result().games.isEmpty)
    filtered.acquisitionIDs=[otherAccount.id]
    precondition(filtered.result().games.first?.sessions==[sharedPlay])
    filtered.acquisitionIDs=[]
    precondition(filtered.result().games.isEmpty)
    print("PASS: acquisition filters run before grouping, rejecting other-account hours, unlocks and sessions")
}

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
let twoDays=FootprintDay.timeline([night],from:day.addingTimeInterval(-86400),through:day,calendar:cal)
precondition(twoDays.count==2 && twoDays.first?.id==day && twoDays[0].events.last?.seconds==1200 && twoDays[1].events.last?.seconds==1800)
let oneDay=FootprintDay.timeline([night],from:day,through:day,calendar:cal)
precondition(oneDay.count==1 && oneDay[0].events.count==2)
print("PASS: history dates, midnight clipping, saved imports, achievement notes and unknown dates")
var span=FootprintRange(now:day,calendar:cal)
span.custom=true
span.setStart(day.addingTimeInterval(125),calendar:cal)
let chosenSpan=span.days(for:day,calendar:cal)
precondition(chosenSpan.lowerBound==day && chosenSpan.upperBound==day)
span.custom=false
precondition(span.days(for:day,calendar:cal).contains(day))
span.custom=true
precondition(span.days(for:day.addingTimeInterval(86400),calendar:cal)==chosenSpan)
span.setEnd(day.addingTimeInterval(-86400),today:day,calendar:cal)
precondition(span.first==span.last && span.last==day)
print("PASS: footprint calendar day bounds, selection retention and range clamping")
var local=Calendar(identifier:.gregorian)
local.timeZone=TimeZone(identifier:"America/Los_Angeles")!
for (month,date,hours) in [(3,8,23),(11,1,25),(1,31,24)] {
    let a=local.date(from:DateComponents(year:2026,month:month,day:date))!
    let b=local.date(byAdding:.day,value:1,to:a)!
    let prior=local.date(byAdding:.day,value:-1,to:a)!
    var spanning=night
    spanning.start=Int(a.timeIntervalSince1970)-1800
    spanning.end=Int(b.timeIntervalSince1970)+1200
    let parts=[prior,a,b].map{DayActivitySnapshot.seconds(spanning,on:$0,calendar:local)}
    precondition(parts==[1800,hours*3600,1200] && parts.reduce(0,+)==spanning.end-spanning.start)
}
print("PASS: month end and 23/25-hour days retain exactly the original session duration")

var timed=night
timed.start=midnight
let mix=HomeSnapshot(HomeInput(rows:[steam,timed],groups:[],profiles:[],day:day,calendar:cal))
let splitWeek=HomeSnapshot(HomeInput(rows:[steam,night],groups:[],profiles:[],day:day,calendar:cal))
precondition(splitWeek.recentDays.count==7 && splitWeek.recentDays.values.filter{!$0.isEmpty}.count==2)
precondition(splitWeek.recentDays.values.flatMap{$0}.allSatisfy{$0.row.countsAsPlay})
precondition(mix.recentDays[cal.startOfDay(for:day)]?.count==1)
do {
    let unlocks=[0,midnight-1,midnight,midnight+86400].map {
        CachedAchievement.Entry(id:String($0),name:"Goal",icon:"",time:$0,rarity:2)
    }
    let cache=CachedAchievement(uid:"76561198000000000",appId:"71",title:"Test",updated:midnight+86401,total:6,unlocked:4,recent:unlocks)
    let selected=AchievementSummary(rows:[night],profiles:[],snapshots:[cache],year:nil,calendar:cal,focus:day)
    precondition(selected.latest.map(\.entry.time)==[midnight] && selected.notes.count==1)
    let restored=AchievementSummary(rows:[night],profiles:[],snapshots:[cache],year:nil,calendar:cal)
    precondition(restored.unlocks==3 && restored.notes.count==1)
    print("PASS: day focus excludes unknown times and both adjacent dates, then restores recent unlocks")
}
print("PASS: seven local days link to clipped plays and never allocate platform lifetime hours")
precondition(mix.libraryPlaytime?.seconds==7200 && mix.total==1200 && mix.today.seconds==1200)
print("PASS: home retains two explicit sources, 2 hours platform and 20 minutes logged")
do {
    var current=timed
    current.id="later";current.start+=7*86400;current.end+=7*86400
    let period=[current,timed,steam]
    let requested=UsageReportInput(rows:period,identityRows:period,links:[],range:7,focus:nil,platform:"",anchor:current.date,calendar:cal)
    let report=requested.result()
    precondition(report.ranking.count==1 && report.previous[report.ranking[0].id]==1)
    precondition(report.breakdown.weekdays.map(\.value).reduce(0,+)==1200)
    let next=HomeSnapshot(HomeInput(rows:period,groups:[],profiles:[],day:current.date,calendar:cal))
    precondition(next.priorWeekSeconds==1200 && next.week.seconds==1200)
    let timeline=CareerEvents(rows:period,links:[],profiles:[],calendar:cal)
    precondition(timeline.years.flatMap(\.events).count==1 && timeline.years.first?.events.first?.date==timed.date)
    print("PASS: equal-period ranking, local weekday totals, same weekday comparison and career without imported timestamps")
}
do {
    let cents=GamePurchases.cents
    precondition(cents("23.50")==2350 && cents("1,5")==150 && cents("0")==0 && cents("999999.99")==99_999_999)
    precondition(["-1","1.222","1..2","NaN","1000000","3e2",""].allSatisfy{cents($0)==nil})
    let zero=copy("GOG","202","Never",0)
    let short=copy("Steam","99","Quick",30)
    let prices=GamePurchases(amounts:[steam.id:2000,other.id:500,zero.id:0])
    let assets=GameAssets(rows:rows+[zero,short,deleted,steam],links:merged,profiles:[],catalogue:catalogue,purchases:prices)
    precondition(assets.copies.count==6 && assets.games==4 && assets.duplicates.count==3)
    precondition(assets.waiting.map(\.id)==[zero.id] && assets.unknown.map(\.id)==[other.id])
    precondition(assets.shortPlays.map(\.id)==[short.id] && assets.played.count==2)
    precondition(assets.paidCount==3 && assets.paidCents==2500 && assets.hourlyCNY==10 && assets.timedCount==1)
    print("PASS: prices use real inputs only, unknown time excluded, DLC ignored, confirmed editions grouped")
}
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
do {
    let rates:[Double]=[0.8,1,9.9,10,20,50]
    precondition(rates.map{AchievementCatalogue.grade($0)!} == [0,1,1,2,3,4])
    precondition(ShelfReading.fraction("评分↑",value:7,peak:8,game:nil)==0.7)
    precondition(ShelfReading.fraction("名称",value:5,peak:8,game:nil)==nil)
    precondition(ShelfReading.fraction("两周时长",value:20,peak:80,game:nil)==0.25)
    let earned=Candidate(title:"X",appId:"1",cover:"",earned:3,total:5)
    precondition(ShelfReading.fraction("成就",value:3,peak:20,game:earned)==0.6)
    let marks=(0..<67).map {AchievementItem(id:$0,name:"item",description:"",percent:0.7,unlocked:$0<44,stamp:$0)}
    for columns in [3,6,8] {
        var used=Set<Int>()
        let tiles=AchievementCatalogue.mosaic(marks,columns:columns)
        if columns>=6 {precondition(tiles.contains{$0.span==3})}
        precondition(tiles.count==67 && Set(tiles.map(\.id)).count==67 && tiles.contains{$0.span==2})
        let gray=AchievementCatalogue.mosaic(marks.map{var row=$0;row.unlocked=nil;return row},columns:columns)
        precondition(gray.count==67 && gray.contains{$0.span>1})
        for tile in tiles {
            precondition(tile.x+tile.span<=columns && (tile.id<44 || tile.span==1))
            for x in tile.x..<(tile.x+tile.span) {
                for y in tile.y..<(tile.y+tile.span) {precondition(used.insert(y*columns+x).inserted)}
            }
        }
    }
    precondition(AchievementCatalogue.dated(marks).map(\.id)==Array((1...43).reversed()))
}
let slots=PlayBreakdown.times([],calendar:.current,hourly:true)
precondition(slots.count==24 && slots.first?.title=="00:00" && slots.last?.title=="23:00")
let first=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:0)
let next=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:1)
precondition(first.map(\.id)==[4,5,6,7] && next.first?.id==5)
let hidden=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:0,viewed:[4])
precondition(hidden.first?.id==5 && hidden.last?.id==4)
let popularity=DiscoveryFeed.recommended(section,owned:[8],genres:[],period:0,online:[5:500000])
precondition(popularity.first?.id==5)
let empty=DiscoveryFeed.recommended(["新品":[sellers[3],sellers[5]]],owned:[],genres:[],period:0)
precondition(empty.map(\.id)==[4])
let last=DiscoveryFeed.recommended(section,owned:[4,5,6,7],genres:[],period:0)
precondition(last.map(\.id)==[8])
precondition(DiscoveryFeed.recommended(section,owned:[4,5,6,7,8],genres:[],period:0).isEmpty)
let key=GOGMatch(gog,scope:"local")!
let pref=key.setting(107,in:Data())
do {
    var stream=RecommendationPages()
    stream.receive(start:0,products:sellers,following:25,excluding:Set(1...8))
    precondition(stream.items.isEmpty && stream.next==25)
    stream.receive(start:25,products:[StoreItem(id:9,name:"Nine"),StoreItem(id:10,name:"Skip")],following:50,excluding:[10])
    stream.receive(start:25,products:[StoreItem(id:88,name:"Late")],following:100,excluding:[])
    stream.receive(start:50,products:[StoreItem(id:9,name:"Nine"),StoreItem(id:11,name:"Eleven")],following:75,excluding:[])
    precondition(stream.items.map(\.id)==[9,11] && stream.next==75)
    stream.receive(start:75,products:[StoreItem(id:11,name:"Eleven"),StoreItem(id:9,name:"Nine")],following:100,excluding:[])
    precondition(stream.next==nil && stream.items.count==2)
    print("PASS: recommendation cursor advances beyond owned pages, ignores stale replies, stops repeated pages")
}
do {
    let art=ShelfArtIndex(rows:rows)
    precondition(art.art(gog,catalogue:catalogue)?.0==71 && art.art(dlc,catalogue:catalogue)==nil)
    let manual=ShelfArtIndex(rows:rows,links:GOGMatch.links(pref),scope:"local")
    precondition(manual.art(gog,catalogue:catalogue)?.0==107)
    let ambiguous=ShelfArtIndex(rows:rows+[copy("Steam","11","test game")])
    precondition(ambiguous.art(gog,catalogue:catalogue)==nil)
    let summary=ShelfOverview(shelf(.all),quotes:[steam.id:1000,epic.id:900])
    precondition(summary.shares.map(\.durationMS).reduce(0,+)==summary.durationMS)
    precondition(summary.shares.first?.id=="Steam" && summary.shares.first?.durationMS==7_200_000)
    precondition(ShelfOverview(shelf(selected),quotes:[:]).shares.isEmpty)
    print("PASS: platform shares reconcile to the merged total without counting duplicate copies")
    precondition(summary.games==2 && summary.cents==1000 && summary.priced==1)
    var testAccount=BrowserProfile(site:.gog,alias:"Demo",id:UUID())
    let known=Candidate(title:"Known",appId:"12",cover:"https://example.org/cover",minutes:0,earned:0,total:0)
    let absent=Candidate(title:"Retained",appId:"14",cover:"")
    try testAccount.receive([known,absent,Candidate(title:"Extra",appId:"15",cover:"",productKind:"dlc")])
    try testAccount.receive([known])
    let report=AccountLibraryOverview.Diagnostics(testAccount)
    precondition(report.count==2 && report.retained==[absent])
    precondition(report.missingTime==[absent] && report.missingProgress==[absent] && report.missingArt==[absent])
    print("PASS: diagnostics distinguish retained records, missing fields, explicit zeros and DLC")
    var player=BrowserProfile(site:.gog,alias:"A",id:UUID())
    try player.receive([Candidate(title:gog.title,appId:"71",cover:"")])
    let original=player.library[0]
    try player.completeCatalogue(original,steamID:220)
    let idx=CatalogueVersionIndex([player])
    precondition(idx.steamArt(gog)?.0==220 && idx.steamID(gog)==nil && player.library[0].minutes==nil)
    precondition(AccountPlayback(player,rows:[session,session,steam]).fallback["71"]==1)
    precondition(AccountPlayback(player,rows:[gog,session,steam]).fallback["71"]==90)
    var zero=original
    zero.minutes=0
    precondition(AccountPlayback(player,rows:[gog]).displayed(zero).minutes==0)
    precondition(shelfHours(nil)=="未知" && shelfHours(0)=="0h")
    var alias=player
    alias.games=[original,Candidate(title:original.title,appId:"999",cover:"")]
    var anonymous=session
    anonymous.appId=nil
    precondition(AccountPlayback(alias,rows:[anonymous]).fallback.isEmpty)
    let display=AccountPlayback(player,rows:[session,session])
    let stats=PlayerStats(player.library.map(display.displayed),site:.gog)
    precondition(stats.minutes==1 && player.library[0].minutes==nil)
    print("PASS: artwork hints and manual GOG choices, time and price isolation, deduplicated records, real zero")
}
do {
    let quote=AccountPriceInput(steamAccount)
    let price=try await quote.resolve(previous:nil,refresh:false){ ids in
        precondition(ids==[71]);return [71:5599]
    }
    let retained=try await quote.resolve(previous:price,refresh:true){_ in [:]}
    precondition(retained.prices["71"]==5599)
    let changed=try await quote.resolve(previous:price,refresh:true){_ in [71:6600]}
    precondition(changed.prices["71"]==6600 && price.prices["71"]==5599)
    let suite="price-test-"+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    let book=AccountPriceBook(defaults:defaults)
    let initial=try await book.estimate(quote,refresh:.distantPast)
    let same=try await book.estimate(quote,refresh:.distantPast)
    let count=await ReferencePrices.shared.count()
    precondition(count==1 && initial.prices==same.prices && same.prices["71"]==7000)
    let update=try await book.estimate(quote,refresh:.distantFuture)
    precondition(update.prices["71"]==8000)
    do {
        _=try await book.estimate(quote,refresh:.distantFuture)
        fatalError("failed refresh was committed")
    } catch LedgerError.stale {}
    let kept=try await book.estimate(quote,refresh:.distantPast)
    precondition(kept.prices==update.prices)
    let reopened=AccountPriceBook(defaults:defaults)
    let restoredValue=try await reopened.estimate(quote,refresh:.distantPast)
    let calls=await ReferencePrices.shared.count()
    precondition(calls==3 && restoredValue.prices==update.prices)
    print("PASS: valuation reuse, explicit refresh, missing price and failed refresh keep a consistent snapshot")
}
precondition(GOGMatch.links(pref)[key]==107)
precondition(GOGMatch.links(key.setting(nil,in:pref)).isEmpty)
precondition(DiscoveryFeed.mapped([gog],scope:"elsewhere",links:pref,groups:[],index:catalogue).isEmpty)
precondition(DiscoveryFeed.mapped([gog,epic],scope:"local",links:pref,groups:[],index:catalogue)==[107,71])
precondition(DiscoveryFeed.mapped([gog],scope:"local",links:Data(),groups:merged,index:catalogue)==[71])
precondition(DayActivitySnapshot.seconds(night,on:day,calendar:cal)==1200)
precondition(DayActivitySnapshot.seconds(night,on:day.addingTimeInterval(-86400),calendar:cal)==1800)
let dates=ActivityMonth(rows:saved,selected:day,calendar:cal)
precondition(dates.events==[day] && dates.days.allSatisfy{$0.seconds==0})
print("PASS: reversible GOG links, grouped exclusions, midnight details and import-only markers")
let combined=DiscoveryFeed.merge([StoreItem(id:2,name:"Item")],with:[sellers[1]],board:"热销")
precondition(DiscoveryFeed.recommended(["热销":combined],owned:[],genres:[],period:0).isEmpty)
print("PASS: top sellers, rated fallback, rotation and exclusions")

do {
    let imported=TodayLayout.home(Data(),dashboard:false,platformTime:true,hasPlays:false)
    let both=TodayLayout.home(Data(),dashboard:false,platformTime:true,hasPlays:true)
    precondition(imported.visible.first == .metrics && both.visible.first == .week && both.visible.contains(.metrics))
    precondition(LibraryPlaytime.hasPlatformTime([steam]) && !LibraryPlaytime.hasPlatformTime([deleted,night]))
    var custom=both
    precondition(custom.size(.recent)=="标准")
    custom.resize(.recent,"紧凑")
    precondition(custom.size(.recent)=="紧凑" && custom.size(.week)=="标准")
    custom.show(.picks,false)
    custom.show(.statistics,false)
    custom.order.reverse()
    let restored=TodayLayout.home(try JSONEncoder().encode(custom),dashboard:true,platformTime:true,hasPlays:false)
    precondition(restored==custom)
    let local=TodayLayout.home(Data(),dashboard:false,platformTime:false,hasPlays:false,achievements:false)
    precondition(!local.visible.contains(.achievements))
    precondition(!TodayLayout.suggestAchievements(scope:"local",rows:[steam],profiles:[]))
    precondition(TodayLayout.suggestAchievements(scope:"local",rows:[night],profiles:[]))
    let previous=try JSONEncoder().encode(both)
    let explicit=TodayLayout.home(previous,dashboard:true,platformTime:false,hasPlays:false,achievements:false)
    precondition(explicit.visible.contains(.achievements) && explicit.size(.recent)=="标准")
    for layout in [imported,both,restored] {
        let blocks=HomeBlock.arrange(layout.visible)
        precondition(blocks.flatMap(\.members)==layout.visible && Set(blocks.map(\.id)).count==blocks.count)
        precondition(blocks.filter(\.review).count==1)
    }
    precondition(HomeBlock.arrange(both.visible)[1].members==[.recent,.picks])
    precondition(HomeBlock.arrange([.reports,.week,.memories]).count==3)
    print("PASS: home defaults, first session, custom order and shortcut visibility")
}
do {
    let parts=[PlayBreakdown(title:"A",value:12),PlayBreakdown(title:"B",value:0),PlayBreakdown(title:"C",value:8)]
    precondition(PlayBreakdown.selectedIndex(nil,in:parts)==nil)
    precondition(PlayBreakdown.selectedIndex(0,in:parts)==0 && PlayBreakdown.selectedIndex(11,in:parts)==0)
    precondition(PlayBreakdown.selectedIndex(12,in:parts)==2 && PlayBreakdown.selectedIndex(20,in:parts)==nil)
    let batch=(1...602).map { i -> Session in
        var row=saved[0];row.id="i-"+String(i);row.start=midnight+81;row.end=row.start;return row
    }
    var second=batch[0]
    second.account="B"; second.id="other"
    let activity=DayActivitySnapshot(rows:batch+[second,night,deleted],day:day,calendar:cal)
    let events=activity.timeline(on:day,calendar:cal)
    precondition(events.count==4 && Set(events.map(\.id)).count==4)
    precondition(events.first?.kind == .note && events.last?.stamp==midnight && events.last?.seconds==1200)
    precondition(events.filter{$0.kind == .imported}.map(\.count).sorted()==[1,602] && activity.imports.count==603)
    print("PASS: ring boundaries, 602 imports collapse by account, clipped midnight and chronological notes")
}
do {
    var memory=ShelfPositionMemory()
    let a=ShelfSelection(platform:"Steam",account:"A"),b=ShelfSelection(platform:"Steam",account:"B")
    memory.remember("最近活动",for:a);memory.remember(242.5,for:a)
    precondition(memory.order(for:b)=="总时长" && memory.offset(for:b)==0 && memory.offset(for:a)==242.5)
    memory.clearOffsets()
    precondition(memory.offset(for:a)==0 && memory.order(for:a)=="最近活动")
    memory.remove(a)
    precondition(memory.order(for:a)=="总时长")
    precondition(DiscoveryFeed.fitsBanner(width:1200,height:388))
    precondition(!DiscoveryFeed.fitsBanner(width:184,height:69) && !DiscoveryFeed.fitsBanner(width:600,height:900))
    let absent=("—","暂缺")
    let store=DetailHighlights.choose(time:nil,achievement:nil,rating:("93%","好评率"),online:("0","在线"),discount:50)
    precondition(store.map{$0.0}==["93%","0","−50%"])
    var sample=Candidate(title:"Sample",appId:"5",cover:"")
    sample.earned=0;sample.total=8
    let mine=DetailHighlights.choose(time:("0h","游玩时长"),achievement:DetailHighlights.progress(sample),
                                       rating:("90%","好评率"),online:("7","在线"),discount:20)
    precondition(mine.map{$0.0}==["0h","0 / 8","90%"])
    sample.earned=9
    precondition(DetailHighlights.progress(sample)==nil)
    precondition(DetailHighlights.choose(time:absent,achievement:nil,rating:absent,online:absent,discount:nil).isEmpty)
    print("PASS: profile scroll and order isolation, hero quality limits, personal highlights and real zero")
}
""",
    ]
    # Compile this Foundation-only fixture separately. Interpreting the async
    # script can spend the entire test timeout in Swift's JIT on Linux.
    with TemporaryDirectory(prefix="onelog-library-") as directory:
        source = Path(directory) / "main.swift"
        binary = Path(directory) / "library-tests"
        source.write_text("\n".join(parts), encoding="utf-8")
        subprocess.run(["swiftc", str(source), "-o", str(binary)],
                       cwd=ROOT.parent, check=True, timeout=120)
        subprocess.run([str(binary)], cwd=ROOT.parent, check=True, timeout=60)


if __name__ == "__main__":
    main()
