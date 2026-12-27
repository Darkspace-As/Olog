import SwiftUI

struct StoreItem: Identifiable {
    let id: Int
    let name: String
    var image: String? = nil
    var price: String? = nil
    var amount: Int? = nil
    var currency: String? = nil
    var original: String? = nil
    var discount = 0
    // Present only on a public search result that actually supplies a review summary.
    var searchPositivePercent:Int? = nil
    var searchYear:Int? = nil
    var searchTags:[String] = []
    var reviewCount: Int?
    var saleStart: Int?
    var saleEnd: Int?
    var releaseStamp: Int?
    var releaseLabel: String?
    var supportsChinese: Bool?
    var trackedLow = false
    var description = ""
    var fullDescription = ""
    var genres = [String]()
    var capabilities = [String]()
    var comingSoon: Bool?
    var productType: String?
    var parentAppID: Int?
    var checked: Date?
    var metadata: [(String,String)] = []
    var shots: [String] = []
    var requirements: [(String,String)] = []
    var languages = ""
    var features: [String] = []
    var systems: [String] = []
    var dlc: [Int] = []
    var achievementTotal: Int?
    var metacritic: Int?
    var criticURL:URL?
    var press=""
    var article=[StoreArticle]()
    var achievementSamples=[StoreSearch.PublicAchievement]()
    var chineseSupport:Bool? {
        if let supportsChinese {return supportsChinese}
        if languages.isEmpty {return nil}
        return ["中文","chinese","简体","繁体"].contains {languages.localizedCaseInsensitiveContains($0)}
    }
    func activeQuote(at date:Date) -> StoreItem {
        guard displayDiscount != nil,let saleEnd,saleEnd>0,TimeInterval(saleEnd)<=date.timeIntervalSince1970 else {return self}
        var expired=self
        expired.price=nil;expired.original=nil;expired.discount=0;expired.amount=nil;expired.saleEnd=nil
        return expired
    }
    var featureLabels:[String] {
        [chineseSupport.map{$0 ? "支持中文":"未列中文"} ?? "中文待确认",
         capabilities.contains("多人") ? "支持多人":"多人未标注",
         capabilities.contains("在线多人") ? "支持联网":"联网未标注"]
    }
    func matchingExpiry(_ quote:StoreItem)->Int? {
        guard quote.id==id,amount != nil,amount==quote.amount,currency != nil,currency==quote.currency,
              displayDiscount != nil,displayDiscount==quote.displayDiscount else {return nil}
        guard let end=quote.saleEnd,end>0,end<253402300800 else {return nil}
        return end
    }
    /// Show discount only when a current price and a valid provider discount exist.
    var displayDiscount: Int? {
        guard let price, !price.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              (1...100).contains(discount) else { return nil }
        return discount
    }
    var galleryPictures: [String] {
        var seen = Set<String>()
        var result = [header]
        seen.insert(header)
        for address in shots {
            guard let url=URL(string:address),PublicArtworkSession.allows(url),
                  seen.insert(address).inserted else { continue }
            result.append(address)
            if result.count == 11 { break }
        }
        return result
    }
    var link: URL { URL(string:"https://store.steampowered.com/app/\(id)/")! }
    var header: String { image.flatMap { $0.hasPrefix("https://") && !$0.isEmpty ? $0 : nil } ?? "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/header.jpg" }
}

struct SteamOpinion: Identifiable {
    let id, text: String
    let positive: Bool
    let created, helpful, minutes: Int?
}

struct OpinionPage {
    var entries: [SteamOpinion] = []
    var cursor: String?
    var count: Int?
    var positive: Int?
    var label: String?
    var checked: Date?
}

enum SteamStore {
    typealias Object = [String:Any]
    enum Failure: Error, Equatable { case invalid, throttled }

    // Connected iOS clients share the authenticated server cache with Web.
    // Direct Steam requests are reserved for local-only mode.
    struct Gateway {
        let base: URL
        let key: String
        let archive: String?
        let proof: Archive.Proof?

        func read(_ path: String,_ query: [String:String]) async throws -> Object {
            guard base.scheme == "https",!key.isEmpty else { throw Failure.invalid }
            let url = base.appending(path:path).appending(queryItems:query.sorted{$0.key<$1.key}.map {
                URLQueryItem(name:$0.key,value:$0.value)
            })
            var request = URLRequest(url:url,timeoutInterval:25)
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            try Archive.protectVerified(&request,archive,proof)
            let (body,response) = try await URLSession.shared.data(for:request)
            if (response as? HTTPURLResponse)?.statusCode == 429 { throw Failure.throttled }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  body.count <= 8*1024*1024,
                  let object = try JSONSerialization.jsonObject(with:body) as? Object else { throw Failure.invalid }
            return object
        }
    }

    // Normalized public shop schema produced by store_catalog.py.
    static func gatewayItem(_ obj:Object) -> StoreItem? {
        guard let id = obj["id"] as? Int,id > 0,id <= 4294967295,
              let name = obj["name"] as? String,!name.isEmpty else { return nil }
        var game=StoreItem(id:id,name:name)
        game.image=obj["image"] as? String
        game.price=(obj["price"] as? String).flatMap(StoreSearch.nonemptyQuery)
        game.saleStart = obj["sale_start"] as? Int
        game.saleEnd = obj["sale_end"] as? Int
        game.releaseStamp = obj["release_stamp"] as? Int
        game.releaseLabel = (obj["release"] as? String).flatMap(StoreSearch.nonemptyQuery)
        game.amount=obj["amount"] as? Int
        game.currency=obj["currency"] as? String
        game.original=obj["original"] as? String
        game.discount=obj["discount"] as? Int ?? 0
        game.description=obj["description"] as? String ?? ""
        game.fullDescription=obj["full_description"] as? String ?? ""
        game.genres=obj["genres"] as? [String] ?? []
        game.capabilities=obj["capabilities"] as? [String] ?? []
        game.comingSoon=obj["coming_soon"] as? Bool
        game.productType=obj["product_type"] as? String
        if game.productType=="dlc",let parent=obj["parent_app_id"] as? Int,
           parent>0,parent<=Int(UInt32.max),parent != id {game.parentAppID=parent}
        game.shots=obj["shots"] as? [String] ?? []
        game.requirements=(obj["requirements"] as? [[String]] ?? []).compactMap { $0.count == 2 ? ($0[0],$0[1]) : nil }
        game.languages=obj["languages"] as? String ?? ""
        game.features=obj["features"] as? [String] ?? []
        game.systems=obj["systems"] as? [String] ?? []
        game.dlc=obj["dlc"] as? [Int] ?? []
        game.achievementTotal=obj["achievement_total"] as? Int
        game.metacritic=obj["metacritic"] as? Int
        game.criticURL=StoreArticle.critic(obj["critic_url"] as? String)
        game.press=obj["press"] as? String ?? ""
        game.article=(obj["article"] as? [[String]] ?? []).prefix(54).compactMap{StoreArticle($0)}
        game.achievementSamples=StoreArticle.samples(obj["achievement_samples"] as? [[String]] ?? [],id:id)
        if let stamp=obj["checked"] as? Int,stamp > 0 { game.checked=Date(timeIntervalSince1970:Double(stamp)) }
        game.metadata=[("发行日期",obj["release"] as? String ?? ""),("开发商",obj["developers"] as? String ?? ""),
                       ("发行商",obj["publishers"] as? String ?? ""),("类型",game.genres.joined(separator:" · "))].filter{ !$0.1.isEmpty }
        return game
    }

    static func gatewayOpinions(_ obj:Object) throws -> OpinionPage {
        guard let rows=obj["entries"] as? [Object] else { throw Failure.invalid }
        let entries=rows.compactMap { row -> SteamOpinion? in
            guard let id=row["id"] as? String,let text=row["text"] as? String,let positive=row["positive"] as? Bool else {return nil}
            return SteamOpinion(id:id,text:text,positive:positive,created:row["created"] as? Int,
                                helpful:row["helpful"] as? Int,minutes:row["minutes"] as? Int)
        }
        let stamp=(obj["checked"] as? Int).flatMap { $0 > 0 ? Date(timeIntervalSince1970:Double($0)):nil }
        return OpinionPage(entries:entries,cursor:obj["cursor"] as? String,count:obj["count"] as? Int,
                           positive:obj["positive"] as? Int,label:obj["label"] as? String,checked:stamp)
    }

    private static let publicSession:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        config.httpMaximumConnectionsPerHost=4
        config.timeoutIntervalForResource=25
        return URLSession(configuration:config)
    }()

    static func fetch(_ path: String,_ query: [String:String]) async throws -> Object {
        guard var parts = URLComponents(string:path) else { throw Failure.invalid }
        let safe = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        parts.percentEncodedQuery = query.sorted { $0.key < $1.key }.map {
            $0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:safe) ?? "")
        }.joined(separator:"&")
        guard let url = parts.url else { throw Failure.invalid }
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:16)
        request.httpShouldHandleCookies=false
        let (body,response) = try await publicSession.data(for:request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 429 { throw Failure.throttled }
        guard status == 200,body.count<=8*1024*1024,
              response.url?.host==url.host,let object = try JSONSerialization.jsonObject(with:body) as? Object else { throw Failure.invalid }
        return object
    }

    static func money(_ cents:Int,_ code:String) -> String {
        (Decimal(cents)/100).formatted(.currency(code:code))
    }

    static func plain(_ value:String) -> String {
        // Steam descriptions are HTML fragments, never rendered as active web content.
        value.replacingOccurrences(of:"(?i)<br\\s*/?>|</(?:p|li|div)>",with:"\n",options:.regularExpression)
            .replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
            .replacingOccurrences(of:"&nbsp;",with:" ")
            .replacingOccurrences(of:"&quot;",with:"\"")
            .replacingOccurrences(of:"&#39;",with:"'")
            .replacingOccurrences(of:"&amp;",with:"&")
            .replacingOccurrences(of:"&lt;",with:"<")
            .replacingOccurrences(of:"&gt;",with:">")
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }

    static func item(_ obj:Object) -> StoreItem? {item(obj,includeDLC:false)}

    static func item(_ obj:Object,includeDLC:Bool) -> StoreItem? {
        guard let id = (obj["steam_appid"] ?? obj["id"]) as? Int,id > 0,id<=Int(UInt32.max),
              let title = obj["name"] as? String,!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        if let raw=obj["type"] {
            if let type=raw as? String {
                guard (includeDLC ? ["game","app","dlc"] : ["game","app"]).contains(type) else {return nil}
            }else if let type=raw as? Int { guard type==0 else {return nil} }
            else {return nil}
        }
        var game = StoreItem(id:id,name:title)
        game.productType=obj["type"] as? String
        if game.productType=="dlc",let full=obj["fullgame"] as? Object {
            let parent=(full["appid"] as? Int) ?? (full["appid"] as? String).flatMap(Int.init)
            if let parent,parent>0,parent<=Int(UInt32.max),parent != id {game.parentAppID=parent}
        }
        game.image = ["header_image", "large_capsule_image", "small_capsule_image", "capsule_image"]
            .compactMap { obj[$0] as? String }.first { $0.hasPrefix("https://") }
        game.releaseStamp = obj["release_date"] as? Int
        let cost = (obj["price_overview"] ?? obj["price"]) as? Object ?? obj
        game.saleStart = (cost["discount_start_date"] ?? obj["discount_start_date"]) as? Int
        game.saleEnd = (cost["discount_expiration"] ?? obj["discount_expiration"]) as? Int
        let code = cost["currency"] as? String ?? "CNY"
        if (obj["is_free"] as? Bool) == true { game.price = "免费" }
        else if let value = (cost["final"] ?? cost["final_price"]) as? Int,value >= 0,(cost["currency"] as? String) != nil {
            game.amount = value; game.currency = code
            game.price = (cost["final_formatted"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? money(value,code)
            game.discount = cost["discount_percent"] as? Int ?? 0
            if let initial = (cost["initial"] ?? cost["original_price"]) as? Int,initial > value {
                game.original = (cost["initial_formatted"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? money(initial,code)
                if game.discount == 0 { game.discount = Int((100-Double(value)*100/Double(initial)).rounded()) }
            }
        }
        game.description = String(plain(obj["short_description"] as? String ?? "").prefix(8000))
        game.fullDescription = String(plain((obj["about_the_game"] ?? obj["detailed_description"]) as? String ?? "").prefix(18000))
        game.languages = plain(obj["supported_languages"] as? String ?? "")
        let categories = obj["categories"] as? [Object] ?? []
        game.features = categories.compactMap { $0["description"] as? String }
        let ids = Set(categories.compactMap { $0["id"] as? Int })
        let groups: [([Int],String)] = [([2],"单人"),([1,9,20,36,37,38,39,47,48,49],"多人"),([20,36,38],"在线多人"),([9,38,39,48],"合作"),([24,37,39],"本地分屏"),([44],"远程同乐"),([23],"Steam 云存档"),([27],"跨平台多人"),([28],"完整控制器支持"),([18],"部分控制器支持"),([30],"创意工坊")]
        game.capabilities = groups.compactMap { ids.isDisjoint(with:$0.0) ? nil : $0.1 }
        game.dlc = (obj["dlc"] as? [Int] ?? []).filter { $0 > 0 }
        game.achievementTotal = (obj["achievements"] as? Object)?["total"] as? Int
        game.metacritic = (obj["metacritic"] as? Object)?["score"] as? Int
        if includeDLC {
            game.article=StoreArticle.parse(obj)
            game.press=String(plain(obj["reviews"] as? String ?? "").prefix(4000))
            game.criticURL=StoreArticle.critic((obj["metacritic"] as? Object)?["url"] as? String)
            let highlighted=(obj["achievements"] as? Object)?["highlighted"] as? [Object] ?? []
            game.achievementSamples=StoreArticle.samples(highlighted.map{[$0["name"] as? String ?? "",$0["path"] as? String ?? ""]},id:id)
        }
        let platforms = obj["platforms"] as? Object ?? [:]
        for (key,name) in [("windows","Windows"),("mac","macOS"),("linux","Linux")] {
            if platforms[key] as? Bool == true { game.systems.append(name) }
        }
        for (key,name) in [("pc_requirements","Windows"),("mac_requirements","macOS"),("linux_requirements","Linux")] {
            if let specs = obj[key] as? Object {
                for (field,title) in [("minimum","最低配置"),("recommended","推荐配置")] {
                    let value = plain(specs[field] as? String ?? "")
                    if !value.isEmpty { game.requirements.append((name+" · "+title,value)) }
                }
            }
        }
        game.shots = (obj["screenshots"] as? [Object] ?? []).compactMap { $0["path_full"] as? String }
        let date = (obj["release_date"] as? Object)?["date"] as? String
        game.releaseLabel = date
        game.comingSoon = (obj["release_date"] as? Object)?["coming_soon"] as? Bool
        let genres = (obj["genres"] as? [Object] ?? []).compactMap { $0["description"] as? String }
        game.genres = genres
        let fields = [("发行日期",date ?? ""),("开发商",(obj["developers"] as? [String] ?? []).joined(separator:"、")),
                      ("发行商",(obj["publishers"] as? [String] ?? []).joined(separator:"、")),("类型",genres.joined(separator:" · "))]
        game.metadata = fields.filter { !$0.1.isEmpty }
        return game
    }

    static let regions = [
        "cn": "中国大陆", "hk": "中国香港", "jp": "日本", "tw": "中国台湾", "us": "美国",
        "kr": "韩国", "ru": "俄罗斯", "tr": "土耳其", "ar": "阿根廷", "gb": "英国",
        "ca": "加拿大", "au": "澳大利亚", "nz": "新西兰", "sg": "新加坡", "my": "马来西亚",
        "th": "泰国", "id": "印度尼西亚", "ph": "菲律宾", "vn": "越南", "br": "巴西",
        "mx": "墨西哥", "cl": "智利", "co": "哥伦比亚", "pe": "秘鲁", "fr": "法国",
        "de": "德国", "it": "意大利", "es": "西班牙", "nl": "荷兰", "pl": "波兰",
        "ch": "瑞士", "no": "挪威", "se": "瑞典", "fi": "芬兰", "ua": "乌克兰",
        "kz": "哈萨克斯坦", "za": "南非", "sa": "沙特阿拉伯", "ae": "阿联酋", "in": "印度"
    ]
    static func parameters(_ region:String) -> [String:String] {
        ["cc":regions[region] == nil ? "cn" : region,"l":"schinese"]
    }
    static func browse(_ query:String,region:String = "cn",gateway:Gateway? = nil) async throws -> [String:[StoreItem]] {
        if let gateway {
            let result=try await gateway.read("store/browse",["region":region,"q":query])
            var groups=[String:[StoreItem]]()
            for (name,value) in result {
                guard let rows=value as? [Object] else {throw Failure.invalid}
                groups[name]=rows.compactMap(gatewayItem)
            }
            return groups
        }
        if !query.isEmpty {
            var params = parameters(region)
            params["term"] = query
            let result = try await fetch("https://store.steampowered.com/api/storesearch/",params)
            guard let items = result["items"] as? [Object] else { throw Failure.invalid }
            return ["搜索":items.compactMap(item)]
        }
        let result = try await fetch("https://store.steampowered.com/api/featuredcategories",parameters(region))
        var groups = [String:[StoreItem]]()
        for (key,title) in [("top_sellers","热销"),("specials","特惠"),("new_releases","新品"),("coming_soon","即将推出")] {
            if let items = (result[key] as? Object)?["items"] as? [Object] {
                groups[title] = items.compactMap(item)
            }
        }
        guard groups.values.contains(where:{ !$0.isEmpty }) else { throw Failure.invalid }
        return groups
    }

    // The featured-categories endpoint can be unavailable for some regions.
    // Independent bounded requests retain partial same-region sections.
    static func searchItem(_ hit:StoreSearch.Hit)->StoreItem {
        var item=StoreItem(id:hit.id,name:hit.name,image:hit.image,price:hit.price,original:hit.original,
                           discount:hit.discount,searchPositivePercent:hit.positivePercent,searchYear:hit.year)
        item.searchTags=hit.tags
        item.reviewCount = hit.reviews
        item.amount = hit.cents
        item.releaseLabel = hit.release
        item.saleEnd = hit.expiry
        item.saleStart = hit.began
        return item
    }

    static func recommendationPages(region:String, refresh:Bool=false) async throws -> [String:[StoreItem]] {
        @Sendable func section(_ name:String) async -> [StoreItem] {
            guard let page=try? await StoreSearch.page(board:name,query:"",region:region,start:0,refresh:refresh) else {return []}
            return page.hits.map(searchItem)
        }
        async let hot=section("热销")
        async let deals=section("特惠")
        async let recent=section("新品")
        async let coming=section("即将推出")
        let (hotItems,dealItems,newItems,comingItems)=await (hot,deals,recent,coming)
        let groups=["热销":hotItems,"特惠":dealItems,"新品":newItems,"即将推出":comingItems]
        try Task.checkCancellation()
        guard groups.values.contains(where:{!$0.isEmpty}) else {throw Failure.invalid}
        return groups
    }

    static func englishTitle(_ id:Int,region:String,gateway:Gateway?) async throws -> String {
        if let gateway {
            let raw=try await gateway.read("store/title",["id":String(id),"region":region])
            guard raw["id"] as? Int==id,let value=raw["name"] as? String,
                  let name=StoreSearch.nonemptyQuery(value),name.count<=300 else {throw Failure.invalid}
            return name
        }
        var params=parameters(region)
        params["l"]="english";params["appids"]=String(id);params["filters"]="basic"
        let result=try await fetch("https://store.steampowered.com/api/appdetails",params)
        guard let response=result[String(id)] as? Object,response["success"] as? Bool==true,
              let data=response["data"] as? Object,data["steam_appid"] as? Int==id,
              let raw=data["name"] as? String,let name=StoreSearch.nonemptyQuery(raw),name.count<=300
        else {throw Failure.invalid}
        return name
    }

    static func details(_ id:Int,region:String = "cn",gateway:Gateway? = nil) async throws -> StoreItem {
        if let gateway {
            let result=try await gateway.read("store/details",["id":String(id),"region":region])
            guard let game=gatewayItem(result),game.id==id else {throw Failure.invalid}
            return game
        }
        var params = parameters(region)
        params["appids"] = String(id)
        let result = try await fetch("https://store.steampowered.com/api/appdetails",params)
        guard let raw = result[String(id)] as? Object,raw["success"] as? Bool == true,let data = raw["data"] as? Object,var game = item(data,includeDLC:true),game.id == id else { throw Failure.invalid }
        game.checked = .now
        return game
    }

    struct DeckReport {
        let category:Int
        let checked:Date?
        var label:String {
            switch category {
            case 1:return "不支持"
            case 2:return "可玩"
            case 3:return "已验证"
            default:return "尚未评估"
            }
        }
    }
    static func deckReport(_ raw:Object,id:Int,gateway:Bool=false) throws -> DeckReport {
        let payload:Object
        if gateway {payload=raw}
        else {
            guard raw["success"] as? Int == 1,let result=raw["results"] as? Object else {throw Failure.invalid}
            payload=result
        }
        let field=payload[gateway ? "id":"appid"]
        let actual=(field as? Int) ?? (field as? String).flatMap(Int.init)
        guard actual==id,let category=payload[gateway ? "category":"resolved_category"] as? Int,
              (0...3).contains(category) else {throw Failure.invalid}
        let checked:Date?=gateway ? (raw["checked"] as? Int).flatMap{$0>0 ? Date(timeIntervalSince1970:Double($0)):nil} : Date.now
        return DeckReport(category:category,checked:checked)
    }
    static func deck(_ id:Int,region:String,gateway:Gateway?) async throws -> DeckReport {
        if let gateway {
            let raw=try await gateway.read("store/deck",["id":String(id),"region":region])
            return try deckReport(raw,id:id,gateway:true)
        }
        var params=parameters(region);params["nAppID"]=String(id)
        let raw=try await fetch("https://store.steampowered.com/saleaction/ajaxgetdeckappcompatibilityreport",params)
        return try deckReport(raw,id:id)
    }

    static func players(_ id:Int) async throws -> Int {
        let root = try await fetch("https://api.steampowered.com/ISteamUserStats/GetNumberOfCurrentPlayers/v1/",["appid":String(id)])
        guard let result = root["response"] as? Object,result["result"] as? Int == 1,
              let count = result["player_count"] as? Int,count >= 0 else { throw Failure.invalid }
        return count
    }

    static func reviews(_ id:Int,_ language:String,_ order:Int,_ cursor:String,reviewType:Int = 0,days:Int? = nil,limit:Int = 12,gateway:Gateway? = nil) async throws -> OpinionPage {
        if let gateway {
            let result=try await gateway.read("store/reviews",["id":String(id),"language":language,"order":String(order),
                "cursor":cursor,"kind":String(reviewType),"days":String(days ?? 0)])
            return try gatewayOpinions(result)
        }
        var input:Object = ["appid":id,"languages":[language],"display_language":"schinese",
                            "filter":order,"cursor":cursor,"num_per_page":limit,"purchase_type":0,"review_type":reviewType]
        if let days {
            let now = Int(Date.now.timeIntervalSince1970)
            input["date_range_end"] = now
            input["date_range_start"] = now-days*86400
        }
        let json = String(decoding:try JSONSerialization.data(withJSONObject:input),as:UTF8.self)
        let root = try await fetch("https://api.steampowered.com/IUserReviewsService/GetAppReviews/v1/",["input_json":json])
        guard let data = root["response"] as? Object else { throw Failure.invalid }
        let summary = data["query_summary"] as? Object ?? [:]
        let rawReviews:[Object]
        if let rows=data["reviews"] as? [Object] {rawReviews=rows}
        else if data["reviews"] == nil && ((data["total_matching"] as? Int)==0 || (summary["num_reviews"] as? Int)==0) {rawReviews=[]}
        else {throw Failure.invalid}
        let entries = rawReviews.compactMap { row -> SteamOpinion? in
            guard let key = row["recommendationid"],let text = row["review"] as? String,let positive = row["voted_up"] as? Bool else { return nil }
            return SteamOpinion(id:String(describing:key),text:text,positive:positive,
                                created:row["timestamp_created"] as? Int,helpful:row["votes_up"] as? Int,
                                minutes:(row["author"] as? Object)?["playtime_at_review"] as? Int)
        }
        let total = summary["total_reviews"] as? Int
        let matching = data["total_matching"] as? Int
        // Never present all-time totals as a recent score if upstream disagrees.
        let positive = summary["total_positive"] as? Int
        let comparable = reviewType == 0 && (cursor == "*" || cursor.isEmpty) &&
            (days == nil || (matching != nil && matching == total)) &&
            (total.map { $0 >= 0 } ?? false) && (positive.map { $0 >= 0 && $0 <= (total ?? -1) } ?? false)
        let next=data["cursor"] as? String
        return OpinionPage(entries:entries,cursor:entries.isEmpty || next == cursor ? nil : next,count:comparable ? total : nil,
                           positive:comparable ? positive : nil,label:comparable ? summary["review_score_desc"] as? String : nil,checked:.now)
    }
}

/// The article renderer never receives executable store markup.
enum StoreArticle:Equatable {
    case text(String), image(URL), video(URL)

    static func critic(_ value:String?) -> URL? {
        guard let value,var parts=URLComponents(string:value),
              ["http","https"].contains(parts.scheme ?? ""),["www.metacritic.com","metacritic.com"].contains(parts.host ?? ""),
              parts.user==nil,parts.password==nil,parts.port==nil,parts.path.hasPrefix("/game/") else {return nil}
        parts.scheme="https";parts.query=nil;parts.fragment=nil
        return parts.url
    }
    static func asset(_ raw:String)->URL? {
        guard raw.count<=2000,let url=URL(string:raw),url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              let host=url.host,host.hasSuffix(".steamstatic.com") || host.hasSuffix(".steamusercontent.com") else {return nil}
        return url
    }
    init?(_ row:[String]) {
        guard row.count==2,!row[1].isEmpty else {return nil}
        if row[0]=="text" {self = .text(String(row[1].prefix(18000)));return}
        guard let url=Self.asset(row[1]) else {return nil}
        switch row[0] {
        case "image": self = .image(url)
        case "video": self = .video(url)
        default: return nil
        }
    }
    static func samples(_ rows:[[String]],id:Int) -> [StoreSearch.PublicAchievement] {
        rows.prefix(12).enumerated().compactMap { index,row in
            guard row.count==2,let name=StoreSearch.nonemptyQuery(row[0]) else {return nil}
            let icon=asset(row[1]).flatMap{$0.path.contains("/apps/\(id)/") ? $0.absoluteString:nil}
            return StoreSearch.PublicAchievement(id:index,name:String(name.prefix(300)),description:"",icon:icon,percent:nil)
        }
    }
    static func parse(_ raw:SteamStore.Object) -> [Self] {
        let about=(raw["about_the_game"] as? String).flatMap(StoreSearch.nonemptyQuery)
        let html=String((about ?? (raw["detailed_description"] as? String) ?? "").prefix(120000))
        var blocks=[Self]()
        var cursor=html.startIndex
        func paragraph(_ part:Substring) {
            let text=SteamStore.plain(String(part))
            if !text.isEmpty {blocks.append(.text(String(text.prefix(18000))))}
        }
        let pattern=#"(?i)<(img|source|video)\b[^>]*?\s(?:data-)?src\s*=\s*["']([^"']+)["'][^>]*>"#
        if let regex=try? NSRegularExpression(pattern:pattern) {
            for match in regex.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
                if blocks.count>=48 {break}
                guard let full=Range(match.range,in:html),let kind=Range(match.range(at:1),in:html),
                      let src=Range(match.range(at:2),in:html),let url=asset(SteamStore.plain(String(html[src]))) else {continue}
                paragraph(html[cursor..<full.lowerBound])
                blocks.append(html[kind].lowercased()=="img" ? .image(url):.video(url))
                cursor=full.upperBound
            }
        }
        paragraph(html[cursor...])
        for movie in (raw["movies"] as? [SteamStore.Object] ?? []).prefix(3) {
            let mp4=movie["mp4"] as? SteamStore.Object
            let sources:[Any?]=[mp4?["480"],mp4?["max"],movie["hls_h264"]]
            if let url=sources.compactMap({asset($0 as? String ?? "")}).first,!blocks.contains(.video(url)) {blocks.append(.video(url))}
        }
        return blocks
    }
}
