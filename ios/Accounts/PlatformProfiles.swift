import SwiftUI
import WebKit

extension LibrarySite {
    var address: String {
        switch self {
        case .steam: return "https://steamcommunity.com/my/games/?tab=all"
        case .epic: return "https://www.epicgames.com/account/transactions/purchases"
        case .gog: return "https://www.gog.com/account"
        case .nintendo: return "https://accounts.nintendo.com/"
        case .xbox: return "https://www.xbox.com/play/user/"
        case .psn: return "https://psnprofiles.com/"
        }
    }
    var hint: String {
        switch self {
        case .steam: return "独立登录 · 可见游戏与累计时长"
        case .epic: return "购买与领取记录 · 可排除 DLC"
        case .gog: return "公开游戏与时长 · 或登录读取购买库"
        case .nintendo: return "Nintendo 网页 · 购买记录与游玩时间"
        case .xbox: return "玩家代号 · 游戏与成就"
        case .psn: return "PlayStation 在线 ID · 游戏与奖杯"
        }
    }
    var symbol:String {
        switch self {
        case .psn: return "playstation.logo"
        case .xbox: return "xbox.logo"
        case .nintendo: return "gamecontroller.fill"
        default: return "person.crop.circle.fill"
        }
    }
    func accepts(_ url: URL?) -> Bool {
        guard let url, url.scheme=="https", let host=url.host,url.user==nil,url.password==nil,url.port==nil || url.port==443 else {return false}
        let path=url.path.replacingOccurrences(of:"^/[a-z]{2}(-[A-Za-z]{2})?/",with:"/",options:.regularExpression)
        switch self {
        case .steam:
            return host=="steamcommunity.com" && url.path.range(of:"^/(profiles|id)/[A-Za-z0-9_-]+/games/?$",options:.regularExpression) != nil
        case .epic:
            return ["accounts.epicgames.com","www.epicgames.com"].contains(host) && (path=="/account" || path.hasPrefix("/account/"))
        case .gog:
            return ["www.gog.com","gog.com"].contains(host) && path.range(of:"^/account(?:/games)?/?$",options:.regularExpression) != nil
        case .nintendo: return ["accounts.nintendo.com","ec.nintendo.com"].contains(host)
        case .psn: return host=="psnprofiles.com" && url.pathComponents.count==2
        case .xbox: return host=="www.xbox.com" && path.hasPrefix("/play/user/")
        }
    }
}

extension BrowserProfile {
    var friendCode:String? {
        guard site == .steam,let externalID,externalID.hasPrefix("profiles/"),
              let value=UInt64(externalID.dropFirst(9)),value>76561197960265728,
              value-76561197960265728<=UInt64(UInt32.max) else {return nil}
        return String(value-76561197960265728)
    }
    var bannerTitle: String {
        for candidate in [nickname,remoteName] {
            if let value = candidate?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty { return value }
        }
        if site.console, let id = externalID, !id.isEmpty { return id }
        return alias
    }

    var page:URL? {
        if site == .psn || site == .xbox {
            guard let externalID,!externalID.isEmpty,externalID != ".",externalID != "..",
                  let player=externalID.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else {return nil}
            return URL(string:site.address+player)
        }
        return URL(string:site.address)
    }
    @MainActor func makeBrowser() -> WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore=WKWebsiteDataStore(forIdentifier:id)
        return WKWebView(frame:.zero,configuration:config)
    }

    // Reuse only this profile's isolated store. Validate the final player
    // path after redirects and return just the rendered rows, never page state.
    @MainActor func communityRows(_ appID:Int,owner:String,badges:Bool) async throws ->String {
        guard AchievementCatalogue.owner(self,appID:appID)==owner,appID>0 else {throw LedgerError.identity}
        let path=badges ? "gamecards/\(appID)":"stats/\(appID)"
        guard let url=URL(string:"https://steamcommunity.com/\(owner)/\(path)/?l=schinese"+(badges ? "":"&tab=achievements")) else {throw LedgerError.invalid}
        let view=makeBrowser()
        view.frame=CGRect(x:0,y:0,width:1024,height:768)
        view.load(URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:7))
        defer {view.stopLoading()}
        let script = #"""
        if(location.origin!=='https://steamcommunity.com'||!location.pathname.startsWith('/'+owner+'/'))return null
        const query=badges?'.badge_current,.badge_empty,.badge_icon,.badge_info_unlocked,.badge_gamecard_pagebadge':'.achieveRow,.achievement_row'
        const out=[]
        let length=0
        for(const row of document.querySelectorAll(query)){
          if(row.parentElement?.closest(query))continue
          const el=row.cloneNode(true)
          for(const node of el.querySelectorAll('script,style,form,input,iframe,button'))node.remove()
          for(const node of [el,...el.querySelectorAll('*')]){
            for(const attr of Array.from(node.attributes)){
              if(!/^(class|src|alt|title|data-(?:src|original|lazy-src|unlock-time|unlocktime|timestamp|api-name|apiname|unlocked|achieved|earned))$/.test(attr.name))node.removeAttribute(attr.name)
            }
          }
          if(badges){
            for(const img of [el,...el.querySelectorAll('img')]){
              if(!img.matches('img'))continue
              const block=img.closest('.badge_current,.badge_info_unlocked,.badge_gamecard_pagebadge')
              if(block&&!block.querySelector('.badge_empty,.badge_not_earned')&&!img.closest('.badge_empty,.badge_not_earned,.badge_next')&&
                 (block.matches('.badge_info_unlocked')||block.querySelector('.badge_info_unlocked,.badge_unlock_date'))){
                img.setAttribute('data-earned','true')
              }
            }
          }
          const html=el.outerHTML
          length+=html.length
          if(length>4000000||out.length>=5000)return null
          out.push(html)
        }
        return out.join('\n')
        """#
        for _ in 0..<28 {
            try await Task.sleep(for:.milliseconds(280))
            guard let final=view.url,final.scheme=="https",final.host=="steamcommunity.com",final.port==nil,
                  final.user==nil,final.password==nil,final.path.hasPrefix("/"+owner+"/") else {continue}
            guard !view.isLoading else {continue}
            guard let fragment=try? await view.callAsyncJavaScript(script,arguments:["owner":owner,"badges":badges],
                    in:nil,contentWorld:.defaultClient) as? String,!fragment.isEmpty,fragment.utf8.count<=4_000_000,
                  final==view.url else {break}
            let valid=badges ? final.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))==owner+"/"+path :
                StoreSearch.statisticsPath(final,appID:appID,owner:owner,html:fragment)
            guard valid else {throw LedgerError.identity}
            return fragment
        }
        throw StoreSearch.Issue.unavailable
    }

    @MainActor func personalAchievements(_ appID:Int,owner:String,earned:Int?,total:Int?) async throws ->[StoreSearch.PublicAchievement] {
        var observed=[StoreSearch.PublicAchievement]()
        if let fragment=try? await communityRows(appID,owner:owner,badges:false) {
            observed=(try? await Task.detached(priority:.utility) {
                try StoreSearch.parseAchievements(fragment,appID:appID,personal:true)
            }.value) ?? []
            observed=StoreSearch.verifiedProgress(observed,earned:earned,total:total)
        }
        try Task.checkCancellation()
        if !observed.isEmpty,observed.allSatisfy({$0.unlocked != nil}),total==nil || observed.count==total {return observed}
        guard AchievementCatalogue.owner(self,appID:appID)==owner else {throw LedgerError.identity}
        if let fallback=try? await StoreSearch.playerAchievements(appID,owner:owner,earned:earned,total:total),
           fallback.filter({$0.unlocked==true}).count>=observed.filter({$0.unlocked==true}).count,
           fallback.filter({$0.unlocked != nil}).count>observed.filter({$0.unlocked != nil}).count {return fallback}
        guard !observed.isEmpty else {throw StoreSearch.Issue.unavailable}
        return observed
    }

    static func missingStoreGames(_ ids:[Int]) async -> [Candidate] {
        guard !ids.isEmpty else {return []}
        // Ask the public catalogue in batches. Only app IDs leave the device.
        var games=[Candidate]()
        let end=Date().addingTimeInterval(9)
        for start in stride(from:0,to:min(ids.count,600),by:60) {
            guard !Task.isCancelled,Date()<end else {break}
            let batch=Array(ids[start..<min(ids.count,start+60)])
            let payload:[String:Any]=["ids":batch.map{["appid":$0]},"context":["language":"schinese","country_code":"CN"]]
            guard let data=try? JSONSerialization.data(withJSONObject:payload),
                  var url=URLComponents(string:"https://api.steampowered.com/IStoreBrowseService/GetItems/v1/") else {break}
            url.queryItems=[URLQueryItem(name:"input_json",value:String(decoding:data,as:UTF8.self))]
            if let endpoint=url.url,let raw=await StoreSearch.publicProductData(endpoint,limit:4_000_000),
               let items=SteamStoreReading.catalogue(raw,requested:Set(batch)) {
                games+=items
            } else {
                // Some regions don't serve StoreBrowse. Keep retries bounded.
                for first in stride(from:0,to:min(24,batch.count),by:4) {
                    guard !Task.isCancelled,Date()<end else {break}
                    await withTaskGroup(of:Candidate?.self) {group in
                        for id in batch[first..<min(first+4,batch.count)] {
                            group.addTask {
                                let url=URL(string:"https://store.steampowered.com/api/appdetails?appids=\(id)&filters=basic&l=schinese")!
                                guard let raw=await StoreSearch.publicProductData(url,limit:2_000_000) else {return nil}
                                return SteamStoreReading.details(raw,id:id)
                            }
                        }
                        for await item in group {if let item {games.append(item)}}
                    }
                }
                break
            }
        }
        return games.sorted{$0.id<$1.id}
    }

    @MainActor func preview(in browser:WKWebView,allowSubset:Bool=false) async throws -> AccountReading {
        let target=browser.url
        var last=0,stalled=0
        for pass in 0..<8 {
            try Task.checkCancellation()
            guard browser.url==target else {throw LedgerError.stale}
            do {return try await readPass(in:browser,allowSubset:allowSubset)}
            catch let short as SteamReadFailure {
                stalled=short.received<=last && !short.advancing ? stalled+1:0
                last=max(last,short.received)
                // A gap scan can pass through hundreds of already-read IDs.
                // Stop only if neither the cursor nor the count advanced.
                if stalled>=1 || pass==7 || short.received>(short.expected ?? Int.max) {throw short}
                try await Task.sleep(for:.milliseconds(430))
            }
        }
        throw LedgerError.stale
    }

    @MainActor private func readPass(in browser:WKWebView,allowSubset:Bool) async throws -> AccountReading {
        guard let url=browser.url,site.accepts(url),
              let file=Bundle.main.url(forResource:"AccountRead",withExtension:"js") else {throw LedgerError.invalid}
        if site == .steam {
            let privatePage = try? await browser.callAsyncJavaScript(
                "return Array.from(document.querySelectorAll('.profile_private_info, .profile_private_info_text')).some(el=>!el.hidden && el.getClientRects().length>0 && getComputedStyle(el).visibility!=='hidden')",
                arguments:[:],in:nil,contentWorld:.defaultClient) as? Bool
            if privatePage == true {throw ProfileReadIssue.privateProfile}
        }
        let js=try String(contentsOf:file,encoding:.utf8)
        let script="""
        try {
        \(js)
        } catch (error) {
            if (error.message === 'playlog-sign-in-required') return 'sign-in-required';
            if (error.message === 'playlog-no-readable-rows') return 'no-readable-rows';
            throw error;
        }
        """
        let result=try await browser.callAsyncJavaScript(script,arguments:["platform":site.rawValue,"foregroundSteam":site == .steam && allowSubset],in:nil,contentWorld:.defaultClient)
        if (result as? String)=="sign-in-required" {throw ProfileReadIssue.signIn}
        if (result as? String)=="no-readable-rows" {throw ProfileReadIssue.empty}
        guard let text=result as? String,text.utf8.count<=16_000_000 else {throw LedgerError.invalid}
        let rows=try JSONDecoder().decode([Candidate].self,from:Data(text.utf8))
        let nameScript = """
        const el=document.querySelector('.profile_small_header_name a, .actual_persona_name, .profile_header .persona_name, .menu-username, [data-testid="display-name"], [data-testid="user-display-name"], .menu-user__name, .menu-user__username, .account-dropdown .display-name');
        return (el?.textContent || '').trim().slice(0,64)
        """
        var name=try? await browser.callAsyncJavaScript(nameScript,arguments:[:],in:nil,contentWorld:.defaultClient) as? String
        guard browser.url==url,!Task.isCancelled else {throw LedgerError.stale}
        if site == .psn || site == .xbox {
            guard url.lastPathComponent.lowercased()==externalID?.lowercased() else {throw LedgerError.identity}
        }
        guard !rows.isEmpty else {throw ProfileReadIssue.empty}
        let owner = site == .steam ? url.pathComponents.dropFirst().prefix(2).joined(separator:"/") : nil
        let expected=try? await browser.callAsyncJavaScript("return globalThis.playlogReadState?.expected ?? null",arguments:[:],in:nil,contentWorld:.defaultClient) as? Int
        guard browser.url==url,!Task.isCancelled else {throw LedgerError.stale}
        var verifiedSubset=false
        if site == .steam {
            let state=try await browser.callAsyncJavaScript(
                "const s=globalThis.playlogReadState; return [s?.complete===true,(s?.exhausted===true || s?.settledSubset===true) && s?.bottom===true && !s?.cancelled,s?.advancing===true || (s?.bottom===true && !s?.exhausted && !s?.cancelled)]",
                arguments:[:],in:nil,contentWorld:.defaultClient) as? [Bool]
            guard browser.url==url,!Task.isCancelled,state?.count==3 else {throw LedgerError.stale}
            verifiedSubset=allowSubset && state?[1]==true && (expected.map{$0>rows.count && $0<=10000} ?? false)
            guard verifiedSubset || (state?.first==true && (expected==nil || expected==rows.count)) else {
                throw SteamReadFailure(advancing:state?.last==true,received:rows.count,expected:expected)
            }
        }
        var enriched=self
        if [.steam,.epic,.gog,.psn,.xbox].contains(site) {
            // Read only explicitly labelled fields on the active account page.
            let header = #"""
            const number=(q)=>{const raw=document.querySelector(q)?.textContent?.trim().replace(/[,\s]/g,'');return /^\d{1,7}$/.test(raw||'') ? +raw:null}
            const level=number('[data-testid="profile-level"], .profile-bar .trophy-level, #profile-bar .level')
            const friendCount=number('[data-testid="friends-count"], [data-testid="friend-count"], .profile-bar .friends-count')
            const image=document.querySelector('.profile_small_header_avatar img, .profile_header .playerAvatar img, [data-testid="user-avatar"] img, img[data-testid="user-avatar"], .menu-user__avatar img, img.menu-user__avatar, .account-dropdown img.avatar, [data-testid="profile-avatar"] img')
            let avatar
            try {
                if(image?.src) {
                    const u=new URL(image.src)
                    if(!u.username&&!u.password&&u.protocol==='https:')avatar=u.origin+u.pathname
                }
            } catch {}
            return JSON.stringify({level,friendCount,avatar,friends:[]})
            """#
            if let raw=try? await browser.callAsyncJavaScript(header,arguments:[:],in:nil,contentWorld:.defaultClient) as? String,
               let card=try? JSONDecoder().decode(PublicPlayerCard.self,from:Data(raw.utf8)),
               card.level != nil || card.friendCount != nil || card.avatar != nil {enriched.playerCard=card.merged(over:playerCard,site:site)}
        }
        if site == .steam, let owner, site.publicPlayer(owner)==owner {
            // The public profile is optional. Never follow a redirect, carry login cookies,
            // read a friend's private profile or let this block importing the library.
            let publicCard = #"""
            const abort=new AbortController(), timer=setTimeout(()=>abort.abort(),2800)
            try {
             const r=await fetch('/'+owner+'/',{credentials:'omit',redirect:'error',signal:abort.signal})
             if(!r.ok)return null
             const html=await r.text()
             if(html.length>3000000)return null
             const el=document.createElement('template')
             el.innerHTML=html
             const doc=el.content
             if(!doc.querySelector('.profile_header'))return null
             const img=n=>n?.getAttribute('src')||''
             const level=doc.querySelector('.persona_level .friendPlayerLevelNum')?.textContent?.trim()
             const count=doc.querySelector('.profile_friend_links .profile_count_link_total, .profile_friends .profile_count_link_total')?.textContent?.replace(/[,\s]/g,'')
             const friends=[...doc.querySelectorAll('.profile_friends .friendBlock .playerAvatar img, .profile_friends .friend_block_v2 .playerAvatar img')].slice(0,10).map(img)
             const state=doc.querySelector('.profile_in_game')
             const name=doc.querySelector('.actual_persona_name, .profile_header .persona_name')?.textContent?.trim().slice(0,64)
             return JSON.stringify({name,level:/^\d{1,5}$/.test(level)?+level:null,
               friendCount:/^\d{1,7}$/.test(count)?+count:null, friends,
               avatar:img(doc.querySelector('.profile_header .playerAvatarAutoSizeInner img, .playerAvatar.profile_header_size img')),
               presence:state?.classList.contains('in-game')?'游戏中':state?.classList.contains('online')?'在线':state?.classList.contains('offline')?'离线':null})
            } catch {return null} finally {clearTimeout(timer)}
            """#
            if let raw=try? await browser.callAsyncJavaScript(publicCard,arguments:["owner":owner],in:nil,contentWorld:.defaultClient) as? String,
               raw.utf8.count<16000,let result=try? JSONDecoder().decode(PublicPlayerCard.self,from:Data(raw.utf8)) {
                enriched.playerCard=result.merged(over:enriched.playerCard,site:site)
                if let header=try? JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
                   let persona=header["name"] as? String,!persona.isEmpty {name=persona}
            }
        }
        guard browser.url==url,!Task.isCancelled else {throw LedgerError.stale}
        return try AccountReading(enriched,rows:rows,owner:owner,name:name,expected:expected,verifiedSubset:verifiedSubset)
    }
}

struct AccountBadge:View {
    let profile:BrowserProfile
    var size:CGFloat=42
    var preferPlatform=false
    private var address:URL? {profile.playerCard?.avatar.flatMap{PublicPlayerCard.avatarURL($0,site:profile.site)}}
    @ViewBuilder private var fallback:some View {
        if let data=profile.portrait,let image=UIImage(data:data) {
            Image(uiImage:image).resizable().scaledToFill()
        } else {PlatformMark(site:profile.site,size:min(29,size*0.7)).foregroundStyle(profile.site.ink)}
    }
    var body:some View {
        Group {
            if let address,preferPlatform || profile.portrait==nil {
                PublicArtwork(url:address,resolution:.thumbnail) {fallback}
            } else {fallback}
        }.frame(width:size,height:size).background(Color.white.opacity(0.93),in:.rect(cornerRadius:6)).clipShape(.rect(cornerRadius:6))
    }
}

extension BrowserProfile {
    // Opt-in refresh uses the public page only, separate from the player's login.
    @MainActor func publicSteamPreview(owner:String) async throws -> AccountReading {
        guard site == .steam, site.publicPlayer(owner)==owner, externalID==nil || externalID==owner,
              let url=URL(string:"https://steamcommunity.com/"+owner+"/games/?tab=all") else {throw LedgerError.invalid}
        let configuration=WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:CGRect(x:0,y:0,width:390,height:840),configuration:configuration)
        defer {view.stopLoading()}
        view.load(URLRequest(url:url,timeoutInterval:12))
        var attempts=0
        for index in 0..<8 {
            try await Task.sleep(for:.seconds(2))
            guard !view.isLoading else {continue}
            if view.url?.host=="steamcommunity.com",view.url?.path.hasPrefix("/login")==true {
                throw ProfileReadIssue.signIn
            }
            guard site.accepts(view.url) else {continue}
            attempts+=1
            do {
                let result=try await preview(in:view)
                guard result.profile.externalID==owner else {throw LedgerError.identity}
                return result
            }
            catch ProfileReadIssue.empty where index<7 && attempts<2 {continue}
            catch let error as NSError where error.domain == WKError.errorDomain && index<7 && attempts<2 {
                // A navigation or SPA can replace the document during a read.
                continue
            }
        }
        throw ProfileReadIssue.empty
    }
}

extension LibrarySite {
    // Only extract the player identifier. The browser never loads a pasted URL.
    func publicPlayer(_ input:String)->String? {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !raw.isEmpty,raw.count<=1024,!raw.contains("\\"),
              raw.rangeOfCharacter(from:.controlCharacters)==nil else {return nil}
        if self == .steam,raw.range(of:"^[0-9]{17}$",options:.regularExpression) != nil {return "profiles/"+raw}
        if self == .steam,raw.range(of:"^(profiles/[0-9]{17}|id/[A-Za-z0-9_-]{1,64})$",options:.regularExpression) != nil {return raw}
        var player=raw
        if raw.contains("/") {
            guard let url=URL(string:raw),url.scheme=="https",url.user==nil,url.password==nil,
                  url.port==nil || url.port==443 else {return nil}
            var parts=Array(url.pathComponents.dropFirst())
            if self == .steam {
                guard url.host=="steamcommunity.com",parts.count==2 || (parts.count==3 && parts.last=="games") else {return nil}
                let owner=parts[0]+"/"+parts[1]
                guard owner.range(of:"^(profiles/[0-9]{17}|id/[A-Za-z0-9_-]{1,64})$",options:.regularExpression) != nil else {return nil}
                return owner
            }
            if self == .xbox,parts.first?.range(of:"^[a-z]{2}(-[A-Za-z]{2})?$",options:.regularExpression) != nil {parts.removeFirst()}
            guard (self == .psn && url.host=="psnprofiles.com" && parts.count==1) ||
                  (self == .xbox && url.host=="www.xbox.com" && parts.count==3 && parts.prefix(2).elementsEqual(["play","user"])),
                  let last=parts.last else {return nil}
            player=last
        }
        guard self == .psn || self == .xbox,player.count<=64,!player.isEmpty,
              player != ".",player != "..",!player.contains("/"),!player.contains("\\"),
              !player.contains(":"),player.rangeOfCharacter(from:.controlCharacters)==nil else {return nil}
        return player
    }
}


// Read-only capability overview; the actual account page separately reports
// per-field coverage and last successful read. No simulated zero statistics.
struct PlatformCapabilitiesPage:View {
    private func capability(_ site:LibrarySite)->String {
        switch site {
        case .steam:return "游戏官网公开库或服务器授权。读取游戏、可见时长与成就；游戏隐私会影响覆盖率。"
        case .epic:return "官方购买与领取记录、桌面 Heroic。时长与成就没有从订单获得；未分类商品保留原 ID。"
        case .gog:return "公开游戏和分钟、图片；另有网页登录购买库。公开页无法包含全部私有资产，公开资料也不是账号认证。"
        case .xbox:return "官方玩家页面中可见的游戏与成就，视实际页面和隐私而定。"
        case .psn:return "PSNProfiles 公开玩家页；支持读取可见奖杯进度，未接入 Sony 私有接口。"
        case .nintendo:return "Nintendo 官方网页可见的购买或游戏记录；不保证覆盖卡带或全部时长。"
        }
    }
    var body:some View {
        List {
            ForEach(LibrarySite.allCases,id:\.self) {site in
                HStack(alignment:.top,spacing:12) {
                    PlatformMark(site:site,size:24).foregroundStyle(site.ink).frame(width:38,height:38)
                    VStack(alignment:.leading,spacing:5) {
                        Text(site == .nintendo ? "Nintendo Switch":site.rawValue).font(PlayLogUI.sectionTitle)
                        Text(capability(site)).font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                    }
                }.padding(.vertical,4)
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"平台数据支持"))
    }
}

// Catalogue enrichment is separate from authenticated account reading.
extension Candidate {
    func resolveEpicCatalogue() async throws -> (id:Int?,image:String?,native:String?,name:String?) {
        guard canMatchBaseGame else {return (nil,nil,nil,nil)}
        try Task.checkCancellation()
        let hit:StoreSearch.Hit?
        if steamMetadataID != nil {hit=nil}
        else {hit=try await StoreSearch.catalogueMatch(title)}
        let found=steamMetadataID ?? hit?.id
        guard let id=found else {
            var native:String?
            if cover.isEmpty,let link=epicStoreURL,let page=Self.epicProductURL(link) {
                native=try? await StoreSearch.epicPublicArtwork(page:page,title:title)
            }
            return (nil,nil,native,nil)
        }
        try Task.checkCancellation()
        let detail=try? await SteamStore.details(id)
        try Task.checkCancellation()
        // A confirmed Steam App ID supplies a localized name, not entitlement
        // or personal progress. A failed details request leaves it retryable.
        return (id,detail?.image ?? hit?.image,nil,detail?.name)
    }
}

struct EpicCoverIndex {
    private var ids=[String:Set<Int>]()
    init(_ local:[Session]) {
        for row in local where row.deleted != true && row.platform=="Steam" {
            guard let raw=row.appId,let id=Candidate.steamProduct(raw) else {continue}
            let name=StoreSearch.catalogueTitleKey(row.title)
            if !name.isEmpty {ids[name,default:[]].insert(id)}
        }
    }
    func id(_ game:Candidate)->Int? {
        guard game.canMatchBaseGame,game.steamMetadataID==nil,
              let hits=ids[StoreSearch.catalogueTitleKey(game.title)],hits.count==1 else {return nil}
        return hits.first
    }
    struct Match {
        let game:Candidate
        let id:Int?
        let image:String?
        let native:String?
        let name:String?
    }
    static func resolve(_ games:[Candidate],using index:Self) async ->[Match] {
        await withTaskGroup(of:Match?.self) { group in
            for game in games {
                group.addTask {
                    if let id=index.id(game) {
                        return Match(game:game,id:id,image:nil,native:nil,name:game.title)
                    }
                    guard let result=try? await game.resolveEpicCatalogue() else {return nil}
                    return Match(game:game,id:result.id,image:result.image,native:result.native,name:result.name)
                }
            }
            var list=[Match]()
            for await hit in group {if let hit {list.append(hit)}}
            return list
        }
    }
}
