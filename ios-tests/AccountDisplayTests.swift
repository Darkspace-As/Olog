import XCTest
import UIKit
@testable import PlayLog

final class AccountDisplayTests: XCTestCase {
    func testSteamPartialReadCannotReportSuccess() {
        var state=SteamImportStatus()
        state.total=602
        state.read=197
        XCTAssertEqual(state.fraction(.library) ?? 0,197.0/602,accuracy:0.0001)
        state.failure=SteamReadFailure(received:state.read,expected:state.total).summary
        XCTAssertTrue(state.terminal)
        XCTAssertFalse(state.done)
        XCTAssertTrue(state.failure?.contains("197 / 602") == true)
        XCTAssertFalse(state.available(.wishlist))
        state.wishes=0
        XCTAssertTrue(state.available(.wishlist))
        XCTAssertEqual(state.label(.wishlist),"0 款")
    }

    func testDiscoveryStripStaysHiddenUntilTheTop() {
        var direction=BoardScrollDirection()
        XCTAssertTrue(direction.update(from:0,to:40,hidden:false))
        XCTAssertTrue(direction.update(from:300,to:90,hidden:true))
        XCTAssertFalse(direction.update(from:90,to:0,hidden:true))
    }

    func testCrossPlatformPreviewKeepsFirstOccurrenceWithoutMutatingTheList() {
        let source=["same","same","two","same","three","four"].enumerated().map { i,title in
            ShelfGame(String(i),[],0,title:title)
        }
        XCTAssertTrue(ShelfResult.preview([]).isEmpty)
        for _ in 0..<3 {
            XCTAssertEqual(ShelfResult.preview(source).map(\.id),["0","2","4"])
        }
        XCTAssertEqual(source.count,6)
    }

    func testDeckOrderAndVisibilityPreserveSeparateAccounts() throws {
        let a=BrowserProfile(site:.steam,alias:"one",id:UUID())
        let b=BrowserProfile(site:.epic,alias:"one",id:UUID())
        let c=BrowserProfile(site:.steam,alias:"two",id:UUID())
        let all=[a,b,c]
        var choices=PlayerPreferences()
        choices.promote(c,among:all)
        XCTAssertTrue(choices.primary(c,among:all))
        XCTAssertEqual(LibrarySite.deckLeaders(choices.ordered(all)).map(\.id),[c.id,b.id])
        choices.hidden.insert(c.id)
        let saved=PlayerPreferences.decode(try JSONEncoder().encode(choices))
        XCTAssertEqual(Set(saved.ordered(all).map(\.id)),Set([a.id,b.id]))
        XCTAssertEqual(saved.ordered(all,includeHidden:true).count,3)
        XCTAssertTrue(saved.primary(a,among:all))
    }

    func testDashboardRatingsAndEarnedFilter() throws {
        let game=Candidate(title:"one",appId:"3",cover:"",minutes:0,earned:4,total:4)
        let other=Candidate(title:"two",appId:"4",cover:"",minutes:30,earned:0,total:0)
        var steam=BrowserProfile(site:.steam,alias:"shared",id:UUID())
        try steam.receive([game,other])
        let epic=BrowserProfile(site:.epic,alias:"shared",id:UUID())
        let rows=[game,other].map { item in
            Session(id:item.id,title:item.title,platform:"Steam",device:"",start:0,end:0,rev:0,
                    account:"shared",kind:"library",appId:item.id,minutes:item.minutes)
        }
        var second=rows[0];second.id="epic";second.platform="Epic"
        var profile=PersonalProfile(identity:PersonalIdentity(rows[0]))
        profile.rating=9
        func results(_ site:LibrarySite,_ section:String,alias:String="shared")->[String] {
            ShelfQuery(entries:rows+[second],groups:[],profiles:[profile],observations:[],
                       platform:site.rawValue,account:alias,order:"总时长",search:"",progressFilter:"",
                       collectionFilter:"",day:.now,catalogue:CatalogueVersionIndex([steam,epic]),
                       segment:section).result().games.compactMap{$0.versions.first?.appId}
        }
        XCTAssertEqual(results(.steam,"完美通关"),["3"])
        XCTAssertEqual(results(.steam,"拥有游戏"),["4","3"])
        XCTAssertEqual(results(.steam,"我的评分"),["3"])
        XCTAssertEqual(results(.epic,"我的评分"),[])
        XCTAssertEqual(results(.steam,"拥有游戏",alias:"waiting"),[])
        XCTAssertEqual(ShelfSelection(steam).player(in:[epic,steam])?.id,steam.id)
        XCTAssertNil(ShelfSelection.all.player(in:[steam]))
    }

    func testFriendCodeRequiresAnIndividualProfile() {
        var player=BrowserProfile(site:.steam,alias:"A",id:UUID())
        player.externalID="id/alias"
        XCTAssertNil(player.friendCode)
        player.externalID="profiles/76561197960265770"
        XCTAssertEqual(player.friendCode,"42")
        player.externalID="profiles/18446744073709551615"
        XCTAssertNil(player.friendCode)
    }

    func testPlatformValuesAndRankingAreScoped() throws {
        var steam=BrowserProfile(site:.steam,alias:"A",id:UUID())
        let game=Candidate(title:"G",appId:"3",cover:"",minutes:0,earned:4,total:4,fortnight:0)
        try steam.receive([game])
        var epic=BrowserProfile(site:.epic,alias:"A",id:UUID())
        let second=Candidate(title:"E",appId:"3",cover:"",earned:0,total:1,points:105,maxPoints:200)
        try epic.receive([second])
        XCTAssertTrue(AccountLibraryOverview.AchievementFilter.perfect.accepts(game))
        XCTAssertFalse(AccountLibraryOverview.AchievementFilter.perfect.accepts(second))
        XCTAssertEqual(AccountLibraryQuery.ordered([game,second],by:"成就经验↑").first?.points,105)
        XCTAssertEqual(AccountLibraryQuery.ordered([second,game],by:"两周时长").first?.fortnight,0)
        XCTAssertEqual(AccountValue(prices:["a":0,"b":3000,"c":30000]).buckets.map(\.count),[1,0,1,0,0,0,1])
        XCTAssertEqual(AccountValue().total,"未知")
        XCTAssertEqual(shelfHours(nil),"未知")
        XCTAssertEqual(shelfHours(0),"0h")
        XCTAssertEqual(second.trophyLabel,"0 / 1")
        XCTAssertNil(PublicPlayerCard.imageURL("https://other.example/avatar.jpg"))
        XCTAssertFalse(Candidate(title:"E",appId:"3",cover:"",points:50,maxPoints:10).valid)
    }

    func testSameAliasNeverChoosesAnotherStore() throws {
        let profiles = LibrarySite.allCases.map { BrowserProfile(site:$0,alias:"A",id:UUID()) }
        for (site,host) in [(LibrarySite.gog,"www.gog.com"),(.epic,"www.epicgames.com"),(.steam,"steamcommunity.com"),(.nintendo,"accounts.nintendo.com")] {
            let value = try XCTUnwrap(AccountRoute.existing(in:profiles,site:site,alias:"A"))
            let route = AccountRoute(value,start:.login)
            XCTAssertEqual(route.profile.page?.host,host)
            XCTAssertEqual(route.startWeb,!site.console)
            XCTAssertTrue(route.matches(value))
            XCTAssertFalse(route.matches(BrowserProfile(site:site,alias:"A",id:UUID())))
            XCTAssertFalse(route.matches(BrowserProfile(site:site == .steam ? .gog : .steam,alias:"A",id:value.id)))
            XCTAssertFalse(AccountRoute(value).startWeb)
        }
        XCTAssertFalse(AccountRoute(profiles[0],start:.publicSteam).startWeb)
        XCTAssertNil(AccountRoute.existing(in:profiles,site:.gog,alias:"B"))
    }

    @MainActor func testAppBundleContainsTheFourMarks() throws {
        let sites: [LibrarySite] = [.steam,.epic,.gog,.nintendo]
        XCTAssertEqual(Set(sites.compactMap(\.assetName)).count,4)
        for site in sites {
            let name = try XCTUnwrap(site.assetName)
            let icon = try XCTUnwrap(UIImage(named:name))
            XCTAssertGreaterThan(icon.size.width,0)
        }
        XCTAssertNil(LibrarySite.psn.assetName)
        XCTAssertNil(LibrarySite.xbox.assetName)
    }

    @MainActor func testRetryBypassesOnlyOlderFailures() {
        let failed = Date(timeIntervalSince1970:500)
        let retry = failed.addingTimeInterval(2)
        XCTAssertFalse(ArtworkPool.mayAttempt(failed:failed,retry:.distantPast,now:retry))
        XCTAssertTrue(ArtworkPool.mayAttempt(failed:failed,retry:retry,now:retry))
        XCTAssertFalse(ArtworkPool.mayAttempt(failed:retry,retry:retry,now:retry))
        XCTAssertTrue(ArtworkPool.mayAttempt(failed:failed,retry:.distantPast,now:failed.addingTimeInterval(45)))
    }

    func testHeaderUsesDisplayNameAndPrefersRealCovers() {
        var account = BrowserProfile(site:.steam,alias:"Steam1",id:UUID(),externalID:"profiles/123")
        XCTAssertEqual(account.bannerTitle,"Steam1")
        account.remoteName = "远山"
        XCTAssertEqual(account.bannerTitle,"远山")
        let noImage = Candidate(title:"A",appId:"41",cover:"",minutes:900)
        let withImage = Candidate(title:"B",appId:"42",cover:"https://images.gog-statics.com/game.jpg")
        XCTAssertEqual(PlayerStats([noImage,withImage],site:.gog).top.first?.id,"42")
        XCTAssertEqual(PlayerStats([noImage,withImage],site:.steam).top.first?.id,"41")
    }

    func testAccountOverviewTimeBucketsAndUnknown() {
        let boundaries = [0,1,59,60,179,180,599,600,1799,1800,5999,6000]
        var games = boundaries.enumerated().map {
            Candidate(title:"Game \($0.offset)",appId:"\($0.offset)",cover:"",minutes:$0.element)
        }
        games.append(Candidate(title:"Unknown",appId:"unknown",cover:""))
        games.append(Candidate(title:"DLC",appId:"dlc",cover:"",minutes:0,productKind:"dlc"))
        games.append(Candidate(title:"Other",appId:"other",cover:"",minutes:6000,productKind:"other"))
        let overview = AccountLibraryOverview(games)
        XCTAssertEqual(overview.games.count,13)
        XCTAssertEqual(overview.buckets.map(\.count),[1,2,2,2,2,2,1])
        XCTAssertEqual(overview.unknownTime,1)
        XCTAssertNil(overview.knownEarned)
        XCTAssertNil(overview.completion)
    }

    func testAccountOverviewUsesOnlyPairedPersonalCountsForCompletion() {
        let games = [
            Candidate(title:"A",appId:"a",cover:"",earned:4,total:8),
            Candidate(title:"B",appId:"b",cover:"",earned:2,total:2),
            Candidate(title:"C",appId:"c",cover:"",earned:9),
            Candidate(title:"D",appId:"d",cover:"",total:12),
            Candidate(title:"E",appId:"e",cover:"",earned:0,total:0),
            Candidate(title:"DLC",appId:"dlc",cover:"",earned:50,total:50,productKind:"dlc")
        ]
        let overview = AccountLibraryOverview(games)
        XCTAssertEqual(overview.knownEarned,15)
        XCTAssertEqual(overview.earnedCoverage,4)
        XCTAssertEqual(overview.pairedCoverage,3)
        XCTAssertEqual(overview.pairedEarned,6)
        XCTAssertEqual(overview.pairedTotal,10)
        XCTAssertEqual(overview.completion,0.6)
        XCTAssertEqual(overview.perfect,1)
        XCTAssertEqual(games[3].trophyLabel,"共 12 项")
        let zero = AccountLibraryOverview([games[4]])
        XCTAssertEqual(zero.knownEarned,0)
        XCTAssertNil(zero.completion)
        XCTAssertEqual(zero.perfect,0)
        XCTAssertNil(AccountLibraryOverview([]).knownEarned)
    }


    func testAchievementFiltersPreserveUnknownAndStableOrder() {
        let games = [
            Candidate(title:"Same",appId:"b",cover:"",earned:2,total:4),
            Candidate(title:"Same",appId:"a",cover:"",earned:2,total:4),
            Candidate(title:"Perfect",appId:"p",cover:"",earned:3,total:3),
            Candidate(title:"Unknown",appId:"u",cover:""),
            Candidate(title:"Partial",appId:"q",cover:"",earned:9),
            Candidate(title:"Zero",appId:"z",cover:"",earned:0,total:0),
            Candidate(title:"DLC",appId:"d",cover:"",earned:10,total:10,productKind:"dlc")
        ]
        let overview=AccountLibraryOverview(games)
        XCTAssertEqual(overview.achievements(.perfect).map(\.id),["p"])
        XCTAssertEqual(overview.achievements(.inProgress).map(\.id),["a","b"])
        XCTAssertEqual(overview.achievements(.unknown).map(\.id),["q","u"])
        XCTAssertEqual(overview.achievements(.all,query:" same ").map(\.id),["a","b"])
        XCTAssertEqual(overview.achievements().map(\.id),["q","p","a","b","z"])
        XCTAssertEqual(PlayerStats(games).count,6)
        XCTAssertEqual(PlayerStats(games).perfect,1)
    }


    func testAccountTimeFiltersKeepZeroAndUnknownSeparate() {
        let games = [
            Candidate(title:"Zero",appId:"z",cover:"",minutes:0),
            Candidate(title:"Played",appId:"p",cover:"",minutes:3),
            Candidate(title:"Unknown",appId:"u",cover:""),
            Candidate(title:"Invalid",appId:"i",cover:"",minutes:-1)
        ]
        XCTAssertEqual(games.filter(AccountLibraryOverview.TimeFilter.all.accepts).map(\.id),["z","p","u","i"])
        XCTAssertEqual(games.filter(AccountLibraryOverview.TimeFilter.played.accepts).map(\.id),["p"])
        XCTAssertEqual(games.filter(AccountLibraryOverview.TimeFilter.unplayed.accepts).map(\.id),["z"])
        XCTAssertEqual(games.filter(AccountLibraryOverview.TimeFilter.unknown.accepts).map(\.id),["u","i"])
        XCTAssertEqual(PlayerStats(games).timeKnown,2)
        XCTAssertEqual(PlayerStats(games).minutes,3)
    }

    func testInvalidAchievementPairsRemainUnknown() {
        let games = [
            Candidate(title:"Zero",appId:"z",cover:"",earned:0,total:0),
            Candidate(title:"Invalid",appId:"i",cover:"",earned:5,total:4),
            Candidate(title:"Negative",appId:"n",cover:"",earned:-1,total:4),
            Candidate(title:"Partial",appId:"p",cover:"",earned:1)
        ]
        let overview=AccountLibraryOverview(games)
        XCTAssertEqual(overview.pairedCoverage,1)
        XCTAssertEqual(Set(overview.achievements(.unknown).map(\.id)),Set(["i","n","p"]))
        XCTAssertEqual(PlayerStats(games).pairedCoverage,1)
        XCTAssertEqual(PlayerStats(games).perfect,0)
        XCTAssertNil(overview.completion)
    }

    func testSteamAchievementSearchFiltersAndOrdering() {
        let rows = [
            SteamAchievement(id:"a",name:"Alpha",description:"Find a key",icon:"",unlocked:true,unlockTime:100,rarity:10),
            SteamAchievement(id:"b",name:"Beta",description:"Finish a stage",icon:"",unlocked:true,unlockTime:200,rarity:2),
            SteamAchievement(id:"c",name:"Gamma",description:"Find a key",icon:"",unlocked:false,unlockTime:nil,rarity:1),
            SteamAchievement(id:"d",name:"Delta",description:"Secret",icon:"",unlocked:true,unlockTime:nil,rarity:nil)
        ]
        func ids(_ mode:String="全部",_ query:String="",_ order:SteamAchievementQuery.Order = .recent)->[String] {
            SteamAchievementQuery.select(rows,mode:mode,query:query,order:order).map(\.id)
        }
        XCTAssertEqual(ids(),["b","a","d","c"])
        XCTAssertEqual(ids("已解锁"),["b","a","d"])
        XCTAssertEqual(ids("未解锁"),["c"])
        XCTAssertEqual(ids("全部"," KEY "),["a","c"])
        XCTAssertEqual(ids("全部","beta"),["b"])
        XCTAssertEqual(ids("全部","",.rare),["c","b","a","d"])
        XCTAssertEqual(ids("全部","",.name),["a","b","d","c"])
        XCTAssertTrue(ids("全部","absent").isEmpty)
        XCTAssertEqual(ids("全部","",.common),["a","b","c","d"])
        XCTAssertEqual(SteamAchievementQuery.select(rows,mode:"未解锁",query:"Key",order:.rare,rate:.one).map(\.id),["c"])
        XCTAssertEqual(SteamAchievementQuery.select(rows,mode:"全部",query:"",order:.name,rate:.unavailable).map(\.id),["d"])
        XCTAssertFalse(AchievementRate.one.includes(nil))
        XCTAssertTrue(AchievementRate.five.includes(5))
    }


    func testAccountPlayRowsDoNotGuessAmbiguousTitleOrOtherAccount() throws {
        let game=Candidate(title:"Game+",appId:"sku-a",cover:"")
        var profile=BrowserProfile(site:.epic,alias:"Epic1",id:UUID())
        try profile.receive([game])
        let row=Session(id:"legacy",title:"Game+",platform:"Epic",device:"test",start:1,end:3,rev:1,account:"Epic1")
        var other=row
        other.id="other";other.account="Epic2"
        var different=row
        different.title="Game";different.id="punctuation"
        let source=[row,other,different]
        XCTAssertEqual(AccountLibraryQuery.playRows(for:game,profile:profile,source:source).map(\.id),["legacy"])
        try profile.receive([Candidate(title:"Game+",appId:"sku-b",cover:"")])
        XCTAssertTrue(AccountLibraryQuery.playRows(for:game,profile:profile,source:source).isEmpty)
        XCTAssertEqual(AccountLibraryQuery.filtered(profile.library,search:"sku-a",time:.all),[game])
        XCTAssertFalse(PortableAccount(profile).local().mayAutoMatchCatalogue)
    }

    func testAccountLibraryQueryPreservesPreviewAndFullLibrarySemantics() {
        let games=[
            Candidate(title:"Orbit",appId:"b",cover:"",minutes:60,earned:3,total:10),
            Candidate(title:"Orbit",appId:"a",cover:"",minutes:60,earned:5,total:10),
            Candidate(title:"Forest",appId:"f",cover:"",minutes:0),
            Candidate(title:"Sky",appId:"s",cover:""),
            Candidate(title:"Orbit DLC",appId:"d",cover:"",minutes:120,productKind:"dlc"),
            Candidate(title:"Other",appId:"o",cover:"",productKind:"other")
        ]
        func ids(_ search:String="",_ time:AccountLibraryOverview.TimeFilter = .all,_ order:String="时长")->[String] {
            AccountLibraryQuery.ordered(AccountLibraryQuery.filtered(games,search:search,time:time),by:order).map(\.id)
        }
        XCTAssertEqual(ids(),["a","b","f","s"])
        XCTAssertEqual(ids(" Orbit "),["a","b"])
        XCTAssertEqual(ids("",.played),["a","b"])
        XCTAssertEqual(ids("",.unplayed),["f"])
        XCTAssertEqual(ids("",.unknown),["s"])
        XCTAssertEqual(ids("",.all,"成就"),["a","b","f","s"])
        XCTAssertEqual(ids("",.all,"名称"),["f","a","b","s"])
        XCTAssertTrue(ids("Orbit",.unplayed).isEmpty)
    }

}
