let firstPage = """
<a class="search_result_row" data-ds-appid="730"><span class="title">Counter-Strike 2</span><div class="discount_final_price">免费</div></a>
<a class="search_result_row" data-ds-appid="40"><span class="title">A &amp; B</span></a>
"""
let sample = try StoreSearch.parse(firstPage,start:0,total:30)
precondition(sample.hits.count==2 && sample.hits.last?.name=="A & B" && sample.next==2)
let last = try StoreSearch.parse(firstPage,start:28,total:30)
precondition(last.next==nil)
precondition(StoreSearch.score("ELDEN RING",query:"老头环")==100)
precondition(StoreSearch.score("Counter-Strike 2",query:"ＣＳ２")==100)
precondition(StoreSearch.score("Hollow Knight",query:"hlkn")>0)
precondition(StoreSearch.score("Portal",query:"hlkn")==0)
do { _ = try StoreSearch.parse("<html></html>",start:0,total:2);fatalError("invalid page") }
catch StoreSearch.Issue.format {}
print("Search contract passed")
let illustrated=try StoreSearch.parse(#"<a class="search_result_row" data-ds-appid="730" data-discount="40"><img src="https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/730/abc/capsule_sm_120.jpg?t=1"><span class="title">CS2</span></a>"#,start:0,total:1)
precondition(illustrated.hits[0].image?.contains("/abc/")==true && illustrated.hits[0].discount==40)

let exactHits = [StoreSearch.Hit(id:11,name:"Example Game",price:nil),StoreSearch.Hit(id:12,name:"Example Game DLC",price:nil)]
precondition(StoreSearch.exactMatch("Example Game",hits:exactHits)?.id==11)
precondition(StoreSearch.exactMatch("Example",hits:exactHits)==nil)
precondition(StoreSearch.exactMatch("Example Game",hits:exactHits+[.init(id:13,name:"Example Game",price:nil)])==nil)
let filtered = try StoreSearch.parse(#"<a class="search_result_row" data-ds-appid="11"><span class="title">Example</span><div class="col search_released">2022 年 3 月 1 日</div><span class="search_review_summary positive" data-tooltip-html="92% 的用户好评"></span></a>"#,start:0,total:1)
precondition(filtered.hits.first?.year==2022 && filtered.hits.first?.positivePercent==92)
let punctuated=[StoreSearch.Hit(id:31,name:"Example: Game™",price:nil),StoreSearch.Hit(id:32,name:"Example Game",price:nil)]
precondition(StoreSearch.exactMatch("ＥＸＡＭＰＬＥ: game",hits:punctuated)?.id==31)
precondition(StoreSearch.exactMatch("Example Game",hits:punctuated)?.id==32)
precondition(StoreSearch.exactMatch("Example: Game Deluxe",hits:punctuated)==nil)
precondition(StoreSearch.exactMatch("Example: Game",hits:punctuated+[.init(id:33,name:"Example: Game®",price:nil)])==nil)
precondition(StoreSearch.exactMatch("Player’s Game — Edition",hits:[.init(id:34,name:"Player's Game - Edition",price:nil)])?.id==34)
precondition(StoreSearch.exactMatch("Player’s Game — Edition",hits:[.init(id:34,name:"Player's Game",price:nil)])==nil)
print("Conservative catalogue matching: punctuation, editions, trademarks and ambiguity")

let unrelated=try StoreSearch.parse(#"<a class="search_result_row" data-ds-appid="12"><span class="title">No review</span><span data-tooltip-html="90% off"></span></a>"#,start:0,total:1)
precondition(unrelated.hits.first?.positivePercent==nil)

let epicOG = #"<meta content='Example Game | Epic Games Store' property='og:title'><meta property="og:image" content="https://cdn1.epicgames.com/sample.jpg?width=600&amp;height=900">"#
precondition(StoreSearch.epicImage(in:epicOG,title:"Example Game")=="https://cdn1.epicgames.com/sample.jpg")
precondition(StoreSearch.epicImage(in:epicOG,title:"Example Game Deluxe")==nil)
precondition(StoreSearch.epicImage(in:epicOG.replacingOccurrences(of:"cdn1.epicgames.com",with:"cdn1.epicgames.com.example.org"),title:"Example Game")==nil)
precondition(StoreSearch.epicImage(in:epicOG+#"<meta property="og:image" content="https://cdn1.epicgames.com/other.jpg">"#,title:"Example Game")==nil)
print("Epic product page artwork validation passed")

precondition(StoreSearch.nonemptyQuery("  \n ")==nil)
precondition(StoreSearch.nonemptyQuery("  Example  ")=="Example")
let tagged=try StoreSearch.parse(#"<a class="search_result_row" data-ds-appid="55" data-ds-tagids="[19,21,999999,19]"><span class="title">Tags</span></a>"#,start:0,total:1)
precondition(tagged.hits.first?.tags==["动作","冒险"])
precondition(sample.hits.first?.tags.isEmpty==true)
let publicRows = """
<div class="achieveRow"><div class="achieveImg"><img src="https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/55/a.jpg"></div>
<div class="achievePercent">42.1%</div><div class="achieveTxt"><h3>First &amp; second</h3><h5>Public description</h5></div></div>
<div class="achieveRow"><img src="https://steamstatic.com.invalid/apps/55/b.jpg"><div class="achievePercent">120%</div><div class="achieveTxt"><h3>Second</h3></div></div>
<div class="achieveRow"><img src="https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/99/c.jpg"><div class="achievePercent">0%</div><div class="achieveTxt"><h3>Third</h3></div></div>
"""
let publicAchievement=try StoreSearch.parseAchievements(publicRows,appID:55)
precondition(publicAchievement.count==3 && publicAchievement[0].name=="First & second")
precondition(publicAchievement[0].percent==42.1 && publicAchievement[0].icon != nil)
precondition(publicAchievement[1].percent==nil && publicAchievement[1].icon==nil)
precondition(publicAchievement[2].percent==0 && publicAchievement[2].icon==nil)
do { _=try StoreSearch.parseAchievements("<h3>Login</h3>",appID:55);fatalError("unknown page must not be empty success") }
catch StoreSearch.Issue.format {}
precondition(StoreSearch.Facet.genre("动作").parameters==["tags":"19"])
precondition(StoreSearch.Facet.developer("A & B").parameters==["developer":"A & B"])
precondition(StoreSearch.Facet.publisher("A").parameters==["publisher":"A"])
let withClasses=publicRows.replacingOccurrences(of:"achieveRow",with:"achieveRow unlocked")
    .replacingOccurrences(of:"42.1%",with:"<span>42,1%</span>")
let localizedRows=try StoreSearch.parseAchievements(withClasses,appID:55)
precondition(localizedRows.count==3 && localizedRows[0].percent==42.1)
precondition(StoreSearch.cataloguePath(URL(string:"https://steamcommunity.com/achievements/55/?l=schinese")!,appID:55))
precondition(!StoreSearch.cataloguePath(URL(string:"https://steamcommunity.com/stats/99/achievements/")!,appID:55))
precondition(!StoreSearch.cataloguePath(URL(string:"https://untrusted.invalid/achievements/55")!,appID:55))
let rates=try StoreSearch.globalRates(Data(#"{"achievementpercentages":{"achievements":[{"name":"FIRST","percent":"5.2"},{"name":"BAD","percent":105},{"name":"FIRST","percent":1},{"name":"SECOND","percent":0}]}}"#.utf8))
precondition(rates.count==2 && rates[0].apiOnly && rates[0].percent==5.2 && rates[1].percent==0)
print("V4-04 search empty, explicit Steam tags and public achievement catalogue")

do {
    let products = [
        StoreSearch.Hit(id: 2, name: "Example Deluxe", price: nil),
        StoreSearch.Hit(id: 1, name: "Example", price: nil),
        StoreSearch.Hit(id: 2, name: "Example", price: nil),
        StoreSearch.Hit(id: 3, name: "ELDEN RING", price: nil),
        StoreSearch.Hit(id: 0, name: "Example", price: nil)
    ]
    precondition(StoreSearch.localMatches(products, query: " Example ").map(\.id) == [1, 2])
    precondition(StoreSearch.localMatches(products, query: "老头环").first?.id == 3)
    precondition(StoreSearch.localMatches(products, query: "2").map(\.id) == [2])
    precondition(StoreSearch.localMatches(products, query: "   ").isEmpty)
    do { _ = try StoreSearch.parse(firstPage, start: Int.max, total: Int.max); fatalError("cursor overflow") }
    catch StoreSearch.Issue.format {}
    print("PASS: offline Steam product ID, alias, stable ranking, duplicate ownership and cursor bounds")
}

let discoveryPage = try StoreSearch.parse("""
<a class="search_result_row" data-ds-appid="83" data-ds-tagids="[19,1774]">
<span class="title">Sample Game</span>
<div class="search_price_discount_combined" data-price-final="399" data-discount-expiration="1893456000"><div class="discount_pct">-60%</div>
<div class="discount_final_price">$3.99</div></div>
<span class="search_review_summary positive" data-tooltip-html="1,259 篇用户评测中有 93% 为好评"></span></a>
<a class="search_result_row" data-ds-appid="84"><span class="title">Legacy</span><div class="col search_price">免费游玩</div></a>
<a class="search_result_row" data-ds-appid="85"><span class="title">Pending</span><div class="discount_final_price"> </div></a>
""", start: 0, total: 3)
precondition(discoveryPage.hits.map(\.id) == [83,84,85])
let deal = discoveryPage.hits[0]
precondition(deal.reviews == 1259 && deal.positivePercent == 93 && deal.cents == 399)
precondition(deal.discount == 60 && deal.expiry == 1893456000 && deal.tags == ["动作", "射击"])
precondition(discoveryPage.hits[1].price == "免费游玩" && discoveryPage.hits[2].price == nil)

let gameSchema=Data(#"{"response":{"achievements":[{"internal_name":"Achievement_GOSCC_4","localized_name":"同行","icon":"7a2.jpg","player_percent_unlocked":"48.6","hidden":true},{"internal_name":"other","localized_name":"归来","icon":"../evil.jpg"}]}}"#.utf8)
let partlyMissing=Data(#"{"response":{"achievements":[{"internal_name":"rare","icon":"../bad.jpg","icon_normal":"7a3.png"}]}}"#.utf8)
let recoveredArt=try StoreSearch.gameAchievements(partlyMissing,appID:1426210)
precondition(recoveredArt.first?.icon?.hasSuffix("/apps/1426210/7a3.png")==true)
let decodedGame=try StoreSearch.gameAchievements(gameSchema,appID:1426210)
precondition(decodedGame.count==2 && decodedGame[0].name=="同行" && decodedGame[0].percent==48.6)
precondition(decodedGame[0].icon?.hasSuffix("/apps/1426210/7a2.jpg")==true && decodedGame[1].icon==nil)
precondition(decodedGame.allSatisfy{$0.unlocked==nil} && decodedGame[0].hidden)

let pointShop=Data(#"{"response":{"definitions":[{"appid":42,"point_cost":"500","community_item_data":{"item_title":"星空","item_image_large":"art.png"}},{"appid":77,"community_item_data":{"item_image_small":"unrelated.png"}}]}}"#.utf8)
let pointItems=try StoreSearch.collectibles(pointShop,appID:42,badges:false)
precondition(pointItems.count==1 && pointItems.first?.points==500)
let badgeData=Data(#"{"response":{"item_definitions":[{"appid":42,"item_class":1,"item_key_values":{"level_images":{"1":"x.png","2":"y.png"}}},{"appid":42,"item_class":2,"item_image_large":"no.png"}]}}"#.utf8)
let badgeItems=try StoreSearch.collectibles(badgeData,appID:42,badges:true)
precondition(badgeItems.count==2 && badgeItems.first?.id=="x.png")

let simulatedText="于 2025年11月6日 下午 2:12 解锁"
let earlyText="解锁时间 2025 年 11 月 6 日 上午 11:50"
let time1=StoreSearch.unlockSortKey(earlyText)
let time2=StoreSearch.unlockSortKey(simulatedText)
precondition(time1 != nil && time2 != nil && time2! - time1! == 8520)
precondition(StoreSearch.unlockSortKey("2025 年 02 月 30 日 20:10")==nil)
precondition(StoreSearch.statisticsPath(URL(string:"https://steamcommunity.com/id/sample/stats/42/achievements/?l=schinese")!,appID:42,owner:"id/sample",html:""))
precondition(!StoreSearch.statisticsPath(URL(string:"https://steamcommunity.com/id/other/stats/42/achievements/")!,appID:42,owner:"id/sample",html:""))
precondition(StoreSearch.collectibleIcon("https://example.invalid/community_assets/images/items/42/a.png",appID:42)==nil)
precondition(StoreSearch.collectibleIcon("https://shared.fastly.steamstatic.com/community_assets/images/items/50/a.png",appID:42)==nil)
print("PASS: localized schema, public icon scope, badge levels, point items and unlock chronology")

do {
    let epic=Data(#"{"data":{"Catalog":{"searchStore":{"elements":[{"id":"abc","title":"Gold","offerType":"BASE_GAME","price":{"totalPrice":{"discountPrice":3960,"currencyCode":"CNY","currencyInfo":{"decimals":2}}}}]}}}}"#.utf8)
    let gog=Data(#"{"products":[{"id":"10","title":"Gold","productType":"game","price":{"finalMoney":{"amount":"9.99","currency":"USD"}}}]}"#.utf8)
    let a=try StoreSearch.offer(epic,title:"Gold",epic:true)
    let b=try StoreSearch.offer(gog,title:"Gold",epic:false)
    precondition(a.currency=="CNY" && b.currency=="USD")
    precondition((try? StoreSearch.offer(gog,title:"Gold Deluxe",epic:false))==nil)
    precondition(StoreSearch.lowMark(amount:1234,low:1234,samples:[2100,1700])=="追踪新低")
    precondition(StoreSearch.lowMark(amount:1234,low:1234,samples:[1234,1700])=="持平最低")
    precondition(StoreSearch.lowMark(amount:1234,low:nil,samples:[])==nil)
    print("PASS: regional Epic and GOG offers, edition isolation, tracked lows")
}

do {
    let page=#"<img src="https://shared.fastly.steamstatic.com/community_assets/images/items/42/x.png" class="badge_icon" data-earned="true"><div class="badge_icon"><img src="//cdn.fastly.steamstatic.com/steamcommunity/public/images/items/42/y.png"></div><img class="badge_icon" src="https://shared.fastly.steamstatic.com/community_assets/images/items/43/bad.png">"#
    let observed=try StoreSearch.gameBadges(page,appID:42)
    precondition(observed.map(\.id)==["x.png","y.png"] && observed[0].earned==true && observed[1].earned==nil)
    let raw=Data(#"{"response":{"item_definitions":[{"appid":42,"item_class":1,"item_key_values":{"badge_data":{"level_images":[null,"x.png","y.png"],"level_names":[null,"A","B"]}}}]}}"#.utf8)
    let merged=StoreSearch.badgeProgress(try StoreSearch.collectibles(raw,appID:42,badges:true),observed:observed)
    precondition(merged.count==2 && merged[0].name=="A" && merged[0].earned==true && merged[1].earned==nil)
    print("PASS: typed badge levels, opposite attribute order, earned proof and foreign game rejection")
}
