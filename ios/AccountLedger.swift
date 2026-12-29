import Foundation
import CryptoKit

enum LibrarySite: String, Codable, CaseIterable {
    case steam = "Steam", epic = "Epic", gog = "GOG", nintendo = "Switch", psn = "PSN", xbox = "Xbox"
    var console: Bool { self == .psn || self == .xbox || self == .nintendo }
}

struct Candidate: Codable, Identifiable, Equatable {
    let title, appId: String
    var cover: String
    var minutes: Int?
    var earned: Int?
    var total: Int?
    var fortnight: Int?
    var points: Int?
    var maxPoints: Int?
    var listCNY: Int?
    var trophyTiers: [Int]?
    // Shared catalogue metadata is not ownership or platform identity.
    var steamMetadataID: Int?
    var steamMetadataTitle: String?
    // Retain provider art independently so a missing Steam image can fall back.
    var steamArtwork: String?
    var validatedSteamArtwork:String? {
        guard canMatchBaseGame,let id=steamMetadataID,let image=steamArtwork,image.count<=2000,
              let url=URL(string:image),url.scheme=="https",url.user==nil,url.password==nil,
              url.port==nil,url.host?.hasSuffix(".steamstatic.com")==true,
              url.path.contains("/apps/\(id)/") else {return nil}
        return image
    }
    var displayTitle:String {canMatchBaseGame ? steamMetadataTitle ?? title:title}
    var canMatchBaseGame:Bool {productKind != "dlc" && productKind != "other"}
    static func steamProduct(_ raw:String) -> Int? {
        guard let value=UInt32(raw),value>0,String(value)==raw else {return nil}
        return Int(value)
    }
    func catalogueID(for site:LibrarySite)->Int? {
        if site == .steam {return Self.steamProduct(appId)}
        guard site == .epic || site == .gog,canMatchBaseGame,let id=steamMetadataID,(1...Int(UInt32.max)).contains(id) else {return nil}
        return id
    }
    var productKind:String?
    // Link only when the provider actually returned an Epic product page.
    var epicStoreURL:String?
    static func epicProductURL(_ value:String)->URL? {
        guard value.count<=1000,let url=URL(string:value),url.scheme=="https",
            url.host=="store.epicgames.com",url.user==nil,url.password==nil,url.port==nil,
            url.query==nil,url.fragment==nil,
            url.path.range(of:"^/(?:[a-z]{2}(?:-[A-Za-z]{2})?/)?p/[A-Za-z0-9_-]+/?$",options:.regularExpression) != nil else {return nil}
        return url
    }
    static func epicArtworkURL(_ value:String)->URL? {
        guard value.count<=2000,let url=URL(string:value),url.scheme=="https",
              url.user==nil,url.password==nil,url.port==nil,url.query==nil,url.fragment==nil,
              let host=url.host,host.hasSuffix(".epicgames.com") || host.hasSuffix(".unrealengine.com") else {return nil}
        return url
    }
    var id: String { appId }
    var valid:Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.count<=300 &&
        appId.range(of:"^[A-Za-z0-9_.:-]{1,200}$",options:.regularExpression) != nil &&
        (0...100_000_000).contains(minutes ?? 0) && (0...100000).contains(earned ?? 0) &&
        (0...100000).contains(total ?? 0) && (total == nil || (earned ?? 0) <= (total ?? 0)) &&
        (0...20160).contains(fortnight ?? 0) && (0...100_000_000).contains(points ?? 0) &&
        (0...100_000_000).contains(maxPoints ?? 0) && (maxPoints == nil || (points ?? 0) <= (maxPoints ?? 0)) &&
        (0...100_000_000).contains(listCNY ?? 0) &&
        (trophyTiers == nil || (trophyTiers?.count == 4 && trophyTiers?.allSatisfy { (0...100000).contains($0) } == true)) &&
        (steamMetadataID == nil || (1...Int(UInt32.max)).contains(steamMetadataID ?? 0)) &&
        (steamMetadataTitle == nil || (steamMetadataID != nil && !(steamMetadataTitle ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && (steamMetadataTitle ?? "").count<=300)) &&
        (productKind == nil || ["game","dlc","other"].contains(productKind ?? "")) &&
        (epicStoreURL == nil || Self.epicProductURL(epicStoreURL ?? "") != nil) &&
        cover.count<=2000 && (cover.isEmpty || URL(string:cover)?.scheme=="https")
    }
}

/// Only fields actually present in the latest read can overwrite an existing
/// library record. Older previews can still fill a missing image or add a game.
struct ObservedFields: Codable {
    let minutes: Bool
    let artwork: Bool
}

struct AccountImport: Equatable {
    var saved = 0
    var inserted = 0
    var updated = 0
    var covers = 0
    var conflicts = 0
    var confirmedIDs = Set<String>()
    var artworkOnly: [Session] = []
    var changes: [Session] = []
    // Keep previews deterministic; stamp only actual new local inserts.
    func rowsForSave(now:Date=Date()) -> [Session] {
        let stamp=Int(now.timeIntervalSince1970)
        return changes.map { row in
            guard row.rev==0,row.kind=="library",row.start==0,row.end==0 else {return row}
            var inserted=row;inserted.start=stamp;inserted.end=stamp;return inserted
        }
    }
    var summary: String { "新增 \(inserted) 款，更新 \(updated) 款，其中 \(covers) 款更新封面" }
}

enum ProfileReadIssue:Error {case empty,signIn,privateProfile}

enum ProfileAccess: String, Codable {
    case signIn, unavailable, differentPlayer, noResults, privateProfile
    var requiresConfirmation:Bool {
        switch self {
        case .signIn,.differentPlayer,.privateProfile: return true
        case .unavailable,.noResults: return false
        }
    }

    static func reason(for error:Error)->Self {
        switch error {
        case LedgerError.identity: return .differentPlayer
        case ProfileReadIssue.privateProfile: return .privateProfile
        case ProfileReadIssue.signIn: return .signIn
        case ProfileReadIssue.empty: return .noResults
        default: return .unavailable
        }
    }

    var title: String {
        switch self {
        case .signIn: return "需要重新登录"
        case .unavailable: return "读取失败，可重试"
        case .differentPlayer: return "玩家不匹配"
        case .noResults: return "未读到列表"
        case .privateProfile: return "公开游戏不可读"
        }
    }
}

struct CatalogueCheckpoint:Codable,Equatable {
    let title:String
    let checkedAt:Date
}

struct PublicPlayerCard: Codable {
    let level,friendCount:Int?
    let avatar,presence:String?
    let friends:[String]
    static func imageURL(_ text:String)->URL? {
        guard text.count<=300,let u=URL(string:text),u.scheme=="https",u.user==nil,u.password==nil,u.port==nil,
              u.query==nil,u.fragment==nil,let host=u.host,
              host.hasSuffix(".steamstatic.com") || host.hasSuffix(".steamusercontent.com") || host=="avatars.akamai.steamstatic.com",
              u.path.range(of:"/[a-fA-F0-9]{40}(_medium|_full)?[.]jpg$",options:.regularExpression) != nil else {return nil}
        return u
    }
    static func avatarURL(_ text:String,site:LibrarySite)->URL? {
        if site == .steam {return imageURL(text)}
        let domains:[String]
        switch site {
        case .epic:domains=["epicgames.com","unrealengine.com"]
        case .gog:domains=["gog-statics.com"]
        default:return nil
        }
        guard text.utf8.count<=512,let url=URL(string:text),url.scheme=="https",
              url.user==nil,url.password==nil,url.port==nil,url.query==nil,url.fragment==nil,
              let host=url.host,domains.contains(where:{host.hasSuffix("."+$0)}),
              url.path.count>1 else {return nil}
        return url
    }
    func merged(over old:Self?,site:LibrarySite)->Self {
        let address=[avatar,old?.avatar].compactMap{$0}.compactMap{Self.avatarURL($0,site:site)}.first
        return Self(level:level ?? old?.level,friendCount:friendCount ?? old?.friendCount,avatar:address?.absoluteString,
                    presence:presence ?? old?.presence,friends:friends.isEmpty ? (old?.friends ?? []):sanitized.friends)
    }
    var sanitized:Self {
        Self(level:level,friendCount:friendCount,avatar:avatar.flatMap(Self.imageURL)?.absoluteString,
             presence:presence,friends:friends.prefix(10).compactMap{Self.imageURL($0)?.absoluteString})
    }
}

struct BrowserProfile: Codable, Identifiable {
    var playerCard:PublicPlayerCard?
    var steamWishlistCount:Int?
    var steamWishlistIDs:[Int]?
    var steamCartCount:Int?
    var steamCartTitles:[String]?
    // Counts belong to the same verified scan, never the merged local library.
    var steamScanTotal:Int?
    var steamScanRead:Int?
    var pendingSteamCount:Int? {
        guard site == .steam, let total=steamScanTotal, let read=steamScanRead,
              (1...10000).contains(total), read>0, read<total else {return nil}
        return total-read
    }
    let site: LibrarySite
    let alias: String
    let id: UUID
    var lastRead: Date?
    var count: Int?
    var nickname:String?
    var portrait:Data?
    var externalID:String?
    var remoteName:String?
    // Explicit user label only: never inferred from the nickname, price region,
    // public profile or the IP address. Older ledger files decode this as nil.
    var declaredRegion:String?
    static let regions=["中国大陆","中国香港","中国台湾","日本","美国","其他"]
    var regionLabel:String {declaredRegion.map{$0+"（自填）"} ?? "未提供"}
    // Optional stable numeric identity for GOG public stats; never a credential.
    var publicPlayerID:String?
    var games:[Candidate]?
    var lastAttempt:Date?
    var lastImport:Date?
    var issue:String?
    var automatic:Bool?
    var selectedIDs:Set<String>?
    var transferID:String?
    var observedFields: [String:ObservedFields]?
    var chosenCovers: Set<String>?
    // Durable, account-scoped no-match checkpoints. Network failures do not
    // consume a product, enabling the next foreground cycle to resume.
    var catalogueChecks:[String:CatalogueCheckpoint]?
    // The preview can keep a chosen picture after it has been written. Only
    // an unapplied choice is allowed to replace another confirmed picture.
    var pendingCovers: Set<String>?
    var pendingArtwork:Set<String> {pendingCovers ?? chosenCovers ?? []}
    var accessIssue: ProfileAccess?
    var readStatus: String {
        if let accessIssue { return accessIssue.title }
        if let pendingSteamCount {return "待补读 \(pendingSteamCount) 款"}
        if issue != nil { return "等待重试" }
        if lastRead != nil { return "已读取" }
        if !library.isEmpty { return "本机已保存" }
        return externalID == nil ? "尚未读取" : "已保存玩家 ID"
    }
    mutating func failed(_ reason:ProfileAccess, message:String, now:Date = Date()) {
        lastAttempt=now
        issue=message
        accessIssue=reason
        if reason.requiresConfirmation { automatic=false }
        observedFields=[:]
    }
    mutating func matchCovers(_ artwork:[String:String]) throws {
        var next=library
        var chosen=chosenCovers ?? []
        var pending=pendingArtwork
        for i in next.indices {
            let id=next[i].id
            guard let address=artwork[id], !address.isEmpty else {continue}
            next[i].cover=address
            guard next[i].valid else {throw LedgerError.invalid}
            chosen.insert(id);pending.insert(id)
        }
        games=next
        chosenCovers=chosen;pendingCovers=pending
    }
    var platformName:String {
        if let name=remoteName?.trimmingCharacters(in:.whitespacesAndNewlines),!name.isEmpty {return name}
        if let name=nickname,!name.isEmpty {return name}
        if let externalID,site == .gog {return externalID}
        if site == .steam,let externalID,externalID.hasPrefix("id/") {return String(externalID.dropFirst(3))}
        return site.rawValue
    }
    var display:String {
        for name in [nickname,remoteName,externalID] {
            if let name,!name.isEmpty { return name }
        }
        return alias
    }
    var library:[Candidate] {games ?? []}
    var checked:Set<String> { selectedIDs ?? Set(library.map(\.id)) }
    var status:String {
        if let accessIssue {return accessIssue.title}
        if let issue {return issue}
        if let read=lastRead {return "上次读取 "+read.formatted(date:.abbreviated,time:.shortened)}
        return "尚未读取游戏"
    }
    mutating func receive(_ rows:[Candidate], owner:String?=nil, name:String?=nil, now:Date=Date()) throws {
        guard rows.count<=10000, !rows.isEmpty, rows.allSatisfy(\.valid),Set(rows.map(\.id)).count==rows.count else {throw LedgerError.invalid}
        if let owner, let old=externalID, owner != old {throw LedgerError.identity}
        var merged=library
        var positions=Dictionary(uniqueKeysWithValues:merged.enumerated().map{($0.element.id,$0.offset)})
        var checkedIDs=checked
        for var game in rows {
            if let i=positions[game.id] {
                let old=merged[i]
                if game.cover.isEmpty || chosenCovers?.contains(game.id)==true {game.cover=old.cover}
                game.productKind=game.productKind ?? old.productKind
                if game.title==old.title && game.canMatchBaseGame {
                    game.steamMetadataID=old.steamMetadataID;game.steamMetadataTitle=old.steamMetadataTitle
                    game.steamArtwork=old.validatedSteamArtwork
                }
                game.epicStoreURL=game.epicStoreURL ?? old.epicStoreURL
                game.minutes=game.minutes ?? old.minutes
                game.listCNY=game.listCNY ?? old.listCNY
                game.trophyTiers=game.trophyTiers ?? old.trophyTiers
                if game.points == nil && game.maxPoints == nil {game.points=old.points;game.maxPoints=old.maxPoints}
                if game.earned==nil && game.total==nil {game.earned=old.earned;game.total=old.total}
                merged[i]=game
            } else {
                checkedIDs.insert(game.id)
                positions[game.id]=merged.count
                merged.append(game)
            }
        }
        guard merged.count<=10000 else {throw LedgerError.invalid}
        if let owner {externalID=owner}
        if let name,!name.isEmpty {remoteName=String(name.prefix(64))}
        observedFields=Dictionary(uniqueKeysWithValues:rows.map {
            ($0.id,ObservedFields(minutes:$0.minutes != nil,artwork:!$0.cover.isEmpty && chosenCovers?.contains($0.id) != true))
        })
        if accessIssue?.requiresConfirmation == true {automatic=false}
        accessIssue=nil
        games=merged;selectedIDs=checkedIDs;lastAttempt=now;lastRead=now;count=rows.count;issue=nil
    }
    // Transfer files can retain the source device's lastRead. They cannot
    // authorize disclosing its titles to a public catalogue on this device.
    var mayAutoMatchCatalogue:Bool {
        (site == .epic || site == .gog) && lastRead != nil && (transferID == nil || observedFields != nil) &&
            issue == nil && accessIssue == nil
    }
    func catalogueCandidates(now:Date=Date(),force:Bool=false,limit:Int=10000) -> [Candidate] {
        guard site == .epic || site == .gog,limit>0 else {return []}
        let checks=catalogueChecks ?? [:], selected=checked
        let due=library.filter { game in
            guard selected.contains(game.id),game.productKind != "dlc",game.productKind != "other",
                  game.steamMetadataID==nil || game.cover.isEmpty || game.steamMetadataTitle==nil else {return false}
            guard !force,let check=checks[game.id],check.title==game.title else {return true}
            let elapsed=now.timeIntervalSince(check.checkedAt)
            let interval:TimeInterval = game.steamMetadataID != nil && game.steamMetadataTitle == nil ? 900:86400
            return elapsed<0 || elapsed>=interval
        }.sorted {a,b in
            let first=checks[a.id].flatMap{$0.title==a.title ? $0.checkedAt:nil} ?? .distantPast
            let second=checks[b.id].flatMap{$0.title==b.title ? $0.checkedAt:nil} ?? .distantPast
            return first==second ? a.id<b.id:first<second
        }
        return Array(due.prefix(limit))
    }

    // A catalogue result never changes an account ID, product ID, selection,
    // existing native artwork, or any platform playtime/achievement.
    mutating func completeCatalogue(_ candidate:Candidate,steamID:Int?,artwork:String?=nil,nativeArtwork:String?=nil,steamTitle:String?=nil,now:Date=Date()) throws {
        guard site == .epic || site == .gog,checked.contains(candidate.id),
              let index=library.firstIndex(where:{$0.id==candidate.id && $0.title==candidate.title && $0.epicStoreURL==candidate.epicStoreURL}),
              library[index].productKind != "dlc",library[index].productKind != "other" else {throw LedgerError.stale}
        var next=library
        if let nativeArtwork {
            guard site == .epic,let product=next[index].epicStoreURL,product==candidate.epicStoreURL,
                  Candidate.epicProductURL(product) != nil,Candidate.epicArtworkURL(nativeArtwork) != nil else {throw LedgerError.invalid}
            if next[index].cover.isEmpty {next[index].cover=nativeArtwork}
        }
        if let steamID {
            guard (1...Int(UInt32.max)).contains(steamID),
                  next[index].steamMetadataID==nil || next[index].steamMetadataID==steamID else {throw LedgerError.invalid}
            next[index].steamMetadataID=steamID
            if let steamTitle {
                next[index].steamMetadataTitle=steamTitle.trimmingCharacters(in:.whitespacesAndNewlines)
            }
            if let artwork {
                next[index].steamArtwork=artwork
                next[index].steamArtwork=next[index].validatedSteamArtwork
            }
            if next[index].cover.isEmpty {
                if let artwork,let url=URL(string:artwork),url.scheme=="https",
                   url.user==nil,url.password==nil,url.port==nil,
                   url.host?.hasSuffix(".steamstatic.com")==true,url.path.contains("/apps/\(steamID)/") {
                    next[index].cover=artwork
                } else {
                    next[index].cover="https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(steamID)/library_600x900.jpg"
                }
            }
        }
        guard (steamTitle == nil || steamID != nil),next[index].valid else {throw LedgerError.invalid}
        var checks=catalogueChecks ?? [:]
        checks[candidate.id]=CatalogueCheckpoint(title:candidate.title,checkedAt:now)
        games=next;catalogueChecks=checks
    }

    // Update only an existing empty cover, never a historical time or user art.
    func catalogueArtwork(existing:[Session],product:String) -> [Session] {
        guard site == .epic || site == .gog,checked.contains(product),
              let game=library.first(where:{$0.id==product}),!game.cover.isEmpty,
              game.steamMetadataID != nil || (game.epicStoreURL != nil && Candidate.epicArtworkURL(game.cover) != nil) else {return []}
        let matches=existing.filter{$0.kind=="library" && $0.platform==site.rawValue && $0.account==alias && $0.appId==product}
        guard matches.count==1,var row=matches.first,row.deleted != true,(row.cover ?? "").isEmpty else {return []}
        row.cover=game.cover
        return [row]
    }

    func additions(existing:[Session],onlyKnown:Bool=false,observed:[Candidate]?=nil) -> [Session] {
        importPlan(existing:existing,onlyKnown:onlyKnown,observed:observed).changes
    }

    func importPlan(existing:[Session],onlyKnown:Bool=false,observed:[Candidate]?=nil) -> AccountImport {
        var previous=[String:Session]()
        var duplicate=Set<String>()
        let occupied=Set(existing.map(\.id))
        for row in existing where row.kind=="library" && row.platform==site.rawValue && row.account==alias {
            guard let app=row.appId else {continue}
            if row.deleted == true || previous.updateValue(row,forKey:app) != nil {duplicate.insert(app)}
        }
        let selection=checked, pending=pendingArtwork
        var plan=AccountImport()
        for game in (observed ?? library) {
            if duplicate.contains(game.id) {plan.conflicts+=1;continue}
            if var row=previous[game.id] {
                plan.saved+=1
                guard selection.contains(game.id) else {continue}
                plan.confirmedIDs.insert(game.id)
                let old=row
                let fields=observedFields?[game.id]
                if fields != nil {row.title=game.title}
                if fields?.minutes == true, let minutes=game.minutes {row.minutes=minutes}
                let manual=pending.contains(game.id)
                if !game.cover.isEmpty && ((row.cover ?? "").isEmpty || manual || fields?.artwork==true) {
                    row.cover=game.cover
                }
                if row != old {
                    plan.updated+=1
                    if row.cover != old.cover {
                        var art=old
                        art.cover=row.cover
                        plan.artworkOnly.append(art)
                        plan.covers+=1
                    }
                    plan.changes.append(row)
                }
            } else if !onlyKnown && selection.contains(game.id) {
                let input=Data([site.rawValue,alias,game.id].joined(separator:"\u{0}").utf8)
                let hash=SHA256.hash(data:input).map{String(format:"%02x",$0)}.joined()
                let id="lib-"+hash
                guard !occupied.contains(id) else {plan.conflicts+=1;continue}
                plan.confirmedIDs.insert(game.id)
                plan.inserted+=1
                plan.changes.append(Session(id:id,title:game.title,platform:site.rawValue,device:"导入",
                    start:0,end:0,rev:0,account:alias,cover:game.cover,kind:"library",appId:game.id,minutes:game.minutes))
            }
        }
        return plan
    }

    mutating func acknowledge(_ plan:AccountImport,onlyArt:Bool=false,now:Date=Date()) {
        let ids=onlyArt ? Set(plan.artworkOnly.compactMap(\.appId)) : plan.confirmedIDs
        var pending=pendingArtwork
        pending.subtract(ids);pendingCovers=pending
        var fields=observedFields ?? [:]
        for id in ids {
            if onlyArt,let previous=fields[id] {
                fields[id]=ObservedFields(minutes:previous.minutes,artwork:false)
            } else {fields.removeValue(forKey:id)}
        }
        observedFields=fields
        if !(onlyArt ? plan.artworkOnly : plan.changes).isEmpty {lastImport=now}
    }
}

// Keep the rows actually observed in this request separate from the durable
// library. Missing games and missing fields must not roll back a newer import.
struct SteamReadFailure: Error {
    var advancing=false
    let received:Int
    let expected:Int?
    var summary:String {
        if let expected {
            return "游戏库只返回了 \(received) / \(expected) 项。自动续读未能核对全部游戏，原有记录已保留。"
        }
        return "已读 \(received) 项，页面未提供完整列表或可核对的总数。原有记录已保留。"
    }
}

// Only returned by the isolated storefront during a foreground sync.
struct SteamStoreReading:Decodable {
    let state:String
    var owned:[Int]?
    var wishes:[Int]?
    var wishCount:Int?
    var cart:Int?
    var cartTitles:[String]?

    private static func game(_ name:String,_ id:Int)->Candidate? {
        let image="https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/library_600x900.jpg"
        let row=Candidate(title:name,appId:String(id),cover:image,productKind:"game")
        return row.valid ? row:nil
    }
    static func catalogue(_ raw:Data,requested:Set<Int>)->[Candidate]? {
        guard let root=try? JSONSerialization.jsonObject(with:raw) as? [String:Any],
              let result=root["response"] as? [String:Any],let items=result["store_items"] as? [[String:Any]],
              items.contains(where:{$0["type"] is Int}) else {return nil}
        return items.compactMap {item in
            guard item["item_type"] as? Int==0,item["type"] as? Int==0,
                  item["success"]==nil || item["success"] as? Int==1,
                  let id=item["appid"] as? Int,requested.contains(id),item["id"] as? Int==id,
                  let name=item["name"] as? String else {return nil}
            return game(name,id)
        }
    }
    static func details(_ raw:Data,id:Int)->Candidate? {
        guard let root=try? JSONSerialization.jsonObject(with:raw) as? [String:Any],
              let result=root[String(id)] as? [String:Any],result["success"] as? Bool==true,
              let item=result["data"] as? [String:Any],item["type"] as? String=="game",
              item["steam_appid"] as? Int==id,let name=item["name"] as? String else {return nil}
        return game(name,id)
    }

    func apply(to profile:inout BrowserProfile) {
        guard state=="matched",profile.site == .steam else {return}
        if let wishCount,(0...999999).contains(wishCount) {
            if let wishes,wishes.count==wishCount,wishes.count<=50000,Set(wishes).count==wishCount,
               wishes.allSatisfy({(1...Int(UInt32.max)).contains($0)}) {
                profile.steamWishlistIDs=wishes
            } else if wishCount != profile.steamWishlistCount {profile.steamWishlistIDs=nil}
            profile.steamWishlistCount=wishCount
        }
        if let cart,(0...999999).contains(cart) {
            profile.steamCartCount=cart
            profile.steamCartTitles=cartTitles.flatMap { values in
                values.count==cart && values.count<=500 && values.allSatisfy({!$0.isEmpty && $0.count<=300}) ? values:nil
            }
        }
    }

    // Ownership alone also includes DLC and tools. Require independent, typed
    // catalogue evidence for each addition and never pad to the profile count.
    func missing(in rows:[Candidate])->[Int] {
        guard state=="matched",let owned,!rows.isEmpty,owned.count<=50000 else {return []}
        let observed=Set(rows.compactMap{Candidate.steamProduct($0.id)})
        let products=Set(owned.filter{(1...Int(UInt32.max)).contains($0)})
        guard products.intersection(observed).count*4>=rows.count*3 else {return []}
        return products.subtracting(observed).sorted()
    }

    func recovery(_ confirmed:[Candidate],rows:[Candidate],expected:Int)->[Candidate] {
        let ids=Set(missing(in:rows))
        let extras=confirmed.filter{$0.valid && $0.productKind=="game" && ids.contains(Int($0.id) ?? 0)}
        guard Set(extras.map(\.id)).count==extras.count,rows.count+extras.count<=expected else {return []}
        return extras
    }
}

struct AccountReading {
    let profile:BrowserProfile
    let rows:[Candidate]
    // A display name is a warning signal, not a stable player ID.
    let changedName:Bool
    // A cached owner can survive a partial read. Refresh requires fresh evidence.
    let observedOwner:String?
    let expected:Int?
    // Only the visible login workflow can opt in after a verified, stable
    // end-of-list recheck. A timeout or a short background refresh is not proof.
    let verifiedSubset:Bool
    init(_ previous:BrowserProfile,rows:[Candidate],owner:String?,name:String?,expected:Int?=nil,
         verifiedSubset:Bool=false) throws {
        self.verifiedSubset=verifiedSubset
        var copy=previous
        try copy.receive(rows,owner:owner,name:name)
        self.observedOwner=owner
        self.expected=expected
        if copy.site == .steam, let expected, expected==rows.count || verifiedSubset {
            copy.steamScanRead=rows.count
            copy.steamScanTotal=expected
        }
        if let expected,expected>rows.count {
            copy.issue="本次读取 \(rows.count) / \(expected) 项，尚未读全；未显示的记录已保留。"
        }
        self.profile=copy
        self.rows=rows
        let old=previous.remoteName?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let new=name?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        self.changedName = [.epic,.gog,.nintendo].contains(previous.site) &&
            !previous.library.isEmpty && !old.isEmpty && !new.isEmpty && old != new
    }
    // Use only the owner and products observed on this page, never the previous library.
    func checkedSteamOwner(allowSubset:Bool=false) throws -> String {
        guard profile.site == .steam,let owner=observedOwner,!owner.isEmpty,owner==profile.externalID else {throw LedgerError.identity}
        let subset=allowSubset && verifiedSubset && (expected.map { $0>rows.count && $0<=10000 } ?? false)
        guard !rows.isEmpty,expected==nil || expected==rows.count || subset else {
            throw SteamReadFailure(received:rows.count,expected:expected)
        }
        return owner
    }
    /// User-opened login can import observed entries, while background checks
    /// remain updates-only. Earlier previews are not silently included.
    func automaticPlan(existing:[Session])->AccountImport {
        let ids=Set(rows.map(\.id))
        return profile.importPlan(existing:existing,observed:profile.library.filter{ids.contains($0.id) && $0.productKind != "dlc" && $0.productKind != "other"})
    }
    func updates(existing:[Session])->[Session] {
        plan(existing:existing).changes
    }
    func plan(existing:[Session])->AccountImport {
        let ids=Set(rows.map(\.id))
        return profile.importPlan(existing:existing,onlyKnown:true,observed:profile.library.filter{ids.contains($0.id)})
    }
}

enum LedgerError:Error { case invalid,identity,stale }
struct AccountLedger {
    struct Book:Codable {
        let version:Int
        var revision:Int
        var accounts:[BrowserProfile]
        func validate() throws {
            guard version==1,revision>=0,revision<Int.max,Set(accounts.map(\.id)).count==accounts.count,
                  Set(accounts.map{[$0.site.rawValue,$0.alias]}).count==accounts.count else {throw LedgerError.invalid}
            for a in accounts {
                guard !a.alias.isEmpty, a.library.count<=10000, a.library.allSatisfy(\.valid),
                      Set(a.library.map(\.id)).count==a.library.count,
                      (a.steamCartTitles?.count ?? 0)<=500,
                      (a.steamCartTitles ?? []).allSatisfy({!$0.isEmpty && $0.count<=300}),
                      (a.steamWishlistIDs?.count ?? 0)<=50000,
                      (a.steamWishlistIDs ?? []).allSatisfy({(1...Int(UInt32.max)).contains($0)}),
                      (a.catalogueChecks?.count ?? 0)<=10000,
                      a.declaredRegion==nil || BrowserProfile.regions.contains(a.declaredRegion ?? ""),
                      a.publicPlayerID==nil || (a.site == .gog && a.publicPlayerID?.range(of:"^[1-9][0-9]{0,19}$",options:.regularExpression) != nil),
                      (a.catalogueChecks ?? [:]).values.allSatisfy({$0.title.count<=300 && $0.checkedAt.timeIntervalSince1970.isFinite})
                else {throw LedgerError.invalid}
            }
        }
    }
    let scope:String
    var directory:URL = .applicationSupportDirectory
    var file:URL {directory.appendingPathComponent("accounts-"+SHA256.hash(data:Data(scope.utf8)).map{String(format:"%02x",$0)}.joined()+".json")}
    func read() throws -> Book {try Self.decode(Data(contentsOf:file))}
    static func decode(_ bytes:Data) throws -> Book {
        let book=try JSONDecoder().decode(Book.self,from:bytes)
        try book.validate()
        return book
    }
    func load(defaults:UserDefaults = .standard) throws -> Book {
        do {return try read()} catch let failure as NSError where failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError {}
        let key="site.profiles.v1."+scope
        var profiles=try defaults.data(forKey:key).map{try JSONDecoder().decode([BrowserProfile].self,from:$0)} ?? []
        for (site,prefix) in [(LibrarySite.psn,"psn.id."),(.xbox,"xbox.id.")] {
            if let player=defaults.string(forKey:prefix+scope),!player.isEmpty {
                profiles.append(BrowserProfile(site:site,alias:site.rawValue+"1",id:UUID(),externalID:player))
            }
        }
        let book=Book(version:1,revision:0,accounts:profiles)
        try write(book)
        let loaded=try read()
        defaults.removeObject(forKey:key)
        for prefix in ["psn.id.","xbox.id."] {defaults.removeObject(forKey:prefix+scope)}
        return loaded
    }
    func commit(_ profiles:[BrowserProfile],at revision:Int) throws -> Int {
        let current=try read()
        guard current.revision==revision else {throw LedgerError.stale}
        let next=Book(version:1,revision:revision+1,accounts:profiles)
        try write(next)
        return next.revision
    }
    static func encode(_ book:Book) throws -> Data {
        try book.validate()
        return try JSONEncoder().encode(book)
    }
    private func write(_ book:Book) throws {
        let data=try Self.encode(book)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        #if os(iOS)
        try data.write(to:file,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:file,options:.atomic)
        #endif
    }
}

// The account screen owns the work. Pull-to-refresh bypasses the normal
// interval, but never refreshes a profile without the player's opt-in.
extension BrowserProfile {
    var hasPublicRefresh:Bool {
        guard let owner=externalID,owner.rangeOfCharacter(from:.controlCharacters)==nil else {return false}
        if site == .gog {return owner != "." && owner != ".." && owner.range(of:"^[\\p{L}\\p{N}_.-]{1,100}$",options:.regularExpression) != nil}
        return site == .steam && owner.range(of:"^(profiles/[0-9]{17}|id/[A-Za-z0-9_-]{1,64})$",options:.regularExpression) != nil
    }
    func steamRefreshDue(now:Date,manual:Bool) -> Bool {
        site == .steam && publicRefreshDue(now:now,manual:manual)
    }
    var needsPublicIdentity:Bool {
        site == .gog && publicPlayerID?.range(of:"^[1-9][0-9]{0,19}$",options:.regularExpression)==nil
    }
    var hasPublicOptIn:Bool {automatic==true && (site == .steam || site == .gog)}
    var publicRefreshEnabled:Bool {
        hasPublicOptIn && hasPublicRefresh && !needsPublicIdentity && accessIssue?.requiresConfirmation != true
    }
    func publicRefreshDue(now:Date,manual:Bool) -> Bool {
        guard publicRefreshEnabled else {return false}
        guard let lastAttempt else {return true}
        let elapsed=now.timeIntervalSince(lastAttempt)
        return elapsed<0 || elapsed >= (manual ? 10 : refreshInterval)
    }
    private var refreshInterval:TimeInterval {issue==nil ? 1800:300}
    enum PublicStatus:Equatable {
        case unavailable,needsConfirmation,off,paused,ready,waiting(Date)
    }
    func publicStatus(allowed:Bool,now:Date=Date())->PublicStatus {
        guard hasPublicRefresh else {return .unavailable}
        guard !needsPublicIdentity,accessIssue?.requiresConfirmation != true else {return .needsConfirmation}
        guard automatic==true else {return .off}
        guard allowed else {return .paused}
        if let lastAttempt,!publicRefreshDue(now:now,manual:false) {
            return .waiting(lastAttempt.addingTimeInterval(refreshInterval))
        }
        return .ready
    }
}


/// One foreground request, scoped to the ledger that granted it. Check
/// again after each suspension, before touching the journal or the preview.
struct GamePublicRequest {
    let account:BrowserProfile
    let revision:Int
    let owner:String

    init?(_ account:BrowserProfile,revision:Int,manual:Bool,now:Date) {
        guard account.publicRefreshDue(now:now,manual:manual),let owner=account.externalID else {return nil}
        self.account=account;self.revision=revision;self.owner=owner
    }

    func index(in book:AccountLedger.Book) throws -> Int {
        guard book.revision==revision,let index=book.accounts.firstIndex(where:{$0.id==account.id}) else {
            throw LedgerError.stale
        }
        let current=book.accounts[index]
        guard current.publicRefreshEnabled,current.site==account.site,current.alias==account.alias,
              current.externalID==owner,current.publicPlayerID==account.publicPlayerID,
              current.transferID==account.transferID,current.lastAttempt==account.lastAttempt,
              current.checked==account.checked else {throw LedgerError.stale}
        return index
    }

    /// Automatic checks only refresh observed, previously imported products.
    /// A stale total cannot lower a local observation. A direct user-initiated
    /// read remains available to apply provider corrections.
    func reconcile(_ reading:AccountReading,existing:[Session]) throws -> (BrowserProfile,AccountImport) {
        var next=reading.profile
        guard next.publicRefreshEnabled,next.id==account.id,next.site==account.site,next.alias==account.alias,next.externalID==owner,
              reading.observedOwner==owner,next.transferID==account.transferID,next.publicPlayerID==account.publicPlayerID else {throw LedgerError.identity}
        var minutes=[String:Int]()
        for game in account.library {
            if let value=game.minutes { minutes[game.id]=value }
        }
        for row in existing where row.kind=="library" && row.deleted != true &&
                row.platform==account.site.rawValue && row.account==account.alias {
            if let id=row.appId,let value=row.minutes {
                minutes[id]=max(minutes[id] ?? 0,value)
            }
        }
        let observed=Set(reading.rows.map(\.id))
        var held=0
        var library=next.library
        for index in library.indices {
            let id=library[index].id
            guard observed.contains(id),let known=minutes[id],let current=library[index].minutes,
                  let fields=next.observedFields?[id],fields.minutes,known>current else {continue}
            library[index].minutes=known
            next.observedFields?[id]=ObservedFields(minutes:false,artwork:fields.artwork)
            held+=1
        }
        if held>0 {
            next.games=library
            next.issue="\(held) 款游戏的公开时长较短，保留原值。请在账号页核对。"
        }
        let plan=next.importPlan(existing:existing,onlyKnown:true,observed:library.filter{observed.contains($0.id)})
        return (next,plan)
    }
}

/// Index catalogue links by platform, account and original product ID. No
/// title-based merging of ownership, no cross-platform playtime attribution.
struct CatalogueVersionIndex:Equatable {
    private struct Key:Hashable {let platform,account,product:String}
    private var matches=[Key:Int]()
    private var names=[Key:String]()
    private var records=[Key:Candidate]()
    func record(_ row:Session)->Candidate? {
        guard let product=row.appId,let alias=row.account else {return nil}
        return records[Key(platform:row.platform,account:alias,product:product)]
    }
    private var epicURLs=[Key:URL]()
    private var artwork=[Key:String]()
    private var customArt=Set<Key>()
    private var eligible=Set<Key>()
    func allowsCoverSearch(_ row:Session)->Bool {
        guard let product=row.appId,let alias=row.account else {return false}
        let key=Key(platform:row.platform,account:alias,product:product)
        return eligible.contains(key) && !customArt.contains(key) && records[key]?.title==row.title
    }
    func hasCustomCover(_ row:Session)->Bool {
        guard let product=row.appId,let alias=row.account else {return false}
        return customArt.contains(Key(platform:row.platform,account:alias,product:product))
    }
    init(_ profiles:[BrowserProfile]) {
        for profile in profiles {
            let checked=profile.checked
            for game in profile.library {
                let key=Key(platform:profile.site.rawValue,account:profile.alias,product:game.id)
                records[key]=game
                if profile.chosenCovers?.contains(game.id)==true {customArt.insert(key)}
                if profile.mayAutoMatchCatalogue,checked.contains(game.id),game.canMatchBaseGame {
                    eligible.insert(key)
                }
                if profile.site == .epic || profile.site == .gog,let id=game.catalogueID(for:profile.site) {
                    // GOG catalogue hints supply artwork only. Its explicit, scoped
                    // user link remains authoritative for details and ownership.
                    if profile.site == .epic {matches[key]=id}
                    artwork[key]=game.validatedSteamArtwork
                    if let title=game.steamMetadataTitle {names[key]=title}
                }
                if profile.site == .epic,let value=game.epicStoreURL,let url=Candidate.epicProductURL(value) {epicURLs[key]=url}
            }
        }
    }
    func displayTitle(_ row:Session)->String? {
        guard row.platform=="Epic",let product=row.appId else {return nil}
        return names[Key(platform:row.platform,account:row.account ?? "",product:product)]
    }
    func epicURL(_ row:Session)->URL? {
        guard row.platform=="Epic",let product=row.appId else {return nil}
        return epicURLs[Key(platform:row.platform,account:row.account ?? "",product:product)]
    }
    func steamArt(_ row:Session)->(Int,String?)? {
        guard let product=row.appId else {return nil}
        let hint=row.platform=="GOG" ? record(row)?.catalogueID(for:.gog):nil
        guard let id=steamID(row) ?? hint else {return nil}
        let key=Key(platform:row.platform,account:row.account ?? "",product:product)
        guard !customArt.contains(key) else {return nil}
        return (id,artwork[key])
    }
    func steamID(_ row:Session)->Int? {
        guard let product=row.appId else {return nil}
        if row.platform=="Steam" {return Candidate.steamProduct(product)}
        return matches[Key(platform:row.platform,account:row.account ?? "",product:product)]
    }
}
