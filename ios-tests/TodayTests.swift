import XCTest
@testable import PlayLog

final class TodayTests:XCTestCase {
    func testFootprintMonthAndCustomDatesAreIndependent() throws {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=try XCTUnwrap(TimeZone(identifier:"America/Los_Angeles"))
        let today=try XCTUnwrap(cal.date(from:DateComponents(year:2024,month:3,day:20,hour:19)))
        let leap=try XCTUnwrap(cal.date(from:DateComponents(year:2024,month:2,day:29)))
        var range=FootprintRange(now:today,calendar:cal)
        let february=range.days(for:leap,calendar:cal)
        XCTAssertEqual(february.upperBound,leap)
        XCTAssertEqual(cal.component(.day,from:february.lowerBound),1)
        range.custom=true
        XCTAssertEqual(cal.dateComponents([.day],from:range.first,to:range.last).day,29)
        range.setStart(leap.addingTimeInterval(35000),calendar:cal)
        let chosen=range.days(for:today,calendar:cal)
        XCTAssertEqual(chosen.lowerBound,leap)
        range.custom=false
        XCTAssertEqual(range.days(for:leap,calendar:cal),february)
        range.custom=true
        XCTAssertEqual(range.days(for:leap,calendar:cal),chosen)
        range.setEnd(february.lowerBound,today:today,calendar:cal)
        XCTAssertEqual(range.first,range.last)
        range.setEnd(today.addingTimeInterval(86400),today:today,calendar:cal)
        XCTAssertEqual(range.last,cal.startOfDay(for:today))
        range.setStart(today.addingTimeInterval(86400),calendar:cal)
        XCTAssertEqual(range.first,range.last)
    }

    func testEmptyCareerKeepsFullYearWhenSwitchingYears() {
        let calendar=Calendar(identifier:.gregorian)
        for year in [2024,2025,2024] {
            let report=AnnualReportInput(rows:[],identityRows:[],links:[],profiles:[],year:year,calendar:calendar).result()
            XCTAssertEqual(report.days.count,year==2024 ? 366:365)
            XCTAssertEqual(report.months,Array(repeating:0,count:12))
            XCTAssertEqual(report.seconds,0)
            XCTAssertEqual(report.active,0)
            XCTAssertTrue(report.ranking.isEmpty)
        }
    }

    func testPlanFLayoutUpgradeDoesNotChangeHiddenModules() throws {
        let before=TodayLayout.standard(dashboard:true)
        let raw=try JSONEncoder().encode(before)
        XCTAssertFalse(String(decoding:raw,as:UTF8.self).contains("sizes"))
        var after=TodayLayout.home(raw,dashboard:false,platformTime:true,hasPlays:false,achievements:false)
        XCTAssertEqual(after,before)
        after.resize(.recent,"紧凑")
        after.resize(.metrics,"大号")
        after.show(.picks,false)
        let restored=TodayLayout.read(try JSONEncoder().encode(after),dashboard:true)
        XCTAssertEqual(restored,after)
        XCTAssertEqual(restored.size(.week),"标准")
        XCTAssertFalse(restored.visible.contains(.picks))
    }

    func testPlanFSpendingSeparatesFreeUnknownAndPaid() throws {
        let row=Session(id:"one",title:"Test",platform:"Steam",device:"fixture",start:0,end:0,rev:1,account:"A",kind:"library",appId:"71",minutes:120)
        var unknown=row
        unknown.appId="72";unknown.id="two";unknown.minutes=nil
        var free=row
        free.appId="73";free.id="three";free.minutes=0
        let price=try XCTUnwrap(GamePurchases.cents("12.50"))
        let summary=GameAssets(rows:[row,unknown,free],links:[],profiles:[],catalogue:CatalogueVersionIndex([]),
                               purchases:GamePurchases(amounts:["one":price,"three":0]))
        XCTAssertEqual(summary.hourlyCNY,6.25)
        XCTAssertEqual(summary.paidCount,2)
        XCTAssertEqual(summary.unknown.map(\.id),["two"])
        XCTAssertEqual(summary.waiting.map(\.id),["three"])
        XCTAssertNil(GamePurchases.cents("-2.5"))
    }

    func testBuild16MidnightAndDaylightSaving() throws {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=try XCTUnwrap(TimeZone(identifier:"America/Los_Angeles"))
        let day=try XCTUnwrap(cal.date(from:DateComponents(year:2026,month:3,day:8)))
        let next=try XCTUnwrap(cal.date(byAdding:.day,value:1,to:day))
        let a=Int(day.timeIntervalSince1970),b=Int(next.timeIntervalSince1970)
        let row=Session(id:"night",title:"Test",platform:"Steam",device:"fixture",start:a-1800,end:b+1200,rev:1)
        XCTAssertEqual(DayActivitySnapshot.seconds(row,on:day,calendar:cal),23*3600)
        XCTAssertEqual(DayActivitySnapshot.seconds(row,on:next,calendar:cal),1200)
        var item=row
        item.kind="library";item.start=a;item.end=a
        let month=ActivityMonth(rows:[item],selected:day,calendar:cal)
        XCTAssertTrue(month.events.contains(day))
        XCTAssertTrue(month.days.allSatisfy{$0.seconds==0})
    }

    func testBuild16DetailUsesOnlyTheSelectedOwner() {
        let first=Session(id:"one",title:"Test",platform:"Steam",device:"fixture",start:0,end:0,rev:1,account:"A",kind:"library",appId:"71",minutes:120)
        var second=first
        second.id="two";second.account="B";second.minutes=6000
        let scope=DetailAccountScope(platform:"Steam",versions:[first],account:nil)
        XCTAssertEqual(scope.copies([first,second],products:["71"]),[first])
        let missing=BrowserProfile(site:.steam,alias:"C",id:UUID())
        XCTAssertTrue(DetailAccountScope(platform:"Steam",versions:[],account:missing).copies([first,second],products:["71"]).isEmpty)
    }

    func testDiscoveryWindowRegionsAndPartialSections() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28))!
        let tuesday = monday.addingTimeInterval(86400)
        let week = DiscoveryPreferences.period(monday, weekly: true, calendar: calendar)
        XCTAssertEqual(week, DiscoveryPreferences.period(tuesday, weekly: true, calendar: calendar))
        XCTAssertEqual(week + 1, DiscoveryPreferences.period(monday.addingTimeInterval(7 * 86400), weekly: true, calendar: calendar))
        XCTAssertNotEqual(DiscoveryPreferences.period(monday, weekly: false, calendar: calendar),
                          DiscoveryPreferences.period(tuesday, weekly: false, calendar: calendar))
        XCTAssertEqual(DiscoveryPreferences.regions("hk,hk,invalid,jp", current: "cn"), ["hk","jp","cn"])
        let rows = (1...7).map { StoreItem(id: $0, name: "Sample \($0)") }
        let groups = ["新品": rows, "热销": Array(rows.prefix(4))]
        let first = DiscoveryFeed.recommended(groups, owned: [3], genres: [], period: 0)
        let next = DiscoveryFeed.recommended(groups, owned: [3], genres: [], period: 1)
        XCTAssertEqual(Set(first.map(\.id)), Set([1,2,4]))
        XCTAssertNotEqual(first.first?.id, next.first?.id)
        let enriched = DiscoveryFeed.merge(rows, with: [StoreItem(id: 1, name: "Sample 1", price: "免费")], board: "新品")
        XCTAssertEqual(enriched.first?.discoveryAmount, 0)
        XCTAssertNil(enriched.last?.discoveryAmount)
    }

    func testDiscoveryFilterOrderingAndStoreIsolation() {
        let url="https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/73/cover.gif"
        let raw:SteamStore.Object=["steam_appid":73,"name":"Example","supported_languages":"简体中文",
            "about_the_game":"<p>Before</p><img src=\"\(url)\"><p>After</p><img src=\"javascript:bad\">",
            "categories":[["id":38,"description":"Online Co-op"]],
            "metacritic":["score":88,"url":"https://www.metacritic.com/game/example/"] as SteamStore.Object]
        let product=SteamStore.item(raw,includeDLC:true)
        XCTAssertEqual(product?.featureLabels,["支持中文","支持多人","支持联网"])
        XCTAssertEqual(product?.article,[.text("Before"),.image(URL(string:url)!),.text("After")])
        XCTAssertEqual(product?.criticURL?.host,"www.metacritic.com")
        XCTAssertNil(StoreArticle.critic("https://metacritic.com.invalid/game/example/"))
        XCTAssertNil(StoreArticle.asset("https://cdn.steamstatic.com.invalid/1.jpg"))
        let quote=StoreItem(id:73,name:"One",price:"$5",amount:500,currency:"USD",discount:50,saleEnd:10000)
        var other=quote
        XCTAssertEqual(quote.matchingExpiry(other),10000)
        XCTAssertEqual(quote.activeQuote(at:Date(timeIntervalSince1970:9999)).displayDiscount,50)
        XCTAssertNil(quote.activeQuote(at:Date(timeIntervalSince1970:10000)).price)
        other.currency="CAD"
        XCTAssertNil(quote.matchingExpiry(other))
        other=quote;other.amount=550
        XCTAssertNil(quote.matchingExpiry(other))
        let past=Date(timeIntervalSince1970:2000000)
        let rows=[Session(id:"a",title:"Example",platform:"Steam",device:"local",start:1999400,end:1999700,rev:1),
                  Session(id:"b",title:"Example",platform:"Steam",device:"local",start:1999500,end:2000100,rev:1)]
        let fromPlay=DetailPlaySummary(rows:rows,version:nil,platform:nil,now:past)
        XCTAssertEqual(fromPlay.total,600)
        XCTAssertEqual(fromPlay.fortnight,600)
        XCTAssertEqual(fromPlay.longest,500)
        let platform=SteamGameActivity(appId:"73",minutes:300,recentMinutes:45,lastPlayed:1999999)
        let combined=DetailPlaySummary(rows:rows,version:nil,platform:platform,now:past)
        XCTAssertEqual(combined.total,18000)
        XCTAssertEqual(combined.fortnight,2700)
        XCTAssertEqual(combined.last,1999999)
        XCTAssertNil(DetailPlaySummary(rows:[],version:nil,platform:nil,now:past).total)

        var item = StoreItem(id: 73, name: "Example", price: "$5", amount: 500, discount: 50, searchPositivePercent: 90, searchYear: 2024)
        item.searchTags = ["动作"]
        var filter = DiscoveryFilter()
        filter.discount = 50...75
        filter.rating = 8.5...9
        filter.genre = "动作"
        filter.release = "2024"
        filter.status = "折扣"
        XCTAssertTrue(filter.matches(item, owned: [73], region: "us"))
        filter.hideOwned = true
        XCTAssertFalse(filter.matches(item, owned: [73], region: "us"))
        filter.chinese = true
        XCTAssertFalse(filter.matches(item, owned: [], region: "us"))
        item.supportsChinese = true
        XCTAssertTrue(filter.matches(item, owned: [], region: "us"))
        filter.price = 0...1
        XCTAssertFalse(filter.matches(item, owned: [], region: "us"))
        var next = StoreItem(id: 74, name: "Another", price: "$2", discount: 70)
        next.saleEnd = 200
        XCTAssertEqual(SaleOrder.ending.sorted([item,next]).first?.id, next.id)
        XCTAssertEqual(SaleOrder.deepest.sorted([item,next]).first?.id, next.id)
        let store = ConsoleCatalog.url(.xbox, "热销")
        XCTAssertTrue(ConsoleCatalog.valid(store, source: store))
        XCTAssertFalse(ConsoleCatalog.valid(ConsoleCatalog.url(.psn, "热销"), source: store))
        XCTAssertFalse(ConsoleCatalog.valid(URL(string: "https://www.xbox.com/en-GB/games/")!, source: store))
    }

    func testV4SharedMetricsAndThemeGeometry() {
        XCTAssertEqual(PlayLogPalette.allCases.count, 8)
        XCTAssertEqual(PlayLogLayout.allCases.count, 6)
        for layout in PlayLogLayout.allCases {
            XCTAssertTrue((20...24).contains(layout.radius), "Card radius must stay rounded in every preset")
            XCTAssertTrue([10, 13, 18].contains(layout.gap))
            XCTAssertEqual(PlayLogUI.moduleHorizontalInset(layout),
                           layout == .focus || layout == .stream ? 16 : 0)
        }
        XCTAssertEqual(PlayLogUI.coverRadius, 12)
        XCTAssertGreaterThanOrEqual(PlayLogUI.touchTarget, 44)
        XCTAssertEqual(PlayLogUI.metricWidth(total: 300, count: 3, spacing: 8), 284.0 / 3, accuracy: 0.001)
        XCTAssertEqual(PlayLogUI.metricWidth(total: 300, count: 1, spacing: 8), 300)
        XCTAssertEqual(PlayLogUI.metricWidth(total: 10, count: 3, spacing: 8), 0)
        XCTAssertEqual(PlayLogUI.metricWidth(total: 300, count: 0, spacing: 8), 0)
    }

    func testRecentPreviewAndCataloguePresentation() throws {
        let rows=(1...5).map{i in Session(id:"play-\(i)",title:"Game",platform:"Epic",device:"PC",start:i,end:i+1,rev:1,account:"Epic1",appId:"a")}
        var deleted=rows[0];deleted.id="deleted";deleted.deleted=true
        var library=rows[0];library.id="library";library.kind="library"
        let recent=RecentPlayPreview.events(rows+[deleted,library])
        XCTAssertEqual(recent.count,5)
        XCTAssertEqual(Array(recent.prefix(RecentPlayPreview.limit)).map(\.id),["play-5","play-4","play-3"])
        var profile=BrowserProfile(site:.epic,alias:"Epic1",id:UUID())
        let item=Candidate(title:"Game",appId:"a",cover:"")
        try profile.receive([item])
        try profile.completeCatalogue(item,steamID:10,steamTitle:"中文名称")
        let index=CatalogueVersionIndex([profile])
        var other=library;other.account="Epic2";other.id="other"
        XCTAssertNil(index.displayTitle(other))
        XCTAssertEqual(index.displayTitle(library),"中文名称")
        let query=ShelfQuery(entries:[library,other]+rows,groups:[],profiles:[],observations:[],platform:"Epic",account:"Epic1",order:"名称",search:"中文名称",progressFilter:"",collectionFilter:"",day:Date(),catalogue:index)
        let result=query.result()
        XCTAssertEqual(result.games.first?.title,"中文名称")
        XCTAssertEqual(result.games.first?.versions.first?.title,"Game")
        XCTAssertEqual(result.games.first?.sessions.count,5)
    }

    func testActivityMonthLeapYearAndGridBounds() throws {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(secondsFromGMT:0)!
        let feb=try XCTUnwrap(cal.date(from:DateComponents(year:2024,month:2,day:23)))
        let month=ActivityMonth(rows:[],selected:feb,calendar:cal)
        XCTAssertEqual(month.days.count,29)
        XCTAssertEqual(month.leading,3)
        XCTAssertEqual(month.weekCount,5)
        XCTAssertNil(month.day(at:2))
        XCTAssertEqual(cal.component(.day,from:try XCTUnwrap(month.day(at:3)).id),1)
        XCTAssertEqual(cal.component(.day,from:try XCTUnwrap(month.day(at:31)).id),29)
        XCTAssertNil(month.day(at:32))
        let march=try XCTUnwrap(cal.date(byAdding:.month,value:1,to:feb))
        let next=ActivityMonth(rows:[],selected:march,calendar:cal)
        XCTAssertEqual(next.days.count,31)
        XCTAssertEqual(next.leading,4)
        XCTAssertEqual(next.weekCount,5)
    }

    func testDayActivityUsesActualIntervalsAndHalfOpenDates() {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let day=Date(timeIntervalSince1970:172800)
        let past=Session(id:"past",title:"Game",platform:"Steam",device:"PC",start:172700,end:172800,rev:1)
        var crossing=past;crossing.id="crossing";crossing.end=173000;crossing.achievement="manual"
        var next=past;next.id="next";next.start=259200;next.end=259300
        var deleted=crossing;deleted.id="deleted";deleted.deleted=true
        var owned=past;owned.id="owned";owned.kind="library";owned.start=172800;owned.end=172800;owned.minutes=9000
        var unknown=owned;unknown.id="unknown";unknown.start=0;unknown.end=0
        let result=DayActivitySnapshot(rows:[past,crossing,next,deleted,owned,unknown],day:day,calendar:calendar)
        XCTAssertEqual(result.plays.map(\.id),["crossing"])
        XCTAssertEqual(result.imports.map(\.id),["owned"])
        XCTAssertEqual(result.achievementNotes.map(\.id),["crossing"])
        let nextDay=DayActivitySnapshot(rows:[past,crossing,next,owned],day:day.addingTimeInterval(86400),calendar:calendar)
        XCTAssertEqual(nextDay.plays.map(\.id),["next"])
        XCTAssertTrue(nextDay.imports.isEmpty)
    }

    func testPlatformStatisticsUsesRealSessionsAndAccountVersions() {
        var library=Session(id:"lib",title:"Game",platform:"Steam",device:"导入",start:0,end:0,rev:1,account:"A",kind:"library",appId:"42",minutes:5000)
        var duplicate=library;duplicate.id="dup"
        var other=library;other.id="other";other.account="B"
        var play=library;play.id="play";play.kind=nil;play.device="PC";play.start=100;play.end=200
        var overlap=play;overlap.id="overlap";overlap.platform="Epic";overlap.device="Deck";overlap.start=150;overlap.end=250
        library.deleted=true
        let stats=RecordedPlatformStatistics([library,duplicate,other,play,overlap])
        XCTAssertEqual(stats.libraryCount,2)
        XCTAssertEqual(stats.playCount,2)
        XCTAssertEqual(stats.seconds,150)
        XCTAssertEqual(Set(stats.devices.map(\.id)),Set(["PC","Deck"]))
        XCTAssertEqual(stats.platforms.first(where:{$0.id=="Steam"})?.libraryCount,2)
        XCTAssertEqual(RecordedPlatformStatistics([duplicate]).devices.count,0)
        XCTAssertEqual(Set(stats.highlights.map(\.id)),Set(["play","overlap"]))
        let imports=RecordedPlatformStatistics([library,duplicate,other])
        XCTAssertEqual(imports.highlights.count,1)
        XCTAssertEqual(imports.highlights.first?.subtitle,"Steam")
        XCTAssertTrue(RecordedPlatformStatistics([library]).highlights.isEmpty)
    }

    func testAchievementTotalsAndExplicitRegion() throws {
        let totals=AchievementTotals([(0,0),(0,12),(4,4),(2,10),(7,3)])
        XCTAssertEqual(totals.covered,4)
        XCTAssertEqual(totals.perfect,1)
        XCTAssertEqual(totals.unlocked,6)
        XCTAssertEqual(totals.total,26)
        var profile=BrowserProfile(site:.steam,alias:"国区",id:UUID())
        XCTAssertEqual(profile.regionLabel,"未提供")
        let legacy=try JSONDecoder().decode(BrowserProfile.self,from:JSONEncoder().encode(profile))
        XCTAssertNil(legacy.declaredRegion)
        profile.declaredRegion="中国大陆"
        let restored=try JSONDecoder().decode(BrowserProfile.self,from:JSONEncoder().encode(profile))
        XCTAssertEqual(restored.regionLabel,"中国大陆（自填）")
    }

    func testV47ShelfPreferenceAndAccountIsolation() throws {
        let suite="v47.shelf."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        defaults.set(true,forKey:"shelfGrid")
        XCTAssertEqual(ShelfPresentationPreference.resolved("automatic",legacyGrid:true),"grid")
        XCTAssertEqual(ShelfPresentationPreference.choose("automatic",defaults:defaults),"automatic")
        XCTAssertNil(defaults.object(forKey:"shelfGrid"))
        XCTAssertEqual(ShelfPresentationPreference.resolved("tree",legacyGrid:false),"tree")
        let first=Session(id:"a",title:"Game A",platform:"Steam",device:"PC",start:100,end:200,rev:1,account:"shared",appId:"1")
        let second=Session(id:"b",title:"Game B",platform:"Epic",device:"PC",start:100,end:200,rev:1,account:"shared",appId:"2")
        var note=first;note.id="note";note.start=200;note.end=200;note.achievement="note"
        let all=ShelfQuery(entries:[first,second,note],groups:[],profiles:[],observations:[],platform:"全部",account:"",order:"名称",search:"",progressFilter:"",collectionFilter:"",day:.now)
        XCTAssertEqual(all.result().accountChoices,[["Epic","shared"],["Steam","shared"]])
        XCTAssertEqual(all.result().count,2)
        let steam=ShelfQuery(entries:[first,second,note],groups:[],profiles:[],observations:[],platform:"Steam",account:"shared",order:"名称",search:"",progressFilter:"",collectionFilter:"",day:.now)
        XCTAssertEqual(steam.result().games.count,1)
        XCTAssertEqual(steam.result().count,1)
        func matches(_ id:String,_ platform:String) -> [String] {
            ShelfQuery(entries:[first,second,note],groups:[],profiles:[],observations:[],platform:platform,account:"shared",order:"名称",search:id,progressFilter:"",collectionFilter:"",day:.now).result().games.map{ $0.title }
        }
        XCTAssertEqual(matches(" 1 ","Steam"),["Game A"])
        XCTAssertEqual(matches("1","Epic"),[])
        XCTAssertEqual(matches("2","Epic"),["Game B"])
    }

    func testV47RejectsInvalidPlatformSnapshots() throws {
        let user="76561198000000001"
        let good=SteamGameActivity(appId:"42",minutes:0,recentMinutes:nil,lastPlayed:nil)
        let account=SteamAccountActivity(uid:user,synced:1,failed:0,automatic:0,entries:[good])
        XCTAssertEqual(try SteamActivityService.validated([account]),[account])
        XCTAssertThrowsError(try SteamActivityService.validated([account,account]))
        let overflow=SteamGameActivity(appId:"42",minutes:Int.max,recentMinutes:0,lastPlayed:0)
        XCTAssertThrowsError(try SteamActivityService.validated([SteamAccountActivity(uid:user,synced:1,failed:0,automatic:0,entries:[overflow])]))
        let medal=CachedAchievement.Entry(id:"test",name:"Example",icon:"",time:0,rarity:nil)
        let snapshot=CachedAchievement(uid:user,appId:"42",title:"Example",updated:1,total:1,unlocked:1,recent:[medal])
        XCTAssertEqual(try CachedAchievement.validated([snapshot]).count,1)
        XCTAssertThrowsError(try CachedAchievement.validated([snapshot,snapshot]))
        let invalid=CachedAchievement(uid:user,appId:"42",title:"Example",updated:1,total:0,unlocked:1,recent:[])
        XCTAssertThrowsError(try CachedAchievement.validated([invalid]))
        XCTAssertEqual(AchievementTotals([(Int.max,Int.max),(1,2)]).total,2)
    }

    func testArchiveSpecificOrderSurvivesReloadAndInvalidData() throws {
        var value=TodayLayout.read(Data(),dashboard:false)
        XCTAssertFalse(value.visible.contains(.metrics))
        value.show(.metrics,true)
        value.order.reverse()
        value.show(.reports,false)
        let store=try XCTUnwrap(UserDefaults(suiteName:"testing."+UUID().uuidString))
        defer { store.removeObject(forKey:TodayLayout.key("local")) }
        store.set(try JSONEncoder().encode(value),forKey:TodayLayout.key("local"))
        XCTAssertEqual(TodayLayout.read(try XCTUnwrap(store.data(forKey:TodayLayout.key("local"))),dashboard:true),value)
        XCTAssertNil(store.data(forKey:TodayLayout.key("another")))
        for module in TodayModule.allCases {value.show(module,false)}
        XCTAssertEqual(value.visible.count,1)
        value.order=[.week,.week]
        XCTAssertEqual(TodayLayout.read(try JSONEncoder().encode(value),dashboard:true).visible,TodayLayout.standard(dashboard:true).visible)
    }

    func testResumeAndLibraryUseConfirmedCoverWithoutChangingPlays() throws {
        let image="https://images.gog-statics.com/updated.jpg"
        var row=Session(id:"lib",title:"Portal",platform:"GOG",device:"导入",start:0,end:0,rev:1,account:"GOG1",cover:image,kind:"library",appId:"1")
        var play=row
        play.id="event";play.kind=nil;play.start=200;play.end=600;play.cover="https://images.gog-statics.com/old.jpg"
        var other=play
        other.account="GOG2";other.id="other";other.end=500;other.cover=nil
        let input = HomeInput(rows: [other, play, row], groups: [], profiles: [], day: play.date, calendar: .current)
        let resume = HomeSnapshot(input).recent.map(\.row)
        XCTAssertEqual(resume.map(\.id),["event","other"])
        XCTAssertEqual(resume.first?.cover,image)
        XCTAssertNil(resume.last?.cover)
        XCTAssertNotEqual(play.cover,image)
        let query=ShelfQuery(entries:[other,play,row],groups:[],profiles:[],observations:[],platform:"GOG",account:"GOG1",order:"名称",search:"portal",progressFilter:"",collectionFilter:"",day:Date())
        let result=query.result()
        XCTAssertEqual(result.aliases,["GOG1","GOG2"])
        XCTAssertEqual(result.games.first?.cover?.absoluteString,image)
        XCTAssertEqual(result.seconds,400)
        row.deleted=true
        XCTAssertTrue(HomeSnapshot(HomeInput(rows: [row], groups: [], profiles: [], day: play.date, calendar: .current)).library.isEmpty)
    }

    func testCalendarSweepAndReportRankingPreserveRealData() throws {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let day=try XCTUnwrap(calendar.date(from:DateComponents(year:2024,month:2,day:29)))
        let midnight=Int(day.timeIntervalSince1970)
        let a=Session(id:"a",title:"Game",platform:"Steam",device:"PC",start:midnight-60,end:midnight+120,rev:1,appId:"10")
        let b=Session(id:"b",title:"Game",platform:"Steam",device:"PC",start:midnight+60,end:midnight+180,rev:1,appId:"10")
        var deleted=a;deleted.id="gone";deleted.deleted=true
        var library=a;library.id="lib";library.kind="library";library.start=0;library.end=0
        let rows=[a,b,deleted,library]
        XCTAssertEqual(daily(rows,count:2,ending:day,calendar:calendar).map(\.seconds),[60,180])
        let overview = HomeSnapshot(HomeInput(rows: rows, groups: [], profiles: [], day: day, calendar: calendar))
        XCTAssertEqual(overview.today.seconds, 180)
        XCTAssertEqual(overview.today.hours.reduce(0) { $0 + $1.value }, 180)
        XCTAssertEqual(overview.total, 240)
        XCTAssertEqual(overview.streak, 2)
        XCTAssertEqual(overview.played, 1)
        XCTAssertEqual(overview.library.count, 1)
        XCTAssertEqual(overview.year.games.count, 1)
        XCTAssertEqual(overview.timeline.count, 1)
        let report=UsageReportInput(rows:rows,identityRows:rows,links:[],range:7,focus:day,platform:"",anchor:day,calendar:calendar).result()
        XCTAssertEqual(report.subset.first?.seconds,180)
        XCTAssertEqual(report.sessions,2)
        XCTAssertEqual(report.ranking.first?.seconds,180)
        let annual=AnnualReportInput(rows:rows,identityRows:rows,links:[],profiles:[],year:2024,calendar:calendar).result()
        XCTAssertEqual(annual.days.count,366)
        XCTAssertEqual(annual.seconds,240)
        XCTAssertEqual(annual.months[1],240)
        XCTAssertEqual(annual.sessions,2)
        XCTAssertEqual(annual.ranking.count,1)
    }

    func testLegacyLayoutAndFilteredDragKeepHiddenSlots() throws {
        let old = TodayLayout(order: [.recent, .resume, .metrics, .tools, .week, .reports], hidden: [.resume, .tools])
        var layout = TodayLayout.read(try JSONEncoder().encode(old), dashboard: true)
        XCTAssertEqual(layout.visible.filter { old.order.contains($0) }, old.visible)
        XCTAssertTrue(Set([TodayModule.picks, .memories, .monthlyReview, .statistics]).isSubset(of: layout.visible))
        XCTAssertEqual(Set(layout.order), Set(TodayModule.allCases))
        let active = layout.visible
        layout.move(IndexSet(integer: 0), to: active.count, within: active)
        XCTAssertEqual(layout.visible, [.metrics, .week, .reports, .statistics, .picks, .memories, .monthlyReview, .recent])
        XCTAssertEqual(layout.order[1], .resume)
        XCTAssertEqual(layout.order[3], .tools)
        layout.show(.goal, true)
        XCTAssertEqual(layout.visible.last, .goal)
        XCTAssertEqual(TodayLayout.read(try JSONEncoder().encode(layout), dashboard: false), layout)
    }

    func testAchievementsAreDatedAndLibraryMinutesAreNotPlays() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let t = Int(start.timeIntervalSince1970)
        let library = Session(id: "a", title: "Example", platform: "Steam", device: "PC",
                              start: 0, end: 0, rev: 1, kind: "library", appId: "7", minutes: 45000)
        var play = library
        play.id = "b"; play.kind = nil; play.start = t - 100; play.end = t + 100; play.achievement = "手记"
        var profile = PersonalProfile(identity: PersonalIdentity(library))
        profile.status = "通关"; profile.completedAt = t; profile.collections = ["系列·测试"]
        profile.challenges = [PersonalChallenge(title: "任务", doneAt: t + 1)]
        let entries = [0, t - 1, t].map { CachedAchievement.Entry(id: String($0), name: "目标", icon: "", time: $0, rarity: nil) }
        let cache = CachedAchievement(uid: "76561198000000000", appId: "7", title: "Example",
                                      updated: t + 10, total: 10, unlocked: 9, recent: entries)
        let summary = AchievementSummary(rows: [library, play], profiles: [profile], snapshots: [cache], year: 2026, calendar: cal)
        XCTAssertEqual(summary.unlocks, 1)
        XCTAssertEqual(summary.totals.unlocked, 9)
        XCTAssertEqual(summary.notes.count, 1)
        XCTAssertEqual(summary.challenges, 1)
        let data = HomeSnapshot(HomeInput(rows: [library, play], groups: [], profiles: [profile], day: start, calendar: cal))
        XCTAssertEqual(data.year.seconds, 100)
        XCTAssertEqual(data.total, 200)
        // The two totals coexist. A dated session cannot hide or inflate the platform total.
        XCTAssertEqual(data.libraryPlaytime?.seconds, 45000 * 60)
        XCTAssertEqual(data.libraryPlaytime?.played, 1)
        let imported = HomeSnapshot(HomeInput(rows:[library],groups:[],profiles:[],day:start,calendar:cal))
        XCTAssertEqual(imported.libraryPlaytime?.seconds, 45000 * 60)
        XCTAssertEqual(imported.libraryPlaytime?.parts.first?.title, "Example")
        XCTAssertEqual(imported.year.seconds, 0)
        XCTAssertEqual(imported.total, 0)
        XCTAssertEqual(data.finished.count, 1)
        XCTAssertEqual(data.series.first?.complete, 1)
        let result = AnnualReportInput(rows: [library, play], identityRows: [library, play], links: [],
                                       profiles: [profile], year: 2026, calendar: cal).result()
        XCTAssertEqual(result.first, 0)
        XCTAssertEqual(result.finished, 1)
        play.status = "通关"
        let both = YearStatus(plays: [play], catalogue: RecordingChoice.catalog([library, play]),
                              profiles: [profile], identity: GameIdentity([library, play]), start: t, end: t + 3600)
        XCTAssertEqual(both.finished.count, 1)
        let manual = YearStatus(plays: [play], catalogue: RecordingChoice.catalog([library, play]),
                                profiles: [], identity: GameIdentity([library, play]), start: t, end: t + 3600)
        XCTAssertEqual(manual.finished.count, 1)
        XCTAssertEqual(result.breakdown.hours.reduce(0) { $0 + $1.value }, 100)
    }

    func testLargeShelfOnWorker() async {
        let entries=(1...10000).map {i in
            Session(id:String(i),title:"Game \(i)",platform:"Epic",device:"导入",start:0,end:0,rev:1,
                    account:"A",kind:"library",appId:String(i),minutes:i)
        }
        let query=ShelfQuery(entries:entries,groups:[],profiles:[],observations:[],platform:"全部",account:"",order:"平台时长",search:"",progressFilter:"",collectionFilter:"",day:Date())
        let start=Date()
        let result=await Task.detached{query.result()}.value
        XCTAssertEqual(result.games.count,10000)
        XCTAssertEqual(result.games.first?.title,"Game 10000")
        print("SHELF_QUERY_10000 seconds",Date().timeIntervalSince(start))
    }

    func testMonthlyRecapClipsBoundariesAndDoesNotDoubleCount() throws {
        var cal=Calendar(identifier:.gregorian);cal.timeZone=TimeZone(secondsFromGMT:0)!
        let first=try XCTUnwrap(cal.date(from:DateComponents(year:2024,month:2,day:1)))
        let end=try XCTUnwrap(cal.date(byAdding:.month,value:1,to:first))
        let a=Int(first.timeIntervalSince1970),b=Int(end.timeIntervalSince1970)
        let cross=Session(id:"cross",title:"Game",platform:"Steam",device:"PC",start:a-60,end:a+120,rev:1)
        var overlap=cross;overlap.id="overlap";overlap.start=a+60;overlap.end=a+180
        var last=cross;last.id="last";last.start=b-30;last.end=b+100
        var deleted=cross;deleted.id="deleted";deleted.deleted=true
        var library=cross;library.id="library";library.kind="library";library.minutes=5000
        var outside=cross;outside.id="outside";outside.start=b;outside.end=b+20
        let snapshot=MonthlyPlaySnapshot(rows:[cross,overlap,last,deleted,library,outside],selected:first,calendar:cal)
        XCTAssertEqual(snapshot.days.count,29)
        XCTAssertEqual(snapshot.seconds,210)
        XCTAssertEqual(snapshot.active,2)
        XCTAssertEqual(snapshot.sessions.count,3)
        XCTAssertEqual(snapshot.peakDay?.id,first)
        XCTAssertEqual(snapshot.sessions.first?.end,b)
        XCTAssertEqual(snapshot.sessions(on:first).map(\.id),["overlap","cross"])
        XCTAssertEqual(snapshot.sessions(on:first).map(\.start),[a+60,a])
        XCTAssertTrue(snapshot.sessions(on:end).isEmpty)
        XCTAssertNil(MonthlyPlaySnapshot(rows:[],selected:first,calendar:cal).peakDay)
    }

}
