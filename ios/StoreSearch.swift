import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum StoreSearch {
    struct Hit: Equatable { let id:Int; let name:String; let price:String?; var image:String?=nil; var discount:Int=0; var original:String?=nil; var year:Int?=nil; var positivePercent:Int?=nil; var tags:[String]=[]
        var reviews: Int?
        var cents: Int?
        var release: String?
        var expiry: Int?
        var began: Int?
    }
    struct Page { let hits:[Hit]; let next:Int? }
    enum Issue: Error { case format, unavailable, httpStatus(Int) }

    // A search screen with an empty query is not a recommendation feed.
    static func nonemptyQuery(_ input:String)->String? {
        let value=input.trimmingCharacters(in:.whitespacesAndNewlines)
        return value.isEmpty ? nil:value
    }

    static func normalize(_ value:String) -> String {
        let folded=value.folding(options:[.caseInsensitive,.widthInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US"))
        return String(folded.lowercased().filter { $0.isLetter || $0.isNumber })
    }
    // Never match a merely similar title or collapse multiple Steam products.
    // Preserve punctuation and edition words when matching product identity;
    // normalize only case, width, whitespace and trademark marks.
    static func catalogueTitleKey(_ value:String)->String {
        let folded=value.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US"))
            .replacingOccurrences(of:"™",with:"").replacingOccurrences(of:"®",with:"")
            .replacingOccurrences(of:"’",with:"'").replacingOccurrences(of:"‘",with:"'")
            .replacingOccurrences(of:"–",with:"-").replacingOccurrences(of:"—",with:"-")
        return folded.lowercased().split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    }
    static func exactMatch(_ title:String,hits:[Hit])->Hit? {
        let normalized=catalogueTitleKey(title)
        guard !normalized.isEmpty else {return nil}
        let matches=hits.filter{catalogueTitleKey($0.name)==normalized}
        guard Set(matches.map(\.id)).count==1 else {return nil}
        return matches.first
    }
    // Steam public tag IDs, used only as search filters (not inferred genres).
    static let genreTags=["动作":19,"冒险":21,"角色扮演":122,"策略":9,"模拟":599,"休闲":597,"竞速":699,"体育":701,"独立":492,"射击":1774,"格斗":1743,"街机":1773,"解谜":1664,"生存":1662,"开放世界":1695,"恐怖":1667,"合作":1685,"多人":3859,"单人":4182,"沙盒":3810,"免费游玩":113]
    static func tag(_ names:[String])->Int? {
        for name in names {
            if let exact=genreTags[name] {return exact}
            let english=["action":"动作","adventure":"冒险","rpg":"角色扮演","strategy":"策略","simulation":"模拟","casual":"休闲","racing":"竞速","sports":"体育","indie":"独立"]
            if let key=english[name.lowercased()],let tag=genreTags[key] {return tag}
        }
        return nil
    }
    static func term(_ input:String) -> String {
        let aliases=["老头环":"ELDEN RING","艾尔登法环":"ELDEN RING","大表哥2":"Red Dead Redemption 2",
            "荒野大镖客2":"Red Dead Redemption 2","黑神话":"Black Myth","黑神话悟空":"Black Myth Wukong",
            "空洞骑士":"Hollow Knight","星露谷":"Stardew Valley","星露谷物语":"Stardew Valley",
            "gta5":"Grand Theft Auto V","cs2":"Counter-Strike 2","赛博朋克":"Cyberpunk","2077":"Cyberpunk 2077"]
        return aliases[normalize(input)] ?? input
    }
    static func score(_ name:String,query:String) -> Int {
        score(name, terms: Set([normalize(query), normalize(term(query))]))
    }
    private static func score(_ name: String, terms: Set<String>) -> Int {
        let title=normalize(name)
        var best=0
        for q in terms where !q.isEmpty {
            if title==q {return 100}
            if title.hasPrefix(q) {best=max(best,80)}
            else if title.contains(q) {best=max(best,65)}
            else if q.count>=2 && q.count<=64 {
                var rest=title[...]
                for char in q {
                    guard let index=rest.firstIndex(of:char) else {rest=title[...];break}
                    rest=rest[rest.index(after:index)...]
                }
                if rest.count < title.count {best=max(best,35)}
            }
        }
        return best
    }

    // Multiple accounts can own the same Steam product. Choose its best
    // local title match once, without inferring any other account data.
    static func localMatches(_ products: [Hit], query: String) -> [Hit] {
        guard let query = nonemptyQuery(query) else { return [] }
        let terms = Set([normalize(query), normalize(term(query))])
        var hits: [Int: (value: Hit, score: Int)] = [:]
        for product in products {
            if Task.isCancelled { return [] }
            guard (1...Int(UInt32.max)).contains(product.id) else { continue }
            let rank = String(product.id) == query ? 110 : score(product.name, terms: terms)
            guard rank > (hits[product.id]?.score ?? 0) else { continue }
            hits[product.id] = (product, rank)
        }
        return hits.values.sorted {
            $0.score == $1.score ? $0.value.id < $1.value.id : $0.score > $1.score
        }.map(\.value)
    }

    static func parse(_ html:String,start:Int,total:Int) throws -> Page {
        guard html.utf8.count<=4_000_000, start>=0, total>=0 else { throw Issue.format }
        var compiled = [String: NSRegularExpression]()
        func first(_ expression:String,_ value:String) throws -> String? {
            let regex: NSRegularExpression
            if let cached = compiled[expression] { regex = cached }
            else {
                regex = try NSRegularExpression(pattern: expression, options: [.dotMatchesLineSeparators, .caseInsensitive])
                compiled[expression] = regex
            }
            guard let m=regex.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)),
                  let range=Range(m.range(at:1),in:value) else {return nil}
            return String(value[range])
        }
        func plain(_ text:String) -> String {
            text.replacingOccurrences(of:"<[^>]*>",with:"",options:.regularExpression)
                .replacingOccurrences(of:"&amp;",with:"&").replacingOccurrences(of:"&#39;",with:"'")
                .replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&nbsp;",with:" ")
                .trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let names = Dictionary(uniqueKeysWithValues: genreTags.map { ($0.value, $0.key) })
        var rows=0, hits=[Hit]()
        for fragment in html.components(separatedBy:"</a>") where fragment.contains("search_result_row") {
            rows+=1
            guard let raw=try first(#"data-ds-appid\s*=\s*["']([0-9]+)["']"#,fragment),
                  let id=Int(raw), id>0, id<=Int(UInt32.max),
                  let title=try first(#"<span[^>]*class=["']title["'][^>]*>(.*?)</span>"#,fragment) else {continue}
            let name=plain(title)
            let quote = try first(#"<(?:div|span)[^>]*class=["'][^"']*\bdiscount_final_price\b[^"']*["'][^>]*>(.*?)</(?:div|span)>"#,fragment).map(plain)
            let legacy = try first(#"<div[^>]*class=["'][^"']*\bsearch_price\b[^"']*["'][^>]*>(.*?)</div>"#,fragment)
            let alternate = legacy.map { plain($0.replacingOccurrences(of: #"<strike\b[^>]*>.*?</strike>"#, with:"", options:.regularExpression)) }
            let price = quote.flatMap(nonemptyQuery) ?? alternate.flatMap(nonemptyQuery)
            let cents = try first(#"\bdata-price-final=["'](\d{1,10})["']"#, fragment).flatMap(Int.init)
            let expiry = try first(#"\bdata-discount-expiration=["'](\d{10})["']"#, fragment).flatMap(Int.init)
            let began = try first(#"\bdata-discount-start-date=["'](\d{10})["']"#, fragment).flatMap(Int.init)
            let original=try first(#"<div[^>]*class=["']discount_original_price["'][^>]*>(.*?)</div>"#,fragment).map(plain)
            let dataDiscount = try first(#"data-discount=["']([0-9]{1,3})["']"#, fragment)
            let badge = try first(#"class=["'][^"']*discount_pct[^"']*["'][^>]*>\s*[-−](\d{1,3})%"#, fragment)
            let percent = (dataDiscount ?? badge).flatMap(Int.init) ?? 0
            let src=try first(#"<img\b[^>]*?\b(?:data-)?src=["'](https://[^"']+)["']"#,fragment)
            var image:String?
            if let raw=src,let url=URL(string:plain(raw)),url.user==nil,url.password==nil,url.port==nil,
               url.host?.hasSuffix(".steamstatic.com")==true,url.path.contains("/apps/\(id)/") {
                image=url.absoluteString
            }
            let release=try first(#"<div[^>]*class=["'][^"']*search_released[^"']*["'][^>]*>(.*?)</div>"#,fragment)
            let year=try release.flatMap { try first(#"\b((?:19|20)\d{2})\b"#,plain($0)) }.flatMap(Int.init)
            // Other store tooltips can contain discounts or unrelated percentages.
            // Only read the actual review-summary element, otherwise leave unknown.
            let reviewElement=try first(#"(<span\b[^>]*class=["'][^"']*\bsearch_review_summary\b[^"']*["'][^>]*>)"#,fragment)
            let review=try reviewElement.flatMap{try first(#"data-tooltip-html=["'][^"']*?(\d{1,3})\s*%"#,$0)}.flatMap(Int.init)
            let count = try reviewElement.flatMap { tag -> Int? in
                let tip = try first(#"data-tooltip-html=["']([^"']+)["']"#, tag) ?? ""
                let digits = try first(#"([0-9][0-9,，.\x{00a0} ]*)\s*(?:篇|条|份|个|user reviews?|reviews?|则|名用户)"#, tip)
                return digits.flatMap { Int($0.filter(\.isNumber)) }
            }
            let tagAttribute=try first(#"data-ds-tagids\s*=\s*["'](\[[0-9,\s]+\])["']"#,fragment)
            var tags=[String]()
            if let tagAttribute,tagAttribute.utf8.count<=2048,
               let ids=try? JSONDecoder().decode([Int].self,from:Data(tagAttribute.utf8)) {
                var seen=Set<String>()
                tags=ids.compactMap{names[$0]}.filter{seen.insert($0).inserted}
            }
            if !name.isEmpty {
                hits.append(Hit(id:id,name:name,price:price,image:image,discount:min(100,percent),original:original,
                    year:year,positivePercent:review.flatMap{(0...100).contains($0) ? $0:nil},tags:tags,
                    reviews: count, cents: cents, release: release.map(plain).flatMap(nonemptyQuery), expiry: expiry, began: began))
            }
        }
        guard !hits.isEmpty || total<=start else { throw Issue.format }
        guard rows <= Int.max - start else { throw Issue.format }
        return Page(hits:hits,next:rows>0 && start+rows<total ? start+rows : nil)
    }

    static func catalogueMatch(_ title:String) async throws -> Hit? {
        let chinese=title.unicodeScalars.contains{(0x3400...0x9fff).contains(Int($0.value))}
        let language=chinese ? "schinese":"english"
        var hits=[Hit](), start=0
        for index in 0..<3 {
            try Task.checkCancellation()
            let page=try await self.page(board:"热销",query:title,region:"us",start:start,language:language)
            hits.append(contentsOf:page.hits)
            guard let next=page.next else {return exactMatch(title,hits:hits)}
            guard next>start else {throw Issue.format}
            start=next
            if index<2 {try await Task.sleep(for:.milliseconds(450))}
        }
        // We did not exhaust all returned results. Do not claim uniqueness.
        return nil
    }

    // Provider-returned product links only. Never infer a slug from a title,
    // attach account cookies, or treat a catalogue lookup as ownership.
    static func epicImage(in html:String,title:String)->String? {
        guard html.utf8.count<=4_000_000 else {return nil}
        let tags=try? NSRegularExpression(pattern:#"<meta\b[^>]*>"#,options:.caseInsensitive)
        let attributes=try? NSRegularExpression(pattern:#"\b(property|name|content)\s*=\s*(?:"([^"]*)"|'([^']*)')"#,options:.caseInsensitive)
        guard let tags,let attributes else {return nil}
        var values=[String:String]()
        for match in tags.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
            guard let range=Range(match.range,in:html) else {continue}
            let tag=String(html[range]); var fields=[String:String]()
            for attr in attributes.matches(in:tag,range:NSRange(tag.startIndex...,in:tag)) {
                guard let keyRange=Range(attr.range(at:1),in:tag),
                      let valueRange=Range(attr.range(at:2),in:tag) ?? Range(attr.range(at:3),in:tag) else {continue}
                fields[String(tag[keyRange]).lowercased()]=String(tag[valueRange])
            }
            if let key=fields["property"] ?? fields["name"], let content=fields["content"] {
                guard ["og:title","og:image"].contains(key.lowercased()) else {continue}
                let plain=content.replacingOccurrences(of:"&amp;",with:"&").replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&#39;",with:"'")
                if let previous=values[key.lowercased()],previous != plain {return nil}
                values[key.lowercased()]=plain
            }
        }
        guard let name=values["og:title"]?.components(separatedBy:" | ").first,
              catalogueTitleKey(name)==catalogueTitleKey(title),
              let raw=values["og:image"],var parts=URLComponents(string:raw),
              parts.scheme=="https",parts.user==nil,parts.password==nil,parts.port==nil,
              let host=parts.host,host.hasSuffix(".epicgames.com") || host.hasSuffix(".unrealengine.com") else {return nil}
        parts.query=nil;parts.fragment=nil
        guard let image=parts.url?.absoluteString,image.count<=2000 else {return nil}
        return image
    }

    static func epicPublicArtwork(page:URL,title:String) async throws -> String? {
        func product(_ url:URL)->String? {
            guard url.scheme=="https",url.host=="store.epicgames.com",url.user==nil,url.password==nil,url.port==nil,
                  url.query==nil,url.fragment==nil,
                  url.path.range(of:"^/(?:[a-z]{2}(?:-[A-Za-z]{2})?/)?p/[A-Za-z0-9_-]+/?$",options:.regularExpression) != nil else {return nil}
            return url.lastPathComponent
        }
        guard let slug=product(page) else {throw Issue.format}
        var request=URLRequest(url:page,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
        request.httpShouldHandleCookies=false
        let (data,response)=try await publicSession.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200,
              let final=response.url,product(final)==slug,data.count<=4_000_000,
              let html=String(data:data,encoding:.utf8) else {return nil}
        return epicImage(in:html,title:title)
    }

    private static let publicSession:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.httpMaximumConnectionsPerHost=4
        config.timeoutIntervalForResource=18
        return URLSession(configuration:config)
    }()

    // Public community catalogue only. This is not a player's schema or
    // unlock history, and cannot be used to mark achievements completed.
    struct PublicAchievement: Identifiable, Equatable {
        let id:Int
        var name:String
        var description:String
        var icon:String?
        var percent:Double?
        var apiOnly=false
        var displayName:String {
            let code=name.range(of:#"(?i)^(achievement|ach|trophy)[_-][a-z0-9_-]+$"#,options:.regularExpression) != nil
            return apiOnly || code ? "成就 \(id+1)":name
        }
        var unlocked:Bool?=nil
        var stamp:Int?=nil
        var dateText:String?=nil
        var sortTime:Int?=nil
        var chronology:Int {stamp ?? sortTime ?? 0}
        var hidden=false
        var apiName:String?=nil
    }
    static func achievementIcon(_ text:String?,appID:Int)->URL? {
        guard let text,!text.isEmpty,text.utf8.count<=2048,
              var parts=URLComponents(string:text.hasPrefix("//") ? "https:"+text:text),
              parts.scheme=="https",parts.user==nil,parts.password==nil,parts.port==nil,
              let host=parts.host,host.hasSuffix(".steamstatic.com") || host.hasSuffix(".steamusercontent.com") || host=="steamcdn-a.akamaihd.net",
              parts.path.contains("/apps/\(appID)/"),!parts.path.contains("/../"),!parts.path.hasSuffix("/") else {return nil}
        parts.query=nil;parts.fragment=nil
        return parts.url
    }
    static func hiddenAchievementName(_ value:String)->Bool {
        ["hidden achievement","隐藏成就","隱藏成就"].contains(value.lowercased())
    }
    // Steam often supplies a localized display time without a numeric
    // timestamp. Keep its text and use this key only for ordering such rows.
    static func unlockSortKey(_ text:String,now:Date = .now)->Int? {
        let regex=#"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月\s*(\d{1,2})\s*日[^\d]{0,16}(\d{1,2}):(\d{2})"#
        guard let parser=try? NSRegularExpression(pattern:regex),
              let match=parser.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else {return nil}
        func n(_ i:Int)->Int? {Range(match.range(at:i),in:text).flatMap{Int(text[$0])}}
        guard let month=n(2),let day=n(3),var hour=n(4),let minute=n(5) else {return nil}
        if text.contains("下午"),hour<12 {hour+=12}
        if text.contains("上午"),hour==12 {hour=0}
        let calendar=Calendar(identifier:.gregorian)
        let parts=DateComponents(year:n(1) ?? calendar.component(.year,from:now),month:month,day:day,hour:hour,minute:minute)
        guard parts.isValidDate(in:calendar),var date=calendar.date(from:parts) else {return nil}
        if n(1)==nil,date>now.addingTimeInterval(86400) {date=calendar.date(byAdding:.year,value:-1,to:date) ?? date}
        return Int(date.timeIntervalSince1970)
    }
    static func parseAchievements(_ html:String,appID:Int,personal:Bool=false) throws -> [PublicAchievement] {
        guard appID>0,appID<=Int(UInt32.max),html.utf8.count<=4_000_000 else {throw Issue.format}
        let flags:NSRegularExpression.Options=[.caseInsensitive,.dotMatchesLineSeparators]
        func pattern(_ text:String)throws->NSRegularExpression {try NSRegularExpression(pattern:text,options:flags)}
        let rows=try pattern(#"<div\b[^>]*\bclass\s*=\s*["'][^"']*\b(?:achieveRow|achievement_row)\b[^"']*["'][^>]*>"#)
        let marks=rows.matches(in:html,range:NSRange(html.startIndex...,in:html))
        guard !marks.isEmpty,marks.count<=5000 else {throw Issue.format}
        let title=try pattern(#"<h3\b[^>]*>(.*?)</h3>"#)
        let details=try pattern(#"<h5\b[^>]*>(.*?)</h5>"#)
        let image=try pattern(#"(?:\b(?:data-src|data-original|data-lazy-src|src)\s*=\s*["']|url\(\s*["']?)((?:https:)?//[^"'\s)]+)"#)
        let rate=try pattern(#"\bachievePercent\b[^>]*>(?:\s|<[^>]+>)*(\d{1,3}(?:[.,]\d+)?)\s*%"#)
        let time=try pattern(#"\bachieveUnlockTime\b[^>]*>(.*?)</(?:div|span)>"#)
        let stamp=try pattern(#"\bdata-(?:unlock-time|unlocktime)\s*=\s*["']([0-9]{1,11})["']"#)
        let status=try pattern(#"\bdata-(?:achieved|unlocked)\s*=\s*["'](true|false|1|0)["']"#)
        let classes=try pattern(#"\bclass\s*=\s*["']([^"']*)["']"#)
        let dated=try pattern(#"(\d{1,2}:\d{2})"#)
        let key=try pattern(#"\bdata-(?:apiname|api-name)=["']([^"']+)["']"#)
        func first(_ regex:NSRegularExpression,in input:String)->String? {
            guard let match=regex.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
                  let range=Range(match.range(at:1),in:input) else {return nil}
            return String(input[range])
        }
        func plain(_ raw:String)->String {
            raw.replacingOccurrences(of:"<[^>]*>",with:"",options:.regularExpression)
                .replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&#39;",with:"'")
                .replacingOccurrences(of:"&lt;",with:"<").replacingOccurrences(of:"&gt;",with:">")
                .replacingOccurrences(of:"&nbsp;",with:" ").replacingOccurrences(of:"&amp;",with:"&")
                .trimmingCharacters(in:.whitespacesAndNewlines)
        }
        var result=[PublicAchievement]()
        let source=html as NSString
        for (index,mark) in marks.enumerated() {
            let start=mark.range.location
            let end=index+1<marks.count ? marks[index+1].range.location:source.length
            let row=source.substring(with:NSRange(location:start,length:min(end-start,32000)))
            guard let rawName=first(title,in:row) else {continue}
            let name=plain(rawName)
            guard !name.isEmpty,name.count<=300 else {continue}
            let description=String(plain(first(details,in:row) ?? "").prefix(2000))
            var icon:String?
            for match in image.matches(in:row,range:NSRange(row.startIndex...,in:row)) {
                guard let range=Range(match.range(at:1),in:row),
                      let url=achievementIcon(plain(String(row[range])),appID:appID) else {continue}
                icon=url.absoluteString;break
            }
            let percent=first(rate,in:row).flatMap{Double($0.replacingOccurrences(of:",",with:"."))}
                .flatMap{(0...100).contains($0) ? $0:nil}
            var item=PublicAchievement(id:index,name:name,description:description,icon:icon,percent:percent)
            let tag=source.substring(with:mark.range).lowercased()
            item.hidden=tag.range(of:#"\bhidden\b"#,options:.regularExpression) != nil ||
                hiddenAchievementName(name)
            if personal {
                let stampValue=first(stamp,in:row).flatMap(Int.init)
                let text=plain(first(time,in:row) ?? "")
                let words=Set((first(classes,in:tag) ?? "").split(whereSeparator:\.isWhitespace).map(String.init))
                let explicit=first(status,in:tag)
                let negative=explicit=="0" || explicit=="false" || !words.isDisjoint(with:["locked","unachieved"]) ||
                    text.contains("未解锁") || text.lowercased().contains("not unlocked")
                let confirmed = !text.isEmpty && (first(dated,in:text) != nil || text.lowercased().hasPrefix("unlocked ") ||
                    text.contains("已解锁") || text.contains("解锁于") || text.contains("解锁日期") || text.hasSuffix("解锁"))
                if negative {item.unlocked=false}
                else {
                    if let value=stampValue,value>0,value<=Int(Date.now.timeIntervalSince1970)+300 {item.stamp=value}
                    if confirmed {item.dateText=String(text.prefix(90));item.sortTime=unlockSortKey(text)}
                    if confirmed || item.stamp != nil || explicit=="true" || explicit=="1" || !words.isDisjoint(with:["unlocked","achieved"]) {
                        item.unlocked=true
                    }
                }
            }
            item.apiName=first(key,in:tag)?.trimmingCharacters(in:.whitespacesAndNewlines)
            result.append(item)
        }
        guard !result.isEmpty else {throw Issue.format}
        return result
    }

    // An API id alone carries no display name, icon or personal status.
    // Only join unambiguous names or API keys. Never join rows by percentage.
    static func enriched(_ items:[PublicAchievement],from supplements:[PublicAchievement])->[PublicAchievement] {
        func key(_ value:String)->String {value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}
        let names=Dictionary(grouping:supplements,by:{key($0.name)})
        let codes=Dictionary(grouping:supplements.filter{!($0.apiName ?? "").isEmpty || $0.apiOnly},
                             by:{key($0.apiName ?? $0.name)})
        return items.map { item in
            var row=item
            let matches=item.apiName.flatMap{codes[key($0)]} ?? (item.apiOnly ? codes[key(item.name)]:nil) ?? names[key(item.name)]
            guard let matches,matches.count==1,let extra=matches.first else {return item}
            if row.apiOnly && !extra.apiOnly {row.apiName=row.name;row.name=extra.name;row.apiOnly=false}
            if row.description.isEmpty {row.description=extra.description}
            row.percent=row.percent ?? extra.percent
            row.icon=row.icon ?? extra.icon
            row.hidden=row.hidden || extra.hidden
            return row
        }
    }

    // Steam sometimes redirects a numeric stats path to an app slug.
    // Accept only a matching owner and an app-specific icon in that case.
    static func statisticsPath(_ url:URL,appID:Int,owner:String?=nil,html:String)->Bool {
        guard url.scheme=="https",url.host=="steamcommunity.com",url.port==nil,
              url.user==nil,url.password==nil else {return false}
        let path=url.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        let prefix=owner.map{$0+"/stats/"} ?? "stats/"
        let suffix=owner==nil || path.hasSuffix("/achievements") ? "/achievements":""
        if path==prefix+String(appID)+suffix {return true}
        guard path.hasPrefix(prefix),path.hasSuffix(suffix) || suffix.isEmpty else {return false}
        let slug=String(path.dropFirst(prefix.count).dropLast(suffix.count))
        guard slug.range(of:"^[a-zA-Z_][a-zA-Z0-9_-]{0,127}$",options:.regularExpression) != nil else {return false}
        return html.contains("/public/images/apps/\(appID)/") || html.contains("/community_assets/images/apps/\(appID)/")
    }
    static func publicProductData(_ url:URL,limit:Int) async ->Data? {
        guard url.scheme=="https",["api.steampowered.com","store.steampowered.com"].contains(url.host ?? ""),
              let (raw,response)=try? await publicSession.data(for:URLRequest(url:url,timeoutInterval:3)),
              (response as? HTTPURLResponse)?.statusCode==200,response.url==url,raw.count<=limit else {return nil}
        return raw
    }
    static func playerAchievements(_ appID:Int,owner:String,earned:Int?,total:Int?) async throws->[PublicAchievement] {
        guard appID>0,appID<=Int(UInt32.max),
              owner.range(of:"^(profiles/[0-9]{17}|id/[A-Za-z0-9_-]{1,64})$",options:.regularExpression) != nil,
              let url=URL(string:"https://steamcommunity.com/\(owner)/stats/\(appID)/achievements/?l=schinese") else {throw Issue.format}
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:8)
        request.httpShouldHandleCookies=false
        let (body,response)=try await publicSession.data(for:request)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,let final=http.url,
              body.count<=4_000_000,let html=String(data:body,encoding:.utf8),
              statisticsPath(final,appID:appID,owner:owner,html:html) else {throw Issue.unavailable}
        let rows=try parseAchievements(html,appID:appID,personal:true)
        return verifiedProgress(rows,earned:earned,total:total)
    }

    static func verifiedProgress(_ rows:[PublicAchievement],earned:Int?,total:Int?)->[PublicAchievement] {
        // Inferring the remaining locks requires an exact, complete personal count.
        let count=rows.filter{$0.unlocked==true}.count
        guard total==rows.count,let earned,!rows.isEmpty else {return rows}
        if earned==rows.count,!rows.contains(where:{$0.unlocked==false}) {
            return rows.map {row in var entry=row;entry.unlocked=true;return entry}
        }
        guard earned==count else {return rows}
        return rows.map { row in
            var entry=row
            if entry.unlocked==nil {entry.unlocked=false}
            return entry
        }
    }
    static func cataloguePath(_ url:URL,appID:Int) -> Bool {
        guard url.scheme=="https",url.host=="steamcommunity.com",
              url.user==nil,url.password==nil,url.port==nil else {return false}
        let path=url.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        return path=="stats/\(appID)/achievements" || path=="achievements/\(appID)"
    }

    static func globalRates(_ data:Data) throws -> [PublicAchievement] {
        struct Envelope:Decodable {
            struct Results:Decodable {
                struct Item:Decodable {
                    let name:String
                    let percent:Double
                    enum CodingKeys:String,CodingKey {case name,percent}
                    init(from decoder:Decoder) throws {
                        let box=try decoder.container(keyedBy:CodingKeys.self)
                        name=try box.decode(String.self,forKey:.name)
                        percent=(try? box.decode(Double.self,forKey:.percent))
                            ?? (try? box.decode(String.self,forKey:.percent)).flatMap(Double.init) ?? -1
                    }
                }
                let achievements:[Item]
            }
            let achievementpercentages:Results
        }
        guard data.count<=4_000_000 else {throw Issue.format}
        let values=try JSONDecoder().decode(Envelope.self,from:data).achievementpercentages.achievements
        guard values.count<=5000 else {throw Issue.format}
        var seen=Set<String>()
        let rows=values.enumerated().compactMap { index,item -> PublicAchievement? in
            let name=item.name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty,name.count<=300,(0...100).contains(item.percent),seen.insert(name).inserted else {return nil}
            return PublicAchievement(id:index,name:name,description:"",icon:nil,percent:item.percent,apiOnly:true)
        }
        guard !rows.isEmpty else {throw Issue.unavailable}
        return rows
    }

    // The public schema carries display names and icon filenames. It never
    // supplies a player's unlock state, even when the global percentage is 100.
    static func gameAchievements(_ data:Data,appID:Int) throws ->[PublicAchievement] {
        guard appID>0,data.count<=4_000_000,
              let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let result=root["response"] as? [String:Any],
              let items=result["achievements"] as? [[String:Any]],
              (1...5000).contains(items.count) else {throw Issue.format}
        var seen=Set<String>()
        var rows=[PublicAchievement]()
        for (i,a) in items.enumerated() {
            guard let code=a["internal_name"] as? String,!code.isEmpty,code.count<=512,
                  seen.insert(code.lowercased()).inserted else {throw Issue.format}
            let label=(a["localized_name"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            var icon:URL?
            for key in ["icon","icon_normal","icon_url","icon_gray","icongray"] {
                guard let raw=a[key] as? String,!raw.isEmpty else {continue}
                let path=raw.range(of:#"^[A-Za-z0-9_-]{1,128}\.(jpg|png|webp|jpeg)$"#,options:.regularExpression) != nil
                    ? "https://shared.fastly.steamstatic.com/community_assets/images/apps/\(appID)/"+raw:raw
                if let candidate=achievementIcon(path,appID:appID) {icon=candidate;break}
            }
            let number=a["player_percent_unlocked"].flatMap{Double(String(describing:$0))}
            let rate=number.flatMap{(0...100).contains($0) ? $0:nil}
            var item=PublicAchievement(id:i,name:label.isEmpty ? "成就 \(i+1)":String(label.prefix(300)),
                description:String((a["localized_desc"] as? String ?? "").prefix(2000)),
                icon:icon?.absoluteString,percent:rate)
            item.hidden=(a["hidden"] as? Bool)==true || hiddenAchievementName(label)
            item.apiName=code
            rows.append(item)
        }
        guard rows.contains(where:{$0.icon != nil}) else {throw Issue.format}
        return rows
    }

    private actor PublicBadges {
        private var entries=[Int:(Date,[PublicAchievement])]()
        func read(_ app:Int)->[PublicAchievement]? {
            guard let entry=entries[app],Date().timeIntervalSince(entry.0)<3600 else {return nil}
            return entry.1
        }
        func put(_ app:Int,_ rows:[PublicAchievement]) {
            guard rows.count<=500,rows.contains(where:{$0.icon != nil}) else {return}
            if entries.count>=24,let key=entries.min(by:{$0.value.0<$1.value.0})?.key {entries[key]=nil}
            entries[app]=(Date(),rows)
        }
    }
    private static let badges=PublicBadges()
    static func publicAchievements(_ appID:Int,refresh:Bool=false) async throws -> [PublicAchievement] {
        let saved=await badges.read(appID)
        if !refresh,let saved {return saved}
        let rows:[PublicAchievement]
        do {rows=try await fetchPublicBadges(appID)}
        catch {try Task.checkCancellation();if let saved {return saved};throw error}
        try Task.checkCancellation()
        let best=rows.allSatisfy(\.apiOnly) ? (saved ?? rows):rows
        await badges.put(appID,best)
        return best
    }
    private static func fetchPublicBadges(_ appID:Int) async throws -> [PublicAchievement] {
        guard appID>0,appID<=Int(UInt32.max) else {throw Issue.format}
        let sources=[
            "https://api.steampowered.com/IPlayerService/GetGameAchievements/v1/?appid=\(appID)&language=schinese",
            "https://steamcommunity.com/stats/\(appID)/achievements/?l=schinese",
            "https://steamcommunity.com/stats/\(appID)/achievements/?l=english",
            "https://steamcommunity.com/achievements/\(appID)/?l=english",
            "https://api.steampowered.com/ISteamUserStats/GetGlobalAchievementPercentagesForApp/v2/?gameid=\(appID)"
        ]
        for source in sources {
            try Task.checkCancellation()
            guard let url=URL(string:source) else {continue}
            var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:6)
            request.httpShouldHandleCookies=false
            do {
                let (data,response)=try await publicSession.data(for:request)
                guard let http=response as? HTTPURLResponse,http.statusCode==200,
                      let final=http.url,data.count<=4_000_000 else {continue}
                if url.host=="api.steampowered.com",final==url {
                    if url.path.contains("/GetGameAchievements/") {return try gameAchievements(data,appID:appID)}
                    return try globalRates(data)
                }
                guard let html=String(data:data,encoding:.utf8),
                      cataloguePath(final,appID:appID) || statisticsPath(final,appID:appID,html:html) else {continue}
                return try parseAchievements(html,appID:appID)
            } catch {try Task.checkCancellation()}
        }
        throw Issue.unavailable
    }

    struct Collectible:Identifiable,Equatable {
        let id:String
        let name:String
        let icon:URL
        let points:Int?
        var earned:Bool?=nil
    }
    static func collectibleIcon(_ source:String,appID:Int)->URL? {
        let base="https://shared.fastly.steamstatic.com/community_assets/images/items/\(appID)/"
        if source.range(of:#"^[A-Za-z0-9_-]{1,128}\.(png|gif|jpg|webp|jpeg)$"#,options:.regularExpression) != nil {
            return URL(string:base+source)
        }
        guard let url=URL(string:source.hasPrefix("//") ? "https:"+source:source),url.scheme=="https",url.port==nil,url.user==nil,url.password==nil,
              let host=url.host,host.hasSuffix(".steamstatic.com") || host.hasSuffix(".steamusercontent.com") || host=="steamcdn-a.akamaihd.net",
              url.path.contains("/images/items/\(appID)/"),
              !url.path.contains(".."),["png","jpg","gif","webp","jpeg"].contains(url.pathExtension.lowercased()) else {return nil}
        return URL(string:"https://"+host+url.path)
    }

    // Either the badge itself or its wrapper can carry the class. Do not
    // interpret trading card artwork, next-level previews or foil ads as earned.
    static func gameBadges(_ html:String,appID:Int)throws->[Collectible] {
        guard appID>0,html.utf8.count<=3_000_000 else {throw Issue.format}
        let tags=try NSRegularExpression(pattern:#"(?is)<(?:img|div|span)\b[^>]{0,1800}\bclass\s*=\s*["'][^"']*\b(?:badge_icon|badge_icon_small|badge_icon_inner|badge_gamecard_pagebadge_icon)\b[^"']*["'][^>]{0,1800}>"#)
        let image=try NSRegularExpression(pattern:#"(?is)<img\b[^>]{0,1600}>"#)
        let src=try NSRegularExpression(pattern:#"(?i)\b(?:data-src|src)\s*=\s*["']([^"' ]+)["']"#)
        let earned=try NSRegularExpression(pattern:#"(?i)\bdata-earned=["'](?:1|true)["']"#)
        let body=html as NSString
        var result=[String:Collectible](),order=[String]()
        for match in tags.matches(in:html,range:NSRange(location:0,length:body.length)).prefix(300) {
            let start=match.range.location
            let range=NSRange(location:start,length:min(2200,body.length-start))
            guard let img=image.firstMatch(in:html,range:range),img.range.location<=NSMaxRange(match.range)+320,
                  let attr=src.firstMatch(in:html,range:img.range),
                  let icon=collectibleIcon(body.substring(with:attr.range(at:1)),appID:appID) else {continue}
            let combined=NSRange(location:start,length:NSMaxRange(img.range)-start)
            let done=earned.firstMatch(in:html,range:combined) != nil
            let id=icon.lastPathComponent
            if result[id]==nil {order.append(id)}
            if result[id]?.earned != true {
                result[id]=Collectible(id:id,name:"游戏徽章",icon:icon,points:nil,earned:done ? true:nil)
            }
        }
        return order.compactMap{result[$0]}
    }
    static func badgeProgress(_ definitions:[Collectible],observed:[Collectible])->[Collectible] {
        let earned=Set(observed.filter{$0.earned==true}.map(\.id))
        let ids=Set(definitions.map(\.id))
        return definitions.map {item in
            var copy=item
            if earned.contains(copy.id) {copy.earned=true}
            return copy
        }+observed.filter{!ids.contains($0.id)}
    }
    static func collectibles(_ data:Data,appID:Int,badges:Bool) throws ->[Collectible] {
        guard data.count<=6_000_000,appID>0,
              let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let response=root["response"] as? [String:Any],
              let records=response[badges ? "item_definitions":"definitions"] as? [[String:Any]],
              records.count<=2000 else {throw Issue.format}
        var output=[Collectible](),seen=Set<String>()
        for record in records {
            let item=record["community_item_data"] as? [String:Any] ?? record
            guard let id=record["appid"] ?? item["appid"],String(describing:id)==String(appID),
                  item["appid"].map({String(describing:$0)==String(appID)}) ?? true else {continue}
            let title=(item["item_title"] as? String).flatMap(nonemptyQuery) ?? (item["item_name"] as? String).flatMap(nonemptyQuery)
            if badges {
                guard let kind=record["item_class"] ?? item["item_class"],String(describing:kind)=="1" else {continue}
                var values=item["item_key_values"] as? [String:Any]
                if let json=item["item_key_values"] as? String {
                    values=(try? JSONSerialization.jsonObject(with:Data(json.utf8))) as? [String:Any]
                }
                func byLevel(_ input:Any?)->[String:String] {
                    if let keyed=input as? [String:String] {return keyed}
                    if let array=input as? [Any] {
                        var keyed=[String:String]()
                        for (i,value) in array.enumerated() {
                            if let text=value as? String {keyed[String(i)]=text}
                        }
                        return keyed
                    }
                    return [:]
                }
                let badge=values?["badge_data"] as? [String:Any] ?? values ?? item
                let images=byLevel(badge["level_images"])
                let names=byLevel(badge["level_names"])
                for level in images.keys.sorted(by:{ $0.localizedStandardCompare($1) == .orderedAscending }) {
                    guard let raw=images[level],let url=collectibleIcon(raw,appID:appID),
                          seen.insert(url.lastPathComponent).inserted else {continue}
                    let label=names[level].flatMap(nonemptyQuery) ?? "等级 "+level
                    output.append(Collectible(id:url.lastPathComponent,name:String(label.prefix(100)),icon:url,points:nil))
                }
            }
            let images=["item_image_large","item_image_small","item_image","item_image_composed","item_image_small_composed","item_image_large_composed"]
            guard let url=images.compactMap({item[$0] as? String}).compactMap({collectibleIcon($0,appID:appID)}).first,
                  seen.insert(url.lastPathComponent).inserted else {continue}
            let cost=record["point_cost"].flatMap{Int(String(describing:$0))}
            output.append(Collectible(id:url.lastPathComponent,name:String((title ?? (badges ? "游戏徽章":"点数物品")).prefix(100)),icon:url,points:cost))
        }
        return output
    }
    static func shop(_ appID:Int,badges:Bool,owner:String?) async throws ->[Collectible] {
        guard appID>0,appID<=Int(UInt32.max) else {throw Issue.format}
        let endpoint=badges ? "IQuestService/GetCommunityItemDefinitions":"ILoyaltyRewardsService/QueryRewardItems"
        var parts=URLComponents(string:"https://api.steampowered.com/\(endpoint)/v1/")!
        var output=[Collectible](),seen=Set<String>(),cursor=""
        for _ in 0..<12 {
            try Task.checkCancellation()
            var input:[String:Any]=["appids":[appID],"language":"schinese","count":100]
            if !cursor.isEmpty {input["cursor"]=cursor}
            let json=String(decoding:try JSONSerialization.data(withJSONObject:input),as:UTF8.self)
            parts.queryItems=badges ? [URLQueryItem(name:"appid",value:String(appID)),URLQueryItem(name:"language",value:"schinese"),
                URLQueryItem(name:"keyvalues_as_json",value:"true")]:[URLQueryItem(name:"input_json",value:json)]
            guard let url=parts.url,let (data,response)=try? await publicSession.data(for:URLRequest(url:url,timeoutInterval:7)),
                  (response as? HTTPURLResponse)?.statusCode==200,response.url==url,
                  let page=try? collectibles(data,appID:appID,badges:badges) else {break}
            output.append(contentsOf:page.filter{seen.insert($0.id).inserted})
            guard !badges,let obj=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  let result=obj["response"] as? [String:Any],let next=result["next_cursor"] as? String,
                  !next.isEmpty,next.count<2048,next != cursor else {break}
            cursor=next
        }
        try Task.checkCancellation()
        if badges,output.isEmpty {
            let payload:[String:Any]=["appid":appID,"language":"schinese","keyvalues_as_json":true]
            let raw=try JSONSerialization.data(withJSONObject:payload)
            parts.queryItems=[URLQueryItem(name:"input_json",value:String(decoding:raw,as:UTF8.self))]
            if let url=parts.url,let (data,response)=try? await publicSession.data(for:URLRequest(url:url,timeoutInterval:6)),
               response.url==url,(response as? HTTPURLResponse)?.statusCode==200 {
                output=(try? collectibles(data,appID:appID,badges:true)) ?? []
            }
        }
        try Task.checkCancellation()
        if badges,output.isEmpty,let owner,
           owner.range(of:"^(profiles/[0-9]{17}|id/[A-Za-z0-9_-]{1,64})$",options:.regularExpression) != nil,
           let url=URL(string:"https://steamcommunity.com/\(owner)/gamecards/\(appID)/?l=schinese") {
            let (data,response)=try await publicSession.data(for:URLRequest(url:url,timeoutInterval:7))
            guard response.url==url,data.count<3_000_000,let html=String(data:data,encoding:.utf8) else {throw Issue.format}
            output=try gameBadges(html,appID:appID)
        }
        return output
    }

    // Only share public first pages. No search terms, library IDs or server credentials.
    private actor BoardCache {
        private var pages = [String:(Date,Page)]()
        private var pending = [String:Task<Page,Error>]()
        func first(_ url: URL, refresh: Bool) async throws -> Page {
            let key = url.absoluteString
            if let task = pending[key] { return try await task.value }
            if !refresh, let cached = pages[key], cached.0 > Date() { return cached.1 }
            let task = Task { try await StoreSearch.fetchPage(url, start: 0) }
            pending[key] = task
            defer { pending[key] = nil }
            let page = try await task.value
            if pages.count >= 16, let oldest = pages.min(by: { $0.value.0 < $1.value.0 }) { pages[oldest.key] = nil }
            if !page.hits.isEmpty { pages[key] = (Date().addingTimeInterval(120), page) }
            else { pages[key] = nil }
            return page
        }
    }
    private static let boardCache = BoardCache()

    enum Facet:Hashable {
        case developer(String), publisher(String), genre(String), language, multiplayer, online
        var title:String {
            switch self {
            case .developer(let value),.publisher(let value),.genre(let value):return value
            case .language:return "支持中文"
            case .multiplayer:return "多人游戏"
            case .online:return "联网游戏"
            }
        }
        var parameters:[String:String] {
            switch self {
            case .developer(let name):return ["developer":name]
            case .publisher(let name):return ["publisher":name]
            case .genre(let genre):
                return StoreSearch.tag([genre]).map{["tags":String($0)]} ?? ["term":genre]
            case .language:return ["supportedlang":"schinese,tchinese"]
            case .multiplayer:return ["category2":"1"]
            case .online:return ["category3":"36,38,20"]
            }
        }
    }
    static func page(board:String,query:String,region:String,start:Int,tag:Int?=nil,language:String="schinese",chinese:Bool=false,freeOnly:Bool=false,refresh:Bool=false,facet:Facet?=nil) async throws -> Page {
        var parts=URLComponents(string:"https://store.steampowered.com/search/results/")!
        var params=["cc":region,"l":language,"start":String(start),"count":"25","infinite":"1","category1":"998","query":""]
        if let tag {params["tags"]=String(tag)}
        if chinese { params["supportedlang"] = "schinese" }
        if freeOnly { params["maxprice"] = "free" }
        if let facet {params.merge(facet.parameters){_,new in new}}
        else if !query.isEmpty {params["term"]=term(query)}
        else {
            params["filter"]=["热销":"topsellers","特惠":"specials","新品":"popularnew","即将推出":"comingsoon",
                              "最受期待":"popularcomingsoon","近期热门":"popularnew"][board]
            if board == "最高评分" { params["sort_by"] = "Reviews_DESC" }
            if board == "最新发布" { params["sort_by"] = "Released_DESC" }
            if board=="特惠" {params["specials"]="1"}
        }
        parts.queryItems=params.keys.sorted().map { URLQueryItem(name:$0, value:params[$0]) }
        parts.percentEncodedQuery=parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=parts.url else { throw Issue.format }
        try Task.checkCancellation()
        if query.isEmpty && start == 0 { return try await boardCache.first(url, refresh: refresh) }
        return try await fetchPage(url, start: start)
    }

    private static func fetchPage(_ url: URL, start: Int) async throws -> Page {
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
        request.httpShouldHandleCookies=false
        let (data,response)=try await publicSession.data(for:request)
        guard let http=response as? HTTPURLResponse, let final=http.url,
              final.scheme=="https",final.host==url.host,final.user==nil,final.password==nil,
              final.port==nil,final.path==url.path else {throw Issue.unavailable}
        guard http.statusCode==200 else {throw Issue.httpStatus(http.statusCode)}
        guard data.count<=5_000_000,
              let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let html=obj["results_html"] as? String,
              let total=(obj["total_count"] as? Int) ?? (obj["total_count"] as? String).flatMap(Int.init) else {throw Issue.format}
        return try parse(html,start:start,total:total)
    }
}


// Compare public base-game listings only. Never transmit a local title, a
// library identifier or a player's account to a second shop.
extension StoreSearch {
    struct Offer:Equatable {
        let label:String
        let currency:String
        let product:String
    }
    static func offer(_ data:Data,title:String,epic:Bool) throws -> Offer {
        typealias Object=[String:Any]
        guard !data.isEmpty,data.count<3_000_000,
              let json=try JSONSerialization.jsonObject(with:data) as? Object else {throw Issue.format}
        let results:[Object]
        if epic {
            guard json["errors"]==nil,let body=json["data"] as? Object,let catalog=body["Catalog"] as? Object,
                  let store=catalog["searchStore"] as? Object,let list=store["elements"] as? [Object] else {throw Issue.format}
            results=list
        } else {
            guard let list=json["products"] as? [Object] else {throw Issue.format}
            results=list
        }
        let key=catalogueTitleKey(title)
        let matches=results.filter { item in
            guard let name=item["title"] as? String,!key.isEmpty,catalogueTitleKey(name)==key else {return false}
            let kind=(item[epic ? "offerType":"productType"] as? String ?? "").lowercased()
            return ["game","base_game","basegame"].contains(kind)
        }
        guard matches.count==1,let match=matches.first,let id=match["id"],let price=match["price"] as? Object else {throw Issue.unavailable}
        let product=String(describing:id)
        guard product.range(of:#"^[0-9a-zA-Z_-]{1,128}$"#,options:.regularExpression) != nil else {throw Issue.format}
        let amount:Decimal,code:String
        if epic {
            guard let total=price["totalPrice"] as? Object,let n=total["discountPrice"] as? Int,n>=0,
                  let currency=total["currencyCode"] as? String,let info=total["currencyInfo"] as? Object,
                  let decimals=info["decimals"] as? Int,(0...4).contains(decimals) else {throw Issue.format}
            code=currency
            amount=Decimal(n)/pow(Decimal(10),decimals)
        } else {
            guard let final=price["finalMoney"] as? Object,let currency=final["currency"] as? String,
                  let raw=final["amount"] as? String,raw.range(of:#"^\d{1,9}(\.\d{1,6})?$"#,options:.regularExpression) != nil,
                  let value=Decimal(string:raw,locale:Locale(identifier:"en_US_POSIX")) else {throw Issue.format}
            code=currency;amount=value
        }
        guard code.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil else {throw Issue.format}
        return Offer(label:amount.formatted(.currency(code:code)),currency:code,product:product)
    }
    static func compare(_ title:String,region:String,epic:Bool) async throws->Offer {
        let country=region.uppercased()
        guard !title.isEmpty,title.count<=200,country.range(of:"^[A-Z]{2}$",options:.regularExpression) != nil else {throw Issue.format}
        let path=epic ? "https://store.epicgames.com/graphql":"https://catalog.gog.com/v1/catalog"
        var parts=URLComponents(string:path)!
        if epic {
            let query="""
            query OneLogOffers($title:String!, $country:String!) {
              Catalog { searchStore(keywords:$title, country:$country, allowCountries:$country,
                  locale:"en-US", start:0, count:20, category:"games/edition/base") {
                elements { id title offerType price(country:$country) {
                  totalPrice { discountPrice currencyCode currencyInfo { decimals } }
                } }
              } }
            }
            """
            let variables=try JSONSerialization.data(withJSONObject:["title":title,"country":country])
            parts.queryItems=[URLQueryItem(name:"query",value:query),URLQueryItem(name:"variables",value:String(decoding:variables,as:UTF8.self))]
        } else {
            let currency=["CN":"CNY","JP":"JPY","GB":"GBP","CA":"CAD","AU":"AUD","DE":"EUR","FR":"EUR","PL":"PLN"][country] ?? "USD"
            let fields=["query":"like:"+title,"countryCode":country,"currencyCode":currency,"locale":"en-US","limit":"24","page":"1","productType":"in:game"]
            parts.queryItems=fields.map {URLQueryItem(name:$0.key,value:$0.value)}
        }
        parts.percentEncodedQuery=parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=parts.url else {throw Issue.format}
        var request=URLRequest(url:url,timeoutInterval:8)
        request.httpShouldHandleCookies=false
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (bytes,response)=try await publicSession.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200,response.url==url else {throw Issue.unavailable}
        return try offer(bytes,title:title,epic:epic)
    }
    static func lowMark(amount:Int?,low:Int?,samples:[Int])->String? {
        guard let amount,amount>=0 else {return nil}
        let previous=samples.min()
        guard let floor=[low,previous].compactMap({$0}).min() else {return nil}
        if amount<floor || (amount==floor && previous.map({$0>amount})==true) {return "追踪新低"}
        if amount==floor,previous==amount {return "持平最低"}
        return nil
    }
}
