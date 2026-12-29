import SwiftUI
import WebKit
import UIKit
import CryptoKit

private struct GameAutomaticRefreshKey:EnvironmentKey {
    static let defaultValue=true
}

extension EnvironmentValues {
    var gameAutomaticRefreshAllowed:Bool {
        get {self[GameAutomaticRefreshKey.self]}
        set {self[GameAutomaticRefreshKey.self]=newValue}
    }
}

struct GamePublicStore {
    let load:() throws -> AccountLedger.Book
    let commit:([BrowserProfile],Int) throws -> Int
    let read:() throws -> [Session]
    let save:([Session]) throws -> Void
    var gogAvailableAfter:()->Date? = {nil}
}

/// Serialize account reads across windows and stop the invisible Home poller
/// while account management is open. Editors are held weakly by the runner.
@MainActor final class GamePublicRunner {
    static let shared=GamePublicRunner(defaults:.standard)
    static let libraryChanged=Notification.Name("PlayLog.GamePublicLibraryChanged")
    static let publicOptInsRevoked=Notification.Name("PlayLog.GamePublicOptInsRevoked")
    final class Viewer {}
    struct Target:Equatable {
        let id:UUID
        let site:LibrarySite
        let alias:String
        let owner,player,transfer:String?
        init(_ profile:BrowserProfile) {
            id=profile.id;site=profile.site;alias=profile.alias
            owner=profile.externalID;player=profile.publicPlayerID;transfer=profile.transferID
        }
    }
    private struct Window {weak var viewer:Viewer?;let editing:Bool}
    private var windows=[Window]()
    private var token:UUID?
    private var current:Viewer?
    private var request:Task<AccountReading,Error>?

    // An interrupted revocation must not turn the prior ledger into consent
    // on the next poll. Only local UUIDs (or a single all-accounts flag)
    // survive a restart, never public IDs, credentials or provider details.
    private static let pendingKey="playlog.games.public.pendingRevocation.v1"
    private let defaults:UserDefaults?
    private var pending=Set<String>()
    init(defaults:UserDefaults?=nil) {
        self.defaults=defaults
        guard let raw=defaults?.object(forKey:Self.pendingKey) else {return}
        if let saved=raw as? [String],!saved.isEmpty,
           saved.allSatisfy({UUID(uuidString:$0)?.uuidString==$0}) {
            pending=Set(saved)
        } else {pending=["*"]}
    }
    private func savePending() {
        if pending.isEmpty {defaults?.removeObject(forKey:Self.pendingKey)}
        else {defaults?.set(pending.sorted(),forKey:Self.pendingKey)}
    }
    // A separate editor can finish removing a single local opt-in. Reading
    // the latest successful ledger is enough to retire that one hold without
    // asking the player to disable other accounts. Global holds are explicit.
    func acknowledgeClosures(in book:AccountLedger.Book) {
        guard !pending.isEmpty,!pending.contains("*") else {return}
        let enabled=Set(book.accounts.filter{$0.hasPublicOptIn}.map{$0.id.uuidString})
        guard !enabled.isSuperset(of:pending) else {return}
        pending.formIntersection(enabled)
        savePending()
    }
    var revocationPending:Bool {!pending.isEmpty}
    func held(_ id:UUID)->Bool {pending.contains("*") || pending.contains(id.uuidString)}

    struct Summary {
        var checked=0,updated=0,failed=0,paused=0
        var gogAvailableAfter:Date?
        var description:String {
            var summary="已检查 \(checked) 个账号 · 更新 \(updated) 款 · 待重试 \(failed) 个 · 暂停 \(paused) 个"
            if let date=gogAvailableAfter {
                if checked==0 {summary=""} else {summary+="\n"}
                summary+="GOG 可在 "+date.formatted(date:.abbreviated,time:.standard)+" 后重试"
            }
            return summary
        }
    }
    func register(_ viewer:Viewer,editing:Bool=false) {
        windows.removeAll{$0.viewer==nil || $0.viewer===viewer}
        windows.append(Window(viewer:viewer,editing:editing))
        if token != nil && (current==nil || editing) {stop(current)}
    }
    func unregister(_ viewer:Viewer) {
        windows.removeAll{$0.viewer==nil || $0.viewer===viewer}
        stop(viewer)
    }
    func stop(_ viewer:Viewer?) {
        guard current===viewer else {return}
        token=nil;current=nil;request?.cancel();request=nil
    }

    // Unlike stopping a single viewer, a revocation applies to all windows.
    // Cancel first, then use the latest ledger so unrelated edits are kept.
    func revokeAll(store:GamePublicStore) throws -> AccountLedger.Book {
        try revoke(nil,store:store)
    }
    func revoke(_ target:Target?,store:GamePublicStore) throws -> AccountLedger.Book {
        stop(current)
        let previous=pending
        if let target {
            if !pending.contains("*") {pending.insert(target.id.uuidString)}
        } else {pending=["*"]}
        savePending()
        defer {NotificationCenter.default.post(name:Self.publicOptInsRevoked,object:nil)}
        var book=try store.load()
        if let target {
            guard let account=book.accounts.first(where:{$0.id==target.id}),Target(account)==target else {
                pending=previous
                savePending()
                throw LedgerError.stale
            }
        }
        var changed=false
        for index in book.accounts.indices where book.accounts[index].hasPublicOptIn {
            guard target==nil || target?.id==book.accounts[index].id else {continue}
            book.accounts[index].automatic=false
            changed=true
        }
        if changed {book.revision=try store.commit(book.accounts,book.revision)}
        if let target {pending.remove(target.id.uuidString)}
        else {pending.removeAll()}
        savePending()
        return book
    }

    func run(viewer:Viewer?,manual:Bool,target:Target?=nil,store:GamePublicStore,active:()->Bool,
             progress:(BrowserProfile,Int,Int)->Void,
             published:()->Void={},
             fetch:@escaping @MainActor (BrowserProfile,String) async throws -> AccountReading) async throws -> Summary? {
        windows.removeAll{$0.viewer==nil}
        // A retained but inactive app or iPad scene must not block the other
        // window. A visible editor, however, owns its current ledger draft.
        guard token==nil,active(),!Task.isCancelled,!windows.contains(where:{$0.editing}),
              viewer==nil ? windows.isEmpty:windows.contains(where:{$0.viewer===viewer}) else {return nil}
        let id=UUID()
        token=id;current=viewer
        defer {if token==id {stop(viewer)}}
        func check() throws {
            guard token==id,active(),!Task.isCancelled else {throw CancellationError()}
        }
        let initial=try store.load()
        let now=Date()
        let selected:[BrowserProfile]
        if let target {
            guard manual,let account=initial.accounts.first(where:{$0.id==target.id}),Target(account)==target else {
                throw LedgerError.stale
            }
            selected=[account]
        } else {selected=initial.accounts}
        let due=selected.filter{!held($0.id) && $0.publicRefreshDue(now:now,manual:manual)}
        var result=Summary(),revision=initial.revision
        // A later cancellation or failed account acknowledgement cannot undo
        // a successful journal write. Notify all active windows exactly once.
        defer {if result.updated>0 {published()}}
        for (offset,profile) in due.enumerated() {
            try check()
            guard let scope=GamePublicRequest(profile,revision:revision,manual:manual,now:now) else {continue}
            if profile.site == .gog,let wait=store.gogAvailableAfter(),wait>Date() {
                result.gogAvailableAfter=wait
                continue
            }
            // Another window can revoke a later account during an earlier fetch.
            _=try scope.index(in:store.load())
            progress(profile,offset+1,due.count)
            let job=Task { @MainActor in
                try Task.checkCancellation()
                return try await fetch(profile,scope.owner)
            }
            request=job
            let response=await withTaskCancellationHandler(operation:{await job.result},onCancel:{job.cancel()})
            try check()
            request=nil
            var book=try store.load()
            let index=try scope.index(in:book)
            func persist(_ account:BrowserProfile) throws {
                book.accounts[index]=account
                revision=try store.commit(book.accounts,revision)
            }
            var next=profile
            var plan:AccountImport?
            do {
                let reading=try response.get()
                do {
                    let merged=try scope.reconcile(reading,existing:store.read())
                    next=merged.0
                    guard merged.1.conflicts==0 else {throw LedgerError.invalid}
                    plan=merged.1
                } catch LedgerError.identity {throw LedgerError.identity}
                catch {
                    next.issue="游戏库暂不可更新，请核对本机记录并重试。"
                    next.lastAttempt=Date()
                    result.failed+=1
                }
            } catch is CancellationError {throw CancellationError()}
            catch {
                let reason=ProfileAccess.reason(for:error)
                if profile.site == .gog {result.gogAvailableAfter=store.gogAvailableAfter()}
                if reason.requiresConfirmation {result.paused+=1} else {result.failed+=1}
                next.failed(reason,message:reason.requiresConfirmation
                    ? "自动更新已暂停，请手动核对账号后重新开启。"
                    : "公开游戏暂不可用，保留上次数据。")
            }
            try check()
            if let plan {
                if !plan.changes.isEmpty {
                    // Persist a retryable preview before the journal. A crash
                    // between saves cannot duplicate entries on the next run.
                    var pending=next
                    pending.issue="公开资料已读取，游戏库更新待核对。"
                    try persist(pending)
                    // Re-check the opt-in after saving a retryable preview.
                    let latest=try store.load()
                    guard latest.revision==revision,latest.accounts.indices.contains(index),!held(profile.id),
                          Target(latest.accounts[index])==Target(profile),
                          latest.accounts[index].publicRefreshEnabled else {throw LedgerError.stale}
                    try check()
                    do {try store.save(plan.changes)}
                    catch {result.failed+=1;result.checked+=1;continue}
                    result.updated+=plan.updated
                }
                next.acknowledge(plan)
            }
            try persist(next)
            result.checked+=1
        }
        return result
    }
}

extension GamePublicRunner {
    var localStore:GamePublicStore {
        let ledger=AccountLedger(scope:"local")
        return GamePublicStore(load:ledger.read,commit:{try ledger.commit($0,at:$1)},
                               read:LocalJournal.read,save:{_=try LocalJournal.save($0)},
                               gogAvailableAfter:{GOGPublic.cooldown(defaults:.standard)?.until})
    }
    func refresh(viewer:Viewer?=nil,manual:Bool=false,target:Target?=nil,active:()->Bool,
                 progress:(BrowserProfile,Int,Int)->Void={_,_,_ in}) async throws -> Summary? {
        let result=try await run(viewer:viewer,manual:manual,target:target,store:localStore,active:active,progress:progress,published:{
            NotificationCenter.default.post(name:Self.libraryChanged,object:nil)
            GameDiagnostics.shared.record(.publicLibraryUpdated)
        }) {profile,owner in
            if profile.site == .gog {return try await profile.publicGOGPreview(owner:owner)}
            return try await profile.publicSteamPreview(owner:owner)
        }
        if let result {
            if result.failed>0 {GameDiagnostics.shared.record(.accountReadFailed)}
            if result.paused>0 {GameDiagnostics.shared.record(.publicAccessPaused)}
        }
        return result
    }
}

struct GamePublicStatusLabel:View {
    let account:BrowserProfile
    @Environment(\.gameAutomaticRefreshAllowed) private var allowed
    var body:some View {
        if account.hasPublicOptIn,GamePublicRunner.shared.held(account.id) {
            Label("关闭设置待重试，检查已暂停",systemImage:"pause.circle")
        } else if allowed,account.site == .gog,account.publicRefreshEnabled,
           let delay=GOGPublic.cooldown(defaults:.standard) {
            Label("GOG 暂停至 "+delay.until.formatted(date:.abbreviated,time:.standard),systemImage:"clock")
                .accessibilityIdentifier("accounts.public.gogDelay")
        } else {
            switch account.publicStatus(allowed:allowed) {
            case .unavailable: EmptyView()
            case .needsConfirmation: Label("需手动核对账号",systemImage:"lock.circle").foregroundStyle(.orange)
            case .off: Text("已关闭自动更新")
            case .paused: Label("自动检查已暂停",systemImage:"pause.circle")
            case .ready: Text("等待前台检查")
            case .waiting(let date):
                Text("下次检查不早于 \(date.formatted(date:.omitted,time:.shortened))")
            }
        }
    }
}

struct StoreBrowser: UIViewRepresentable {
    let browser: WKWebView
    @Binding var error: String
    final class Delegate:NSObject, WKNavigationDelegate, WKUIDelegate {
        let error:Binding<String>
        init(_ error:Binding<String>) {self.error=error}
        func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,
                     for action:WKNavigationAction,windowFeatures:WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, action.request.url?.scheme=="https" {webView.load(action.request)}
            return nil
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError failure:Error) {
            if (failure as NSError).code != NSURLErrorCancelled {error.wrappedValue="网页登录未加载，请检查网络后刷新。"}
        }
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
            error.wrappedValue="网页已中断，请刷新后继续。"
        }
    }
    func makeCoordinator() -> Delegate { Delegate($error) }
    func makeUIView(context:Context) -> WKWebView {
        browser.navigationDelegate=context.coordinator
        browser.uiDelegate=context.coordinator
        return browser
    }
    func updateUIView(_ view:WKWebView,context:Context) {}
}

struct LoginSheet: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.gameAutomaticRefreshAllowed) private var automaticAllowed
    @State private var autoReading=false
    let isCurrent:()->Bool
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @State private var profile:BrowserProfile
    let save:(BrowserProfile)->Bool
    private var store: String { profile.site.rawValue }
    let base: URL?
    let key: String
    @Environment(\.dismiss) private var dismiss
    @State private var browser: WKWebView
    init(profile:BrowserProfile,base:URL?,key:String,isCurrent:@escaping ()->Bool,save:@escaping (BrowserProfile)->Bool) {
        self.isCurrent=isCurrent
        _profile=State(initialValue:profile); self.base=base;self.key=key;self.save=save
        _browser=State(initialValue:profile.makeBrowser())
    }
    @State private var items = [Candidate]()
    @State private var selected = Set<String>()
    @State private var alias = "主账号"
    @State private var busy = false
    @State private var sending = false
    @State private var readPage=0
    @State private var readCount=0
    @State private var reportedTotal=0
    @State private var observedCovers=0
    @State private var error = ""
    @State private var address = ""
    @State private var pageURL = ""
    @State private var loadTicket = UUID()
    @State private var importResult = ""
    @State private var expectedCount:Int?
    @State private var showItems = false
    @State private var browsingMore = false
    @State private var observed = Set<String>()
    @State private var showRetained = false
    private struct IdentityReview {
        let reading:AccountReading
        let target:URL?
        let ticket:UUID
        let automatic:Bool
    }
    @State private var identityReview:IdentityReview?
    @State private var askingIdentity=false
    @State private var identityDeclined=false

    private var accountPage: Bool { profile.site.accepts(browser.url) }
    @MainActor private func stopReading() async {
        guard busy,!sending else {return}
        loadTicket=UUID();browsingMore=true
        error="已停止读取，保留现有游戏。"
        _ = try? await browser.callAsyncJavaScript(
            "if(globalThis.playlogReadState)globalThis.playlogReadState.cancelled=true;return true",
            arguments:[:],in:nil,contentWorld:.defaultClient)
    }
    private func visitLibrary() {
        error="";browsingMore=false
        if let url=profile.page { browser.load(URLRequest(url:url,timeoutInterval:15)) }
    }

    @MainActor func read(automatic: Bool = false) async {
        guard !Task.isCancelled,phase == .active,!busy,identityReview==nil,accountPage,
              (!automatic || ((automaticAllowed || automaticLocal) && !identityDeclined && items.isEmpty &&
                              (automaticLocal || profile.accessIssue?.requiresConfirmation != true))) else {return}
        guard isCurrent() else {error="账号已变动，请重新进入。";identityDeclined=true;return}
        let target=browser.url,ticket=loadTicket
        autoReading=automatic
        readPage=0;readCount=0;reportedTotal=0;busy = true
        defer { busy=false;autoReading=false }
        do {
            let reading=try await profile.preview(in:browser)
            guard browser.url==target,accountPage,loadTicket==ticket,!Task.isCancelled,phase == .active,
                  !automatic || automaticAllowed || automaticLocal else {return}
            guard isCurrent() else {error="读取期间账号已变动，保留本机修改。";identityDeclined=true;return}
            if let total=reading.expected,reading.rows.count<total {
                self.error="仅收到 \(reading.rows.count) / \(total) 项，平台没有返回完整记录，已保留原数据。"
                return
            }
            if reading.changedName {
                identityReview=IdentityReview(reading:reading,target:target,ticket:ticket,automatic:automatic)
                askingIdentity=true
                return
            }
            identityDeclined=false
            applyReading(reading)
        } catch {
            guard !Task.isCancelled,loadTicket==ticket,phase == .active,
                  browser.url==target,accountPage,!automatic || automaticAllowed || automaticLocal,isCurrent() else {return}
            let message:String
            let reason:ProfileAccess
            switch error {
            case ProfileReadIssue.signIn:
                reason = .signIn
                message="平台要求重新登录。此账号的预览和游戏库已保留。"
            case LedgerError.identity: reason = .differentPlayer; message="与此前的玩家 ID 不同，请使用另一个账号入口。"
            case ProfileReadIssue.privateProfile: reason = .privateProfile; message="公开游戏不可读取，请检查账户隐私。保留上次结果。"
            case ProfileReadIssue.empty: reason = .noResults; message="未识别到可读取的游戏，请确认已进入游戏列表。保留上次结果。"
            default: reason = .unavailable; message="网页暂时无法读取，请稍后重试。未覆盖已保存的游戏。"
            }
            profile.failed(reason,message:message)
            if reason.requiresConfirmation {identityDeclined=true}
            if !save(profile) {self.error="账号状态写入失败。"}
            else if reason.requiresConfirmation || !automatic || automaticLocal || profile.site.console || error is LedgerError {self.error=message}
        }
    }

    @MainActor private func applyReading(_ reading:AccountReading) {
        var updated=reading.profile
        guard save(updated) else {self.error="无法保存账号预览，请重新进入账号页。";return}
        profile=updated;items=updated.library;selected=updated.checked
        observed=Set(reading.rows.map(\.id));showRetained=false
        observedCovers=reading.rows.filter { !$0.cover.isEmpty }.count
        error="";expectedCount=reading.expected;importResult=""
        // The player opened this account to import. Save only the currently
        // observed selection; never include retained rows from an old read.
        // PSN/Xbox routes have already checked the explicit player ID.
        // Switch purchase pages lack a reliable player ID; retain confirmation.
        if base==nil && updated.site != .nintendo {
            do {
                let plan=reading.automaticPlan(existing:try LocalJournal.read())
                // importPlan excludes tombstones and collisions before producing
                // changes. They must not block unrelated newly observed games.
                if !plan.changes.isEmpty {_ = try LocalJournal.save(plan.rowsForSave())}
                updated.acknowledge(plan)
                if save(updated) {
                    profile=updated
                    importResult="已自动入库 \(plan.inserted) 项 · 更新 \(plan.updated) 项"
                    if plan.conflicts>0 {self.error="另有 \(plan.conflicts) 项与删除记录或重复 ID 冲突，已跳过。"}
                } else {self.error="游戏已更新，未能保存入库状态。"}
            } catch {
                GameDiagnostics.shared.record(.accountImportFailed)
                self.error="已保存预览，游戏库暂时无法更新。"
            }
        }
    }

    private var identityMessage:String {
        let oldName=profile.remoteName ?? "未知"
        let newName=identityReview?.reading.profile.remoteName ?? "未知"
        return "此前为 \(oldName)，本次为 \(newName)。若已换号，请取消并新建账号；昵称不能证明玩家身份。"
    }

    @MainActor private func reviewIdentity(accepted:Bool) {
        guard let review=identityReview else {return}
        identityReview=nil
        // Cancel suppresses automatic retry until a user explicitly reads again.
        identityDeclined=true
        guard accepted,phase == .active,browser.url==review.target,accountPage,loadTicket==review.ticket,
              (!review.automatic || automaticAllowed || automaticLocal),isCurrent() else {
            error="未确认网页玩家。保留原账号和游戏，请核对后重新读取或另建账号。";return
        }
        identityDeclined=false
        applyReading(review.reading)
    }

    private func continueReading() {
        var copy=profile
        copy.selectedIDs=selected
        guard save(copy) else {error="暂时无法保存勾选，请重试。";return}
        profile=copy;browsingMore=true;items=[];selected=[];observed=[]
    }

    private var selectionList:some View {
        let visible=items.filter {observed.contains($0.id) != showRetained}
        let ids=Set(visible.map(\.id))
        let all=ids.isSubset(of:selected)
        return NavigationLink {
            List {
            if items.count>observed.count {
                Picker("查看范围",selection:$showRetained) {
                    Text("本次 \(observed.count)").tag(false)
                    Text("历史保留 \(items.count-observed.count)").tag(true)
                }.pickerStyle(.segmented)
            }
            Button(all ? "取消选择当前页":"选择当前页") {
                if all {selected.subtract(ids)} else {selected.formUnion(ids)}
            }
            ForEach(visible) { game in
                Button {
                    if !selected.insert(game.id).inserted {selected.remove(game.id)}
                } label:{
                    HStack {
                        game.artwork(profile.site).frame(width:90,height:46).clipShape(.rect(cornerRadius:7))
                        Text(game.title).lineLimit(2)
                        Spacer()
                        Image(systemName:selected.contains(game.id) ? "checkmark.circle.fill":"circle")
                    }
                }.accessibilityValue(selected.contains(game.id) ? "已选择":"未选择")
            }
            }.navigationTitle("高级：核对游戏").navigationBarTitleDisplayMode(.inline)
        } label: { Text("高级：核对游戏 · \(selected.count) 项") }
    }

    @MainActor func send() async {
        guard !busy,phase == .active,!selected.isEmpty,!alias.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        guard isCurrent() else {error="账号已变化，未提交。请重新进入。";return}
        let ticket=loadTicket
        busy = true;sending = true
        defer { busy = false;sending = false }
        let account = alias.trimmingCharacters(in:.whitespacesAndNewlines)
        profile.selectedIDs=selected
        guard save(profile) else {error="账号状态写入失败";return}
        do {
            guard let base else {
                let plan=profile.importPlan(existing:try LocalJournal.read())
                guard plan.conflicts==0 else {error="同一游戏有多条记录，请先核对本机游戏库。";return}
                if !plan.changes.isEmpty {_ = try LocalJournal.save(plan.rowsForSave())}
                profile.acknowledge(plan)
                if save(profile) {dismiss()} else {error="游戏已保存，但账号状态写入失败。"}
                return
            }
            guard profile.site == .epic || profile.site == .gog else {throw LedgerError.invalid}
            var req = URLRequest(url:base.appending(path:"library/snapshot"),timeoutInterval:60)
            req.httpMethod = "POST"
            req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            let games = items.filter { selected.contains($0.id) }.map {
                ["title":$0.title,"appId":$0.appId,"cover":$0.cover,"platform":store]
            }
            req.httpBody = try JSONSerialization.data(withJSONObject:["source":"web-login","account":account,"games":games])
            try Archive.protectVerified(&req,archive,proof)
            let (_,response) = try await URLSession.shared.data(for:req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            guard !Task.isCancelled,phase == .active,loadTicket==ticket,isCurrent() else {
                error="提交后账号或页面变动，请返回核对服务器导入来源。"
                return
            }
            profile.lastImport=Date();_ = save(profile);dismiss()
        } catch { self.error = base == nil ? "本机保存失败，请稍后重试。" : "未确认同步结果。可安全重试，原有游戏及记录不会被清空。" }
    }

    private var automaticLocal:Bool {base==nil && (profile.site == .epic || profile.site == .gog)}
    private var webContent:some View {
        VStack {
            HStack {
                PlatformMark(site:profile.site,size:16).foregroundStyle(profile.site.ink)
                Text(store).bold()
                Text(address).lineLimit(1).foregroundStyle(.secondary)
            }.font(PlayLogUI.secondaryFont)
            if let other=LibrarySite.allCases.first(where:{$0 != profile.site && $0.accepts(browser.url)}) {
                Text("当前页面属于 "+other.rawValue+"，不能读入 "+store+"。请返回该平台游戏库。")
                    .font(PlayLogUI.secondaryFont).foregroundStyle(.orange)
            }
            StoreBrowser(browser:browser,error:$error)
            if !automaticLocal {
            Text(automaticAllowed && profile.accessIssue?.requiresConfirmation != true
                 ? profile.site.hint:"自动检查已暂停，可点“读取游戏”。")
                .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
            if profile.page != nil {
                HStack {
                    Button(profile.site.console ? "返回平台主页" : "返回 "+store+" 游戏库") {visitLibrary()}.disabled(busy)
                    Button(busy ? "读取中…" : "读取游戏") {Task{await read()}}
                        .disabled(!accountPage || busy)
                }.buttonStyle(.bordered)
            }
            }
        }
    }

    private var importedCountText:String {
        let count="\(observed.count) 项"
        guard let expectedCount else {return count}
        return count+" / \(expectedCount)"
    }
    @ViewBuilder private var readSummary:some View {
        LabeledContent("账号",value:alias)
        if let name=profile.remoteName {LabeledContent("页面昵称",value:name)}
        if profile.site == .epic || profile.site == .gog {
            Text("请确认网页中的玩家属于这个账号。切换玩家时请另建账号，以免合并游戏。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        LabeledContent("本次读取",value:importedCountText)
        if !importResult.isEmpty {
            Label(importResult,systemImage:"checkmark.circle.fill").foregroundStyle(.green)
        }
        if let expectedCount,observed.count<expectedCount {
            ProgressView(value:Double(observed.count),total:Double(expectedCount)).tint(.orange)
            Label("尚未读全，已保留上次记录",systemImage:"exclamationmark.circle").foregroundStyle(.orange)
        }
        if items.count>observed.count {
            LabeledContent("本次未显示，已保留",value:"\(items.count-observed.count) 项")
            Text("已选数量包含历史勾选，可在下方分开核对。").font(PlayLogUI.secondaryFont)
        }
    }
    @ViewBuilder private var readingActions:some View {
        LabeledContent("本次含封面地址",value:"\(observedCovers) / \(observed.count) 项")
        if profile.site == .epic {
            Text("按商品去重，匹配后优先显示 Steam 封面。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }else{
            Button("返回账号网页",action:continueReading).buttonStyle(.bordered)
        }
        if importResult.isEmpty {
            Text("请确认账号后保存。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }
        if profile.site == .epic {
            Text("已识别的 DLC 与其他商品保存在账号的独立列表。无法分类的订单保留 Epic 原始来源。")
                .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
        }
        selectionList
    }
    private var resultContent:some View {
        VStack {
            List {
                Section {
                    readSummary
                    readingActions
                }
            }
            if importResult.isEmpty {
                Button("加入游戏库 · "+String(selected.count)) {Task{await send()}}
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty || alias.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }else{
                Button("完成"){dismiss()}.buttonStyle(.borderedProminent)
            }
        }
    }
    private var progressText:String {
        if sending {return "已核对 \(selected.count) 项"}
        if reportedTotal>0 {return "已读取 \(readCount) / \(reportedTotal) 项"}
        if readPage>0 {return "第 \(readPage) 页 · 已读取 \(readCount) 项"}
        return "正在读取游戏条目"
    }
    @ViewBuilder private var busyOverlay:some View {
        if busy {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(alignment:.leading,spacing:15) {
                    HStack {ProgressView();Text("更新 "+store+" 账号").font(PlayLogUI.sectionTitle)}
                    Divider()
                    Label("已进入平台页面",systemImage:"checkmark.circle.fill")
                    Label(progressText,systemImage:sending ? "checkmark.circle.fill":"arrow.triangle.2.circlepath")
                    Label(sending ? "正在写入游戏库":"等待读取完成后保存预览",systemImage:sending ? "tray.and.arrow.down":"clock").foregroundStyle(.secondary)
                    if reportedTotal>0 && !sending {
                        ProgressView(value:Double(min(readCount,reportedTotal)),total:Double(reportedTotal))
                    } else { ProgressView().progressViewStyle(.linear) }
                    if !sending {Button("停止读取"){Task{await stopReading()}}.buttonStyle(.bordered).frame(minHeight:PlayLogUI.touchTarget)}
                }.font(PlayLogUI.bodyFont).padding(PlayLogUI.section).frame(maxWidth:320)
                 .background(.regularMaterial,in:.rect(cornerRadius:PlayLogUI.featureRadius)).padding()
            }
        }
    }
    private var sheetContent:some View {
        VStack {
            if automaticLocal {
                ZStack {
                    webContent.allowsHitTesting(!busy && items.isEmpty)
                    if busy || !items.isEmpty || !error.isEmpty {
                        VStack(spacing:24) {
                            PlatformMark(site:profile.site,size:40)
                            Text(!error.isEmpty ? "读取失败":(busy ? "正在读取 "+store:"读取完成")).font(PlayLogUI.pageTitle)
                            if busy {
                                Text(progressText).monospacedDigit()
                                if reportedTotal>0 {ProgressView(value:min(1,Double(readCount)/Double(reportedTotal)))}
                                else {ProgressView().progressViewStyle(.linear)}
                                Button("取消"){Task{await stopReading();dismiss()}}.buttonStyle(.glass)
                            } else if !error.isEmpty {
                                Text(error).font(.callout).foregroundStyle(.orange)
                                HStack {
                                    Button("返回"){dismiss()}.buttonStyle(.glass)
                                    Button("重试"){identityDeclined=false;items=[];visitLibrary()}.buttonStyle(.glassProminent)
                                }
                            } else {
                                Text(importedCountText).font(.headline.monospacedDigit())
                                Text(importResult).foregroundStyle(.secondary)
                                Button("完成"){dismiss()}.buttonStyle(.glassProminent)
                            }
                        }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(Color(red:0.055,green:0.086,blue:0.14).ignoresSafeArea()).environment(\.colorScheme,.dark)
                    }
                }
            } else if items.isEmpty {webContent}else{resultContent}
            if !automaticLocal && !error.isEmpty {Text(error).font(.footnote).foregroundStyle(.red)}
        }.overlay{if !automaticLocal {busyOverlay}}
    }

    @MainActor private func monitorReadProgress() async {
        guard busy,!sending else {return}
        while !Task.isCancelled && busy && accountPage {
            do {try await Task.sleep(for:.milliseconds(400))} catch {return}
            guard busy,!sending,accountPage else {return}
            let status="return [globalThis.playlogReadState?.page ?? 0,globalThis.playlogReadState?.count ?? 0,globalThis.playlogReadState?.expected ?? 0]"
            if let pair=try? await browser.callAsyncJavaScript(status,arguments:[:],in:nil,contentWorld:.defaultClient) as? [Int],pair.count==3 {
                readPage=pair[0];readCount=pair[1];reportedTotal=pair[2]
            }
        }
    }
    private func invalidateReading(automaticOnly:Bool) {
        guard !automaticOnly || autoReading || identityReview?.automatic==true else {return}
        loadTicket=UUID()
        if identityReview != nil {
            identityReview=nil;askingIdentity=false;identityDeclined=true
            error="已取消上次身份核对，请手动重新读取。"
        }
        if busy && !sending {
            error="页面已暂停，未写入本次读取结果。"
            let browser=browser
            Task { @MainActor in
                _ = try? await browser.callAsyncJavaScript(
                    "if(globalThis.playlogReadState)globalThis.playlogReadState.cancelled=true;return true",
                    arguments:[:],in:nil,contentWorld:.defaultClient)
            }
        }
    }
    private func observeURL(_ url:URL?) {
        address=url?.host ?? ""
        let next=url?.absoluteString ?? ""
        if pageURL != next {pageURL=next;loadTicket=UUID()}
    }
    private func observeLoading(_ loading:Bool) {
        if phase == .active && automaticAllowed && !browsingMore && !profile.site.console && profile.site != .steam && !loading && accountPage && items.isEmpty && !busy {
            Task {await read(automatic:true)}
        }
    }
    @MainActor private func readWhenReady() async {
        // A SPA can arrive at the account page before its session is ready.
        guard phase == .active,automaticAllowed || automaticLocal,accountPage,!browsingMore,profile.site != .nintendo,
              automaticLocal || profile.accessIssue?.requiresConfirmation != true else {return}
        if profile.site.console && browser.url?.lastPathComponent.lowercased() != profile.externalID?.lowercased() {return}
        let ticket=loadTicket
        var attempts=0
        for _ in 0..<6 {
            do {try await Task.sleep(for:.seconds(2))} catch {return}
            guard !Task.isCancelled,!browsingMore,loadTicket==ticket,accountPage,items.isEmpty,
                  identityReview==nil,!identityDeclined else {return}
            if !busy && !browser.isLoading {
                attempts+=1
                await read(automatic:true)
            }
            if automaticLocal && !error.isEmpty {return}
            if profile.accessIssue == .signIn {return}
            if profile.site == .steam,attempts>=4,items.isEmpty,!busy {
                if profile.accessIssue == .noResults || profile.accessIssue == .unavailable {
                    error="未能读取当前 Steam 游戏列表，已保留旧数据。请确认列表加载完成后手动重试。"
                    return
                }
            }
        }
        if !browsingMore,loadTicket==ticket,items.isEmpty,!busy,identityReview==nil,error.isEmpty {error="未读取到游戏。可重新读取，或确认网页登录已完成。"}
    }
    var body:some View {
        NavigationStack {
            sheetContent
            .task(id:busy) {await monitorReadProgress()}
            .navigationTitle(profile.alias+" · "+store).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("关闭") { loadTicket=UUID();dismiss() }.disabled(sending) }
                ToolbarItem(placement:.primaryAction) {
                    if items.isEmpty {
                        Button { visitLibrary() } label: { Label("刷新账号页",systemImage:"arrow.clockwise") }.disabled(busy)
                    }
                }
            }
            .onReceive(browser.publisher(for:\.url)) {observeURL($0)}
            .onReceive(browser.publisher(for:\.isLoading,options:[.new])) {observeLoading($0)}
            .task(id:[pageURL,String(automaticAllowed),String(phase == .active)]) {await readWhenReady()}
            .onChange(of:phase) {_,new in
                if new != .active {invalidateReading(automaticOnly:false)}
            }
            .onChange(of:automaticAllowed) {_,allowed in
                if !allowed && !automaticLocal {invalidateReading(automaticOnly:true)}
            }
            .onAppear {
                alias = profile.alias
                if browser.url == nil { visitLibrary() }
            }
        }
        .preferredColorScheme(automaticLocal ? .dark:nil)
        .alert("网页昵称发生变化",isPresented:$askingIdentity) {
            Button("确认仍是同一玩家"){reviewIdentity(accepted:true)}
            Button("取消，保留原账号",role:.cancel){reviewIdentity(accepted:false)}
        } message: {
            Text(identityMessage)
        }
        .interactiveDismissDisabled(sending)
         .onDisappear {
            loadTicket=UUID();identityReview=nil;browser.stopLoading()
            if !items.isEmpty && !sending && profile.selectedIDs != selected {profile.selectedIDs=selected;_ = save(profile)}
         }
    }
}

struct SteamLink: Decodable, Identifiable {
    let uid: String
    let synced, attempted, games, failed, automatic: Int
    let name, avatar: String?
    let profileChecked: Int?
    var id: String { uid }
}

struct ImportedLibrary: Decodable, Identifiable {
    let platform, account, source: String
    let synced, games: Int
    var profile:String?
    var id: [String] { [platform,account,source] }

    // Only a fingerprint of this snapshot is saved. No account names in preferences.
    func visibilityKey(scope:String) -> String {
        // Local timestamps belong to the login being removed. The journal
        // retains its rows after that login (and its lastImport date) is gone.
        let stamp=source=="local" ? 0 : synced
        let parts=[scope]+id+[String(stamp),String(games)]
        let input=parts.map{String($0.utf8.count)+":"+$0}.joined()
        return Data(SHA256.hash(data:Data(input.utf8))).base64EncodedString()
    }

    var displayType:String {
        switch source {
        case "heroic":return "电脑游戏库"
        case "local":return "本机入库"
        case "gog-public":return "GOG 公开资料"
        case "web-login":return "网页登录读取"
        default:return source.isEmpty ? "未提供":source
        }
    }
}

/// The presentation owns its account and initial screen together. Selecting a
/// second platform cannot inherit the previous sheet's web flag or web view.
struct AccountRoute: Identifiable {
    enum Start { case profile, login, publicSteam, publicGOG }
    let profile: BrowserProfile
    let start: Start
    var id: UUID { profile.id }
    // Console accounts start at their native profile, where users can choose
    // manual entry or explicitly open the platform's webpage.
    var startWeb: Bool { start == .login && !profile.site.console }

    init(_ profile: BrowserProfile, start: Start = .profile) {
        self.profile = profile
        self.start = start
    }

    static func existing(in profiles:[BrowserProfile], site:LibrarySite, alias:String) -> BrowserProfile? {
        profiles.first { $0.site == site && $0.alias == alias }
    }

    func matches(_ value: BrowserProfile) -> Bool {
        value.id == id && value.site == profile.site && value.alias == profile.alias
    }
}

struct Accounts: View {
    @Environment(\.playlogArchive) private var archive
    @Environment(\.playlogProof) private var proof
    @State private var links = [SteamLink]()
    @State private var imported = [ImportedLibrary]()
    @State private var importError = false
    @State private var gogSheet=false
    @State private var gogInput=""
    @State private var gogBusy=false

    @MainActor private func importPublicGOG(_ input:String) async {
        guard let base,let owner=GOGPublic.username(input),!gogBusy else {message="请输入 GOG 公开用户名或主页链接。";return}
        gogBusy=true
        defer {gogBusy=false}
        let pinned=archive,startedScope=scope
        do {
            var request=URLRequest(url:base.appending(path:"gog/public/import"),timeoutInterval:110)
            request.httpMethod="POST"
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody=try JSONEncoder().encode(["profile":owner])
            try Archive.protectVerified(&request,archive,proof)
            let (data,response)=try await URLSession.shared.data(for:request)
            guard !Task.isCancelled,scope==startedScope,archive==pinned else {return}
            guard let http=response as? HTTPURLResponse,http.statusCode==200 else {throw SyncProblem.rejected}
            struct Receipt:Decodable {let games,withMinutes:Int}
            let receipt=try JSONDecoder().decode(Receipt.self,from:data)
            message="GOG 已同步 \(receipt.games) 款，\(receipt.withMinutes) 款提供时长。"
            gogSheet=false
            await fetchImports();await reload()
        } catch {
            guard !Task.isCancelled,scope==startedScope,archive==pinned else {return}
            message="GOG 未确认更新。请检查公开游戏、网络及服务器版本后重试；原记录保留。"
        }
    }
    @State private var route: AccountRoute?
    @State private var browsers: [BrowserProfile] = []
    @State private var forgetting: BrowserProfile?
    private var scope: String { base == nil ? "local" : (archive ?? "unverified") }
    private var ledger:AccountLedger {AccountLedger(scope:scope)}
    @State private var revision:Int?
    @State private var loadedScope:String?
    @State private var refreshingID:UUID?
    @State private var refreshToken=UUID()
    @State private var refreshViewer=GamePublicRunner.Viewer()
    @State private var manualRefresh=false
    @State private var confirmingPublicRevocation=false
    @State private var selectedRevocation:GamePublicRunner.Target?
    @State private var pendingRevocation=false
    @ViewBuilder private var publicRefreshActions:some View {
        let eligible=browsers.filter{$0.publicRefreshEnabled && !GamePublicRunner.shared.held($0.id)}
        if !eligible.isEmpty {
            Button {Task {await refreshPublic(manual:true)}} label:{
                Label("检查已授权账号",systemImage:"arrow.clockwise.circle")
            }.accessibilityIdentifier("accounts.public.refresh")
        }
        if eligible.count>1 {
            Menu {
                ForEach(eligible) {account in
                    let target=GamePublicRunner.Target(account)
                    Button(account.site.rawValue+" · "+account.alias) {
                        Task {await refreshPublic(manual:true,target:target)}
                    }
                }
            } label:{
                Label("仅检查一个账号",systemImage:"person.crop.circle")
            }.accessibilityIdentifier("accounts.public.choose")
        }
    }
    @ViewBuilder private var revocationActions:some View {
        let authorized=browsers.filter(\.hasPublicOptIn)
        if pendingRevocation {
            Label("上次关闭未确认。相关账号已暂停检查，请重新关闭。",systemImage:"exclamationmark.triangle")
                .font(PlayLogUI.bodyFont).accessibilityIdentifier("accounts.public.pendingRevocation")
        }
        if authorized.count>1 {
            Menu {
                ForEach(authorized) {account in
                    Button(account.site.rawValue+" · "+account.alias) {
                        selectedRevocation=GamePublicRunner.Target(account)
                    }
                }
            } label:{
                Label("仅关闭一个账号的自动更新",systemImage:"person.crop.circle.badge.minus")
            }
            .disabled(revision==nil)
            .accessibilityIdentifier("accounts.public.chooseRevocation")
            .confirmationDialog("关闭这个账号的自动更新？",
                isPresented:Binding(get:{selectedRevocation != nil},set:{if !$0 {selectedRevocation=nil}}),
                titleVisibility:.visible,presenting:selectedRevocation) {target in
                Button("关闭自动更新",role:.destructive) {revokePublicRefresh(target)}
                Button("取消",role:.cancel) {}
            } message:{target in
                Text(target.site.rawValue+" · "+target.alias+"\n保留账号和游戏记录，其他账号的授权不变。")
            }
        }
    }
    private func revokePublicRefresh(_ target:GamePublicRunner.Target?=nil) {
        guard base==nil,scene == .active,route==nil else {return}
        stopRefresh()
        let runner=GamePublicRunner.shared
        do {
            let book=try runner.revoke(target,store:runner.localStore)
            loadedScope=scope;revision=book.revision;browsers=book.accounts
            pendingRevocation=runner.revocationPending
            progress=target.map{"已关闭 "+$0.alias+" 的自动更新"} ?? "已关闭所有公开游戏自动更新"
        } catch {
            readProfiles()
            message="未能保存关闭设置，请重新核对账号。"
        }
    }
    @Environment(\.gameAutomaticRefreshAllowed) private var automaticAllowed
    private var automaticPolling:Bool {
        initialPlayer==nil && automaticAllowed && scene == .active && base==nil && route==nil && loadedScope==scope && revision != nil
    }
    @discardableResult private func persist(_ profiles:[BrowserProfile]) -> Bool {
        guard let revision,loadedScope==scope else {return false}
        do {
            self.revision=try ledger.commit(profiles,at:revision)
            browsers=profiles
            return true
        } catch {message="账号文件无法更新或已发生变化，请重新进入。保留已有数据。";return false}
    }
    private func update(_ item:BrowserProfile) -> Bool {
        guard let index = browsers.firstIndex(where:AccountRoute(item).matches) else { return false }
        var changed=browsers
        changed[index]=item
        return persist(changed)
    }
    private func open(_ site:LibrarySite,alias:String?=nil,publicOnly:Bool=false) {
        guard base == nil || archive != nil else {message="请先确认当前档案";return}
        guard route == nil, !publicOnly || [.steam,.gog].contains(site) else { return }
        let start: AccountRoute.Start = publicOnly ? (site == .gog ? .publicGOG:.publicSteam) : .login
        if let alias, let saved = AccountRoute.existing(in:browsers,site:site,alias:alias) {
            route=AccountRoute(saved,start:start)
            return
        }
        var used=Set(imported.filter{$0.platform==site.rawValue}.map(\.account)+browsers.filter{$0.site==site}.map(\.alias))
        var local=[Session]()
        if base==nil {
            do {local=try LocalJournal.read()}
            catch {message="本机游戏库暂不可读，请解锁后重试。";return}
            // Removing a login intentionally leaves its history in the journal.
            used.formUnion(local.filter{$0.platform==site.rawValue}.compactMap(\.account))
        }
        var index=1
        while used.contains(site.rawValue+String(index)) {index+=1}
        var profile=BrowserProfile(site:site,alias:alias ?? site.rawValue+String(index),id:UUID())
        if base==nil,alias != nil {
            let matches=local.filter{$0.kind=="library" && $0.platform==site.rawValue && $0.account==profile.alias}
            profile.games=matches.compactMap { row in
                guard let appId=row.appId else {return nil}
                let entry=Candidate(title:row.title,appId:appId,cover:row.cover ?? "",minutes:row.minutes)
                return entry.valid ? entry:nil
            }
        }
        if persist(browsers+[profile]) {route=AccountRoute(profile,start:start)}
    }

    @State private var progress=""
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private func readProfiles() {
        guard route==nil else {return}
        pendingRevocation=base==nil && GamePublicRunner.shared.revocationPending
        if loadedScope != scope {revision=nil;browsers=[];loadedScope=scope}
        do {
            let book=try ledger.load()
            if base==nil {
                GamePublicRunner.shared.acknowledgeClosures(in:book)
                pendingRevocation=GamePublicRunner.shared.revocationPending
            }
            if revision != book.revision {browsers=book.accounts;revision=book.revision}
        } catch {revision=nil;message="暂时无法读取账号，已暂停写入。请解锁后下拉重试。"}
    }
    private func registerRefreshViewer() {
        if base==nil && scene == .active {
            GamePublicRunner.shared.register(refreshViewer,editing:route != nil)
        } else {
            GamePublicRunner.shared.unregister(refreshViewer)
        }
    }
    private func stopRefresh() {
        GamePublicRunner.shared.stop(refreshViewer)
        refreshToken=UUID();refreshingID=nil;manualRefresh=false;progress=""
    }
    @MainActor private func refreshPublic(manual:Bool=false,target:GamePublicRunner.Target?=nil) async {
        guard base==nil,route==nil,refreshingID==nil,scene == .active,manual || automaticAllowed else {return}
        readProfiles()
        guard revision != nil else {return}
        let token=UUID(),startScope=scope
        refreshToken=token;manualRefresh=manual
        func current() -> Bool {
            !Task.isCancelled && refreshToken==token && scene == .active && scope==startScope &&
                route==nil && (manual || automaticAllowed)
        }
        defer {if token==refreshToken {refreshingID=nil;manualRefresh=false}}
        do {
            let result=try await GamePublicRunner.shared.refresh(viewer:refreshViewer,manual:manual,target:target,active:current) { profile,index,count in
                refreshingID=profile.id
                progress="正在更新 "+profile.alias+" · \(index)/\(count)"
            }
            guard current() else {return}
            if let result,result.checked>0 || result.gogAvailableAfter != nil {
                progress=result.description
                if result.checked==0 {return}
            } else {
                if manual {progress=result==nil ? "其他窗口正在更新。":"暂无可刷新的已授权账号。"}
                return
            }
        } catch is CancellationError {
            if token==refreshToken {progress=""}
            return
        } catch {
            guard current() else {return}
            GameDiagnostics.shared.record(.accountChanged)
            progress="账号或游戏库已变化，请重新核对。"
        }
        readProfiles()
        await fetchImports()
    }

    @MainActor func fetchImports() async {
        guard let base else {
            do {
                let local = try LocalJournal.read().filter {
                    $0.kind == "library" && $0.deleted != true
                }
                let grouped = Dictionary(grouping:local) { [$0.platform,$0.account ?? "主账号"] }
                imported = grouped.map { pair in
                    let profile=browsers.first{$0.site.rawValue==pair.key[0] && $0.alias==pair.key[1]}
                    let date=profile?.lastImport
                    let stamp=date.flatMap{Int(exactly:$0.timeIntervalSince1970.rounded(.down))} ?? 0
                    return ImportedLibrary(platform:pair.key[0],account:pair.key[1],source:"local",synced:stamp,games:pair.value.count)
                }.sorted { ($0.platform+"|"+$0.account) < ($1.platform+"|"+$1.account) }
                importError = false
            } catch { importError = true }
            return
        }
        var request = URLRequest(url:base.appending(path:"library/sources"))
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        do {
            try Archive.protectVerified(&request,archive,proof)
            let (data,response) = try await URLSession.shared.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            imported = try JSONDecoder().decode([ImportedLibrary].self,from:data)
            importError = false
        } catch { importError = true }
    }

    private func sourceProfile(_ item:ImportedLibrary)->BrowserProfile? {
        browsers.first{$0.site.rawValue==item.platform && $0.alias==item.account}
    }
    @ViewBuilder private func importActions(_ item:ImportedLibrary)->some View {
        if item.source=="gog-public",let owner=item.profile {
            Button(gogBusy ? "读取中…":"更新公开资料"){Task{await importPublicGOG(owner)}}.disabled(gogBusy)
        } else if let site=LibrarySite(rawValue:item.platform),site.console {
            if let saved=sourceProfile(item) {Button("查看账号"){route=AccountRoute(saved)}}
        } else if let site=LibrarySite(rawValue:item.platform),(item.source=="web-login" || item.source=="local"),(item.platform != "Steam" || base==nil) {
            Button("更新账号"){open(site,alias:item.account)}
        }
    }
    @ViewBuilder func importedRow(_ item:ImportedLibrary)->some View {
        let profile=sourceProfile(item)
        NavigationLink {
            List {
                Section("账号") {
                    LabeledContent("平台",value:item.platform)
                    LabeledContent("账号",value:item.account)
                    LabeledContent("地区",value:profile?.regionLabel ?? "未提供")
                    if let profile {
                        LabeledContent("显示名称",value:profile.display)
                        if let read=profile.lastRead {LabeledContent("最近成功读取",value:read.formatted(date:.abbreviated,time:.shortened))}
                    }
                }
                Section("来源") {
                    LabeledContent("导入类型",value:item.displayType)
                    LabeledContent("条目",value:item.games.formatted())
                    LabeledContent("最近成功入库",value:item.synced>0 ? Date(timeIntervalSince1970:Double(item.synced)).formatted(date:.abbreviated,time:.shortened):"未记录")
                }
                Section {importActions(item)}
            }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"导入详情"))
        } label:{
            HStack(spacing:PlayLogUI.small) {
                if let site=LibrarySite(rawValue:item.platform) {PlatformMark(site:site,size:28)}
                VStack(alignment:.leading,spacing:4) {
                    Text(item.platform+" · "+item.account).font(PlayLogUI.itemTitle)
                    Text(item.displayType+" · "+(profile?.regionLabel ?? "地区未提供")).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Text(item.synced>0 ? Date(timeIntervalSince1970:Double(item.synced)).formatted(date:.abbreviated,time:.shortened):"成功时间未记录").font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.games.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.vertical,4)
        }
    }
    @State private var removal: SteamLink?
    @State private var syncing = Set<String>()

    @MainActor func fetchLinks() async {
        guard let base else { return }
        var request = URLRequest(url:base.appending(path:"steam/accounts"))
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        do {
            try Archive.protectVerified(&request,archive,proof)
            let (data,response) = try await URLSession.shared.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            links = try JSONDecoder().decode([SteamLink].self,from:data)
        } catch { message = "读取已绑定账号失败，请检查服务端版本和连接。" }
    }

    @MainActor func manage(_ link: SteamLink,_ action: String) async {
        guard let base, syncing.insert(link.uid).inserted else { return }
        defer { syncing.remove(link.uid) }
        var request = URLRequest(url:base.appending(path:"steam/"+link.uid+"/"+action))
        request.httpMethod = "POST"
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        do {
            try Archive.protectVerified(&request,archive,proof)
            let (_,response) = try await URLSession.shared.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            message = action == "unlink" ? "已解绑，游戏与历史已保留。" : ""
            if action == "refresh" { await reload() }
        } catch { message = "操作未确认，请刷新查看。已有记录仍然保留。" }
        await fetchLinks()
    }

    @ViewBuilder func linkedRow(_ link: SteamLink) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Group {
                    if let avatar = link.avatar, let url = URL(string:avatar), url.scheme == "https",
                       ["avatars.akamai.steamstatic.com","avatars.cloudflare.steamstatic.com","avatars.steamstatic.com","cdn.akamai.steamstatic.com","cdn.cloudflare.steamstatic.com"].contains(url.host ?? "") {
                        AsyncImage(url:url) { image in image.resizable().scaledToFill() } placeholder: {
                            Image(systemName:"person.crop.circle.fill").foregroundStyle(.secondary)
                        }
                    } else {
                        Image(systemName:"person.crop.circle.fill").foregroundStyle(.secondary)
                    }
                }.frame(width:42,height:42).clipShape(.rect(cornerRadius:8))
                VStack(alignment:.leading,spacing:3) {
                    Text(link.name ?? "Steam 账号").bold()
                    Text("Steam · "+String(link.uid.suffix(6))).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    Text((link.synced > 0 ? "\(link.games) 款" : "未读到游戏")+" · "+(link.automatic == 1 ? "自动同步":"已暂停"))
                        .font(PlayLogUI.noteFont).foregroundStyle(.secondary)
                }
                Spacer()
                if syncing.contains(link.uid) { ProgressView() }
                Menu {
                    Section("Steam · "+link.uid) {
                        if link.synced > 0 {
                            Text("最近同步 "+Date(timeIntervalSince1970:Double(link.synced)).formatted())
                        }
                        Button("立即同步") { Task { await manage(link,"refresh") } }
                        Button("复制 Steam ID") {UIPasteboard.general.string=link.uid}
                    }
                    Button(link.automatic == 1 ? "暂停自动同步" : "恢复自动同步") {
                        Task { await manage(link,link.automatic == 1 ? "pause" : "resume") }
                    }
                    Button("解绑",role:.destructive) { removal = link }
                } label: { Image(systemName:"ellipsis.circle").font(.title2) }
                .disabled(syncing.contains(link.uid)).accessibilityLabel("Steam 账号操作")
            }
            if link.failed == 1 {
                Text(link.synced > 0 ? "最近同步失败，已保留此前数据。" : "账号已连接。请检查游戏详情可见性，无需重新登录。")
                    .font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                Button("重试同步") { Task { await manage(link,"refresh") } }
                    .buttonStyle(.bordered).disabled(syncing.contains(link.uid))
            }
        }.padding(.vertical,5)
    }

    let base: URL?
    let key: String
    let reload: () async -> Void
    var initialPlayer:UUID?=nil
    @State private var presented=false
    @State private var expandedPlatforms=Set<LibrarySite>()
    @State private var syncDetails=false
    @State private var pendingScan:UUID?
    @AppStorage("playlog.deck.preferences") private var deckPreferences=Data()
    private var displayPreferences:PlayerPreferences {PlayerPreferences.decode(deckPreferences)}
    private func promote(_ item:BrowserProfile) {
        var next=displayPreferences
        next.promote(item,among:browsers)
        if let data=try? JSONEncoder().encode(next) {deckPreferences=data}
    }
    @AppStorage("playlog.removedSourcePreviews") private var removedSourcePreviews=Data()
    @Environment(\.dynamicTypeSize) private var textSize
    private var removed:Set<String> {
        (try? JSONDecoder().decode(Set<String>.self,from:removedSourcePreviews)) ?? []
    }
    private func setRemoved(_ items:[ImportedLibrary],hidden:Bool) {
        let keys=Set(items.map{$0.visibilityKey(scope:scope)})
        let next=hidden ? removed.union(keys) : removed.subtracting(keys)
        if let data=try? JSONEncoder().encode(next) {removedSourcePreviews=data}
    }
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scene
    @State private var message = ""
    @State private var attempt = ""
    @State private var checkingLogin = false
    @State private var loginDeadline: Date?

    private struct LoginOutcome: Decodable {
        let state: String
        let games: Int?
    }

    @MainActor private func checkLogin() async {
        guard let base,!attempt.isEmpty,!checkingLogin,scene == .active else { return }
        if let deadline = loginDeadline, Date() >= deadline {
            attempt = ""; message = "等待登录超时。请刷新账号列表或重新登录。"; return
        }
        let token = attempt
        checkingLogin = true
        defer { checkingLogin = false }
        do {
            let url = base.appending(path:"steam/status").appending(queryItems:[URLQueryItem(name:"attempt",value:token)])
            var request = URLRequest(url:url,timeoutInterval:12)
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            try Archive.protectVerified(&request,archive,proof)
            let (data,response) = try await URLSession.shared.data(for:request)
            guard attempt == token, !Task.isCancelled, scene == .active else { return }
            if (response as? HTTPURLResponse)?.statusCode == 404 {
                attempt = ""; message = "登录链接已失效，请重新登录。";return
            }
            if let status = (response as? HTTPURLResponse)?.statusCode, [401,403,412].contains(status) {
                attempt = ""; message = "当前连接已失效，请重新连接后登录。"; return
            }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let result = try JSONDecoder().decode(LoginOutcome.self,from:data)
            switch result.state {
            case "success":
                attempt = "";message = result.games.map { "Steam 已连接，已读取 \($0) 款游戏。" } ?? "Steam 账号已连接。游戏库暂不可读取，可直接重试同步。"
                await fetchLinks();await reload()
            case "expired","failed":
                attempt = "";message = "登录未完成，请重新登录。"
            case "processing": message = "已完成登录，正在读取游戏库…"
            default: break
            }
        } catch { /* transient network failure: keep polling the same attempt */ }
    }

    @MainActor func steam() async {
        guard let base else { return }
        var req = URLRequest(url:base.appending(path:"steam/start"))
        req.httpMethod = "POST"
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        do {
            try Archive.protectVerified(&req,archive,proof)
            let (data,http) = try await URLSession.shared.data(for:req)
            guard (http as? HTTPURLResponse)?.statusCode == 200 else { throw SyncProblem.rejected }
            let response = try JSONDecoder().decode([String:String].self,from:data)
            guard let link = URL(string:response["url"] ?? ""),link.scheme == "https",link.host == "steamcommunity.com" else { throw SyncProblem.rejected }
            attempt = response["attempt"] ?? ""
            guard !attempt.isEmpty else { throw SyncProblem.rejected }
            loginDeadline = Date().addingTimeInterval(600)
            message = "请在 Steam 完成登录，返回后会自动同步。"
            openURL(link)
        } catch { message = "Steam 登录暂不可用，请稍后重试。" }
    }

    private var platformPicker:some View {
        VStack(spacing:14) {
            GlassEffectContainer(spacing:0) {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:textSize.isAccessibilitySize ? 2:3),spacing:14) {
                    ForEach(LibrarySite.allCases.filter {base==nil || !$0.console},id:\.self) { site in
                        Button {
                            if site == .steam && base != nil { Task { await steam() } }
                            else if site == .gog && base != nil {message="";gogInput="";gogSheet=true}
                            else { open(site,publicOnly:site == .gog && base==nil) }
                        } label: {PlatformTile(site:site,remote:base != nil)}
                        .buttonStyle(.plain).accessibilityIdentifier("account.add."+site.rawValue)
                        .disabled(revision==nil || (site == .steam && !attempt.isEmpty))
                    }
                }
            }
            if base != nil {
                Button {open(.gog)} label:{Label("GOG · 网页购买库",systemImage:"person.crop.circle")}
                    .disabled(revision==nil)
            }
        }
    }

    private func imports(for profile:BrowserProfile)->[ImportedLibrary] {
        imported.filter { sourceProfile($0)?.id == profile.id }
    }

    private func panel(_ item:AccountRoute)->some View {
        AccountPanel(profile:item.profile,base:base,key:key,startWeb:item.startWeb,
                     sources:imports(for:item.profile),viewer:refreshViewer,
                     alternatives:browsers.filter{$0.site==item.profile.site && $0.id != item.id},
                     switchTo:{ other in
                         guard loadedScope==scope,route?.id==item.id,let found=browsers.first(where:{$0.id==other.id && $0.site==item.profile.site}) else {return}
                         route=AccountRoute(found)
                     },isCurrent:{
            guard route?.id==item.id,loadedScope==scope,let revision,let book=try? ledger.read() else {return false}
            return revision==book.revision && book.accounts.contains(where:item.matches)
        }) { value in
            guard route?.id == item.id,item.matches(value) else {return false}
            return update(value)
        }.id(item.id)
    }

    private func accountRow(_ item:BrowserProfile)->some View {
        HStack(spacing:6) {
            Button {route=AccountRoute(item)} label:{
                HStack(spacing:10) {
                    AccountBadge(profile:item,size:36,preferPlatform:true)
                    VStack(alignment:.leading,spacing:3) {
                        Text(item.platformName).font(PlayLogUI.itemTitle).lineLimit(1)
                        if let source=imports(for:item).first {
                            Text("\(source.games) 款").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if base==nil && item.hasPublicOptIn {
                            GamePublicStatusLabel(account:item).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength:0)
                }.frame(minHeight:48).contentShape(Rectangle()).accessibilityElement(children:.combine)
            }.buttonStyle(.plain).accessibilityIdentifier("source.account."+item.site.rawValue)
            let primary=displayPreferences.primary(item,among:browsers)
            Menu {
                if let count=item.pendingSteamCount {
                    Button("补读 \(count) 款", systemImage:"arrow.clockwise") {route=AccountRoute(item,start:.login)}
                        .disabled(revision==nil || refreshingID != nil)
                }
                Button(primary ? "当前主账号":"设为主账号"){promote(item)}.disabled(primary)
                removeAccount(item)
            } label:{
                Image(systemName:primary ? "star.fill":"ellipsis.circle").frame(width:44,height:44)
                    .accessibilityLabel(primary ? "主账号操作":"账号操作")
            }
        }.swipeActions(edge:.leading,allowsFullSwipe:false) {removeAccount(item)}
    }
    @ViewBuilder private func platformGroup(_ site:LibrarySite,choices:[BrowserProfile],imports:[ImportedLibrary])->some View {
        let linked=site == .steam ? links:[]
        let count=choices.count+linked.count+imports.count
        let expanded=expandedPlatforms.contains(site)
        Button {
            if expanded {expandedPlatforms.remove(site)} else {expandedPlatforms.insert(site)}
        } label:{
            HStack(spacing:12) {
                PlatformMark(site:site,size:26)
                Text(site.rawValue).font(PlayLogUI.sectionTitle)
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90:0))
            }.frame(minHeight:48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("source."+site.rawValue)
         .accessibilityValue(expanded ? "已展开":"已收起")
         .swipeActions(edge:.leading,allowsFullSwipe:false) {if count==1,let main=choices.first {removeAccount(main)}}
        if expanded {
            ForEach(choices) { item in accountRow(item).padding(.leading,14) }
            ForEach(linked) { link in
                linkedRow(link).padding(.leading,14).swipeActions(edge:.leading,allowsFullSwipe:false) {
                    Button(role:.destructive) {removal=link} label:{Label("解绑",systemImage:"link.badge.minus")}
                        .disabled(syncing.contains(link.uid))
                }
            }
            ForEach(imports) { item in importSource(item).padding(.leading,14) }
            if base==nil {
                Button {open(site,publicOnly:site == .gog)} label:{Label("添加账号",systemImage:"plus")}
                    .disabled(revision==nil).padding(.leading,14)
            }
        }
    }

    private func removeAccount(_ item:BrowserProfile)->some View {
        Button(role:.destructive) {forgetting=item} label:{Label("移除",systemImage:"trash")}
    }
    private func removePreview(_ item:ImportedLibrary)->some View {
        Button(role:.destructive) {setRemoved([item],hidden:true)} label:{Label("移除来源",systemImage:"minus.circle")}
    }

    private func importSource(_ item:ImportedLibrary)->some View {
        importedRow(item)
            .swipeActions(edge:.leading,allowsFullSwipe:false) {removePreview(item)}
            .contextMenu {removePreview(item)}
    }

    @ViewBuilder private func sourceRows(_ others:[ImportedLibrary])->some View {
        let ordered=displayPreferences.ordered(browsers,includeHidden:true)
        let known=LibrarySite.deckLeaders(ordered).map(\.site)
        let extra=LibrarySite.allCases.filter {site in
            !known.contains(site) && ((site == .steam && !links.isEmpty) || others.contains{$0.platform==site.rawValue})
        }
        ForEach(known+extra,id:\.self) { site in
            platformGroup(site,choices:ordered.filter{$0.site==site},imports:others.filter{$0.platform==site.rawValue})
        }
        ForEach(others.filter{LibrarySite(rawValue:$0.platform)==nil}) {item in importSource(item)}
    }

    private var sourcesList:some View {
        let unmatched=imported.filter { item in
            sourceProfile(item)==nil && !(item.platform=="Steam" && links.contains{$0.uid==item.account})
        }
        let omitted=removed
        let visible=unmatched.filter{!omitted.contains($0.visibilityKey(scope:scope))}
        let canRestore=visible.count != unmatched.count
        return List {
            if !browsers.isEmpty || !links.isEmpty || !visible.isEmpty {
                Section("已绑定平台") {
                    sourceRows(visible)
                }
            }
            if !browsers.isEmpty {
                Section {
                    Button {syncDetails=true} label:{
                        let gaps=browsers.compactMap(\.pendingSteamCount).reduce(0,+)
                        LabeledContent {
                            if gaps>0 {Text("待补读 \(gaps) 款").foregroundStyle(.orange)}
                        } label:{Label("同步状态",systemImage:"arrow.triangle.2.circlepath")}
                    }.accessibilityIdentifier("accounts.sync.overview")
                    NavigationLink {AccountPresentationPage(profiles:browsers)} label:{
                        Label("平台偏好管理",systemImage:"list.number")
                    }.accessibilityIdentifier("accounts.preferences")
                }
            }
            Section("添加账号") {
                platformPicker
                    .listRowInsets(EdgeInsets(top:8,leading:4,bottom:12,trailing:4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }.listSectionSeparator(.hidden)
            if importError {Button("读取来源失败 · 重试") {Task {await fetchImports()}}}
            if base==nil && (!browsers.isEmpty || pendingRevocation) {
                Section {
                    if !automaticAllowed {
                        Label("自动检查已暂停，仍可手动更新",systemImage:"pause.circle")
                            .font(PlayLogUI.bodyFont).foregroundStyle(.secondary)
                    }
                    if refreshingID != nil {
                        HStack {ProgressView();Text(progress);Spacer();Button("停止"){stopRefresh()}}
                    } else {
                        if !progress.isEmpty {Text(progress).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)}
                        publicRefreshActions
                    }
                    revocationActions
                    if pendingRevocation || browsers.contains(where:\.hasPublicOptIn) {
                        Button(role:.destructive) {confirmingPublicRevocation=true} label:{
                            Label("关闭所有公开游戏自动更新",systemImage:"pause.circle")
                        }
                        .disabled(revision==nil)
                        .accessibilityIdentifier("accounts.public.revokeAll")
                        .confirmationDialog("关闭所有 Steam 和 GOG 公开游戏自动更新？",isPresented:$confirmingPublicRevocation,titleVisibility:.visible) {
                            Button("关闭自动更新",role:.destructive) {revokePublicRefresh()}
                            Button("取消",role:.cancel) {}
                        } message: {
                            Text("保留账号、游戏和记录。今后可在各账号中重新开启。")
                        }
                    }
                }
            }
            if revision == nil {
                Section {
                    Button {readProfiles()} label:{Label("账号暂不可写入 · 重试",systemImage:"arrow.clockwise")}
                }
            }
            if !message.isEmpty { Text(message).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary) }
            if !attempt.isEmpty { Button("取消等待",role:.cancel) { attempt = "";message = "已停止等待。若已完成授权，账号将在刷新后显示。" } }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"导入来源"))
        .toolbar {
            if canRestore {
                ToolbarItem(placement:.topBarTrailing) {
                    Button {setRemoved(unmatched,hidden:false)} label:{Label("恢复移除的来源",systemImage:"arrow.uturn.backward")}
                }
            }
        }
        .refreshable {readProfiles();await fetchLinks();await fetchImports();await reload();await refreshPublic(manual:true)}
    }

    var body:some View {
        Group {
            if initialPlayer != nil {
                if let item=route {panel(item)}
                else if presented {
                    GameStateView("无法读取账号",systemImage:"person.crop.circle.badge.exclamationmark",
                        description:Text(message.isEmpty ? "账号已移除或档案已切换":message))
                } else {ProgressView()}
            } else {sourcesList}
        }
        .onAppear {registerRefreshViewer()}
        .task(id:scope) {
            guard route==nil else {return}
            stopRefresh();readProfiles()
            if let id=initialPlayer {
                presented=true
                if let item=browsers.first(where:{$0.id==id}) {route=AccountRoute(item)}
                return
            }
            await fetchImports();await fetchLinks()
        }
        .task(id:automaticPolling) {
            guard automaticPolling else {return}
            while !Task.isCancelled && automaticPolling {
                await refreshPublic()
                do {try await Task.sleep(for:.seconds(60))} catch {return}
            }
        }
        .onChange(of:route?.id) { _,_ in stopRefresh();registerRefreshViewer() }
        .onChange(of:scope) { _,_ in stopRefresh();registerRefreshViewer() }
        .onDisappear {
            stopRefresh()
            if route==nil || initialPlayer != nil {GamePublicRunner.shared.unregister(refreshViewer)}
        }
        .alert("解绑 Steam 账号？",isPresented:Binding(get:{ removal != nil },set:{ if !$0 { removal = nil } }),presenting:removal) { item in
            Button("解绑",role:.destructive) { Task { await manage(item,"unlink") } }
            Button("取消",role:.cancel) {}
        } message: { item in
            Text("停止同步 "+item.uid+"，保留所有已导入游戏和游玩记录。")
        }
        .sheet(isPresented:$syncDetails,onDismiss:{
            defer {pendingScan=nil}
            guard let pendingScan, let current=browsers.first(where:{$0.id==pendingScan}),
                  current.pendingSteamCount != nil, revision != nil else {return}
            route=AccountRoute(current,start:.login)
        }) {
            NavigationStack {
                PlatformSyncOverview(accounts:browsers) { pendingScan=$0.id }
            }
        }
        .sheet(isPresented:$gogSheet) {
            NavigationStack {
                Form {
                    Section("公开资料") {
                        TextField("GOG 用户名或主页链接",text:$gogInput).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button {Task {await importPublicGOG(gogInput)}} label:{
                            HStack {if gogBusy {ProgressView()};Text(gogBusy ? "正在同步…":"导入游戏与时长")}
                        }.disabled(gogBusy || GOGPublic.username(gogInput)==nil)
                        if !message.isEmpty {Text(message).font(.footnote).foregroundStyle(.secondary)}
                    }
                    Section {Text("服务器直接读取 GOG 公开资料，不经过第三方网站，不需要密码。请在 GOG 隐私设置中公开游戏。")}
                }.navigationTitle("添加 GOG").navigationBarTitleDisplayMode(.inline)
                 .toolbar {ToolbarItem(placement:.cancellationAction){Button("关闭"){gogSheet=false}.disabled(gogBusy)}}
            }.interactiveDismissDisabled(gogBusy)
        }
        .navigationDestination(isPresented:Binding(get:{initialPlayer==nil && route != nil},set:{visible in
            if !visible && initialPlayer==nil {
                route=nil
                Task {await reload();await fetchImports()}
            }
        })) {
            if let item=route {
                panel(item)
            }
        }
        .alert("移除本机网页登录？",isPresented:Binding(get:{forgetting != nil},set:{if !$0 {forgetting=nil}}),presenting:forgetting) { item in
            Button("移除",role:.destructive) {
                stopRefresh()
                guard var account=browsers.first(where:AccountRoute(item).matches) else {return}
                // Revoke before WebKit's asynchronous cleanup. On failure the
                // account remains accessible for another cleanup, with sync off.
                account.automatic=false
                guard update(account) else {return}
                let started=revision,original=scope
                WKWebsiteDataStore.remove(forIdentifier:item.id) { failure in
                    guard original==scope,loadedScope==original,revision==started else {
                        message="账号已变更，请核对后重新移除。"
                        return
                    }
                    if failure == nil {
                        let saved=imports(for:item)
                        if persist(browsers.filter{$0.id != item.id}) {setRemoved(saved,hidden:true)}
                    }
                    else { message="已关闭自动更新。未能清除网页登录，请关闭网页后重试。" }
                }
            }
            Button("取消",role:.cancel) {}
        } message: { _ in Text("将清除该账号的网页数据、昵称、头像及账号预览。已入库的游戏和游玩记录会保留。") }
        .task(id: scene == .active ? attempt : "") {
            while scene == .active && !attempt.isEmpty && !Task.isCancelled {
                await checkLogin()
                do { try await Task.sleep(for:.seconds(3)) } catch { break }
            }
        }
        .onChange(of:scene) { _,phase in
            if phase != .active {stopRefresh();selectedRevocation=nil;confirmingPublicRevocation=false}
            registerRefreshViewer()
            if phase == .active && route==nil {readProfiles()}
        }
        .onReceive(NotificationCenter.default.publisher(for:GamePublicRunner.publicOptInsRevoked)) {_ in
            guard base==nil,route==nil else {return}
            stopRefresh()
            if scene == .active {readProfiles()}
        }
        .onChange(of:automaticAllowed) { _,allowed in if !allowed && !manualRefresh {stopRefresh()} }
    }
}

/// Local presentation choices use random ledger UUIDs, never handles or tokens.
struct PlayerPreferences:Codable {
    var priority:[UUID]=[]
    var hidden:Set<UUID>=[]
    static func decode(_ data:Data)->Self {
        (try? JSONDecoder().decode(Self.self,from:data)) ?? Self()
    }
    func ordered(_ profiles:[BrowserProfile],includeHidden:Bool=false)->[BrowserProfile] {
        let rank=Dictionary(priority.enumerated().map{($0.element,$0.offset)},uniquingKeysWith:{min($0,$1)})
        let sorted=profiles.enumerated().sorted{a,b in
            let x=rank[a.element.id] ?? Int.max
            let y=rank[b.element.id] ?? Int.max
            return x==y ? a.offset<b.offset:x<y
        }.map(\.element)
        return includeHidden ? sorted:sorted.filter{!hidden.contains($0.id)}
    }
    func primary(_ profile:BrowserProfile,among profiles:[BrowserProfile])->Bool {
        ordered(profiles).first{$0.site==profile.site}?.id==profile.id
    }
    mutating func promote(_ profile:BrowserProfile,among profiles:[BrowserProfile]) {
        var ids=ordered(profiles,includeHidden:true)
        let index=ids.firstIndex{$0.site==profile.site} ?? ids.endIndex
        ids.removeAll{$0.id==profile.id}
        ids.insert(profile,at:index)
        hidden.remove(profile.id)
        let scope=Set(ids.map(\.id))
        priority=ids.map(\.id)+priority.filter{!scope.contains($0)}
    }
}

struct AccountPresentationPage:View {
    let profiles:[BrowserProfile]
    @AppStorage("playlog.deck.preferences") private var data=Data()
    @AppStorage("playlog.cards.large") private var large=false
    private var prefs:PlayerPreferences {PlayerPreferences.decode(data)}
    private func change(_ edit:(inout PlayerPreferences)->Void) {
        var next=prefs
        edit(&next)
        if let bytes=try? JSONEncoder().encode(next) {data=bytes}
    }
    var body:some View {
        let display=prefs.ordered(profiles,includeHidden:true)
        List {
            Section {
                HStack {
                    Text("战绩卡片样式")
                    Spacer()
                    DashboardSwitch(second:$large,labels:["小卡片","大卡片"],name:"cards").frame(maxWidth:150)
                }
            }
            Section("平台与账号顺序") {
                ForEach(display) { account in
                    HStack {
                        AccountBadge(profile:account)
                        VStack(alignment:.leading,spacing:3) {
                            Text(account.bannerTitle).font(PlayLogUI.itemTitle)
                            Text(account.site.rawValue+" · "+account.alias).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            change { value in
                                if !value.hidden.insert(account.id).inserted {value.hidden.remove(account.id)}
                            }
                        } label:{Image(systemName:prefs.hidden.contains(account.id) ? "eye.slash":"eye").frame(width:38,height:44)}
                        .accessibilityLabel(prefs.hidden.contains(account.id) ? "显示":"隐藏").buttonStyle(.borderless)
                    }
                }.onMove { from,to in
                    var ids=display.map(\.id)
                    ids.move(fromOffsets:from,toOffset:to)
                    let known=Set(ids)
                    change {value in value.priority=ids+value.priority.filter{!known.contains($0)}}
                }
            }
        }.environment(\.editMode,.constant(.active))
            .modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"平台偏好管理"))
    }
}

// A user opening the sign-in screen has initiated a foreground import. The
// preference for scheduled public reads is independent of this request.
struct SteamImportStatus {
    enum Stage:Int,CaseIterable {
        case library,achievements,save,prices,wishlist,cart
        var title:String {["游戏库","成就","保存游戏库","账号估值","心愿单","购物车"][rawValue]}
        var glyph:String {["square.grid.2x2","trophy","tray.and.arrow.down","yensign.circle","heart","cart"][rawValue]}
    }
    var stage=Stage.library
    var rechecking=false
    var scanPage=0
    var missing:Int {committed ? max(0,total-read):0}
    var read=0,total=0,scored=0,earned=0,processed=0
    var prices=AccountValue()
    var wishes:Int?
    var cart:Int?
    var storeState="unknown"
    var storeProblem:String {
        switch storeState {
        case "login":return "需登录 Steam 商店"
        case "mismatch":return "商店账号不一致"
        case "matched":return "本次未读取到"
        default:return "未能核对商店账号"
        }
    }
    var done=false
    var failure:String?
    var result=""
    var committed=false
    var supplementalIssue=false
    var terminal:Bool {done || failure != nil}
    func label(_ item:Stage)->String {
        switch item {
        case .library:
            let count=total>0 ? "\(read) / \(total) 款":"\(read) 款"
            return stage == .library && rechecking && !terminal ? "正在补读 · "+count:count
        case .achievements:return scored>0 ? "\(scored) 款 · 解锁 \(earned) 个":(stage.rawValue>Stage.achievements.rawValue ? "平台未提供":"等待读取")
        case .prices:
            if prices.prices.isEmpty {return stage.rawValue>Stage.prices.rawValue || done ? "暂无人民币报价":"已核对 \(processed) 款"}
            return "¥"+prices.total+" · \(prices.prices.count) 款有报价"
        case .wishlist:return wishes.map{"\($0) 款"} ?? (stage.rawValue>Stage.wishlist.rawValue || done ? storeProblem:"等待读取")
        case .cart:return cart.map{"\($0) 件"} ?? (stage.rawValue>Stage.cart.rawValue || done ? storeProblem:"等待读取")
        case .save:return committed || done ? result:(failure != nil ? "未完成":"写入中")
        }
    }
    func available(_ item:Stage)->Bool {
        switch item {
        case .achievements:return scored>0
        case .prices:return !prices.prices.isEmpty
        case .wishlist:return wishes != nil
        case .cart:return cart != nil
        default:return true
        }
    }
    func fraction(_ item:Stage)->Double? {
        if item == .library && total>0 {return min(1,Double(read)/Double(total))}
        if item == .prices && read>0 {return min(1,Double(processed)/Double(read))}
        return nil
    }
}

struct SteamImportScreen:View {
    let status:SteamImportStatus
    let close:()->Void
    let retry:()->Void
    var loginStore:(()->Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func row(_ item:SteamImportStatus.Stage)->some View {
        let finished=status.done || status.stage.rawValue>item.rawValue
        let active=status.stage==item && !status.done
        let failed=active && status.failure != nil
        let available=status.available(item)
        let partial=item == .library && status.missing>0
        let tone:Color=failed || partial ? .orange:(finished && !available ? .secondary:.cyan)
        return VStack(alignment:.leading,spacing:9) {
            HStack(spacing:9) {
                Image(systemName:item.glyph).foregroundStyle(active || finished ? tone:Color.secondary).frame(width:21)
                Text(item.title).font(.subheadline.weight(.medium))
                Spacer(minLength:2)
                Text(finished || active || (item == .achievements && status.scored>0) ? status.label(item):"等待")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    .contentTransition(.numericText())
                if finished || failed {
                    Image(systemName:failed || partial ? "exclamationmark.circle.fill":(available ? "checkmark.circle.fill":"minus.circle"))
                        .font(PlayLogUI.secondaryFont).foregroundStyle(tone)
                }
            }
            if active && !failed && status.fraction(item)==nil {
                ProgressView().progressViewStyle(.linear).tint(tone)
            } else {
                ProgressView(value:finished && !partial ? 1:(status.fraction(item) ?? 0)).tint(tone)
            }
        }.accessibilityElement(children:.combine)
    }
    var body:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:23) {
                    HStack {
                        PlatformMark(site:.steam,size:32)
                        Text(status.failure != nil ? "读取失败":(status.done ? (status.missing>0 || status.supplementalIssue ? "已部分同步":"读取完成"):"正在同步 Steam"))
                            .font(PlayLogUI.pageTitle)
                    }.padding(.top,24)
                    ForEach(SteamImportStatus.Stage.allCases,id:\.rawValue) {row($0)}
                    if status.missing>0 {
                        Text("还有 \(status.missing) 款待补读，已有记录已保留。").font(.callout).foregroundStyle(.orange)
                    }
                    if status.supplementalIssue {
                        Text("游戏库已保存，部分附加资料暂未更新").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                    }
                    if let problem=status.failure {
                        Text(problem).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }.frame(maxWidth:560).padding(22)
            }
            HStack(spacing:12) {
                if status.failure != nil {
                    Button("返回",action:close).buttonStyle(.glass)
                    Button("重试",action:retry).buttonStyle(.glassProminent)
                } else if status.done {
                    if status.storeState != "matched",let loginStore {
                        Button("登录商店",action:loginStore).buttonStyle(.glass)
                    }
                    if status.missing>0 || status.supplementalIssue {Button("补读",action:retry).buttonStyle(.glass)}
                    Button("完成",action:close).buttonStyle(.glassProminent).accessibilityIdentifier("steam.finish")
                } else {
                    Button(status.committed ? "完成": "取消",action:close).buttonStyle(.glass)
                }
            }.controlSize(.large).padding(.vertical,14)
        }.background(LinearGradient(colors:[Color(red:0.065,green:0.115,blue:0.18),Color(red:0.025,green:0.033,blue:0.05)],
                                     startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .environment(\.colorScheme,.dark).tint(.cyan)
        .animation(reduced ? nil:.easeOut(duration:0.2),value:status.stage.rawValue)
    }
}

struct SteamLoginSession:View {
    let profile:BrowserProfile
    let local:Bool
    let isCurrent:()->Bool
    let save:(BrowserProfile)->Bool
    @State private var browser:WKWebView
    @State private var url:URL?
    @State private var loading=true
    @State private var awaitingRedirect=false
    @State private var signingStore=false
    @State private var error=""
    @State private var active=false
    @State private var attempt=UUID()
    @State private var status=SteamImportStatus()
    // UI suspension can cancel the web task after the primary commit.
    // Retain its cursor independently so resumption never repeats an insert.
    private struct Supplement {
        var profile:BrowserProfile
        var games:[Candidate]
        let owner:String
        var store:SteamStoreReading?
    }
    @State private var supplementedProfile:BrowserProfile?
    @State private var supplement:Supplement?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    init(profile:BrowserProfile,local:Bool,isCurrent:@escaping ()->Bool,save:@escaping (BrowserProfile)->Bool) {
        self.profile=profile;self.local=local;self.isCurrent=isCurrent;self.save=save
        _browser=State(initialValue:profile.makeBrowser())
    }
    private func stop() {
        attempt=UUID()
        browser.evaluateJavaScript("if(globalThis.playlogReadState)globalThis.playlogReadState.cancelled=true",
            in:nil,in:.defaultClient,completionHandler:nil)
    }
    private func close() {stop();browser.stopLoading();dismiss()}
    private func visit() {
        stop();supplement=nil;error="";status=SteamImportStatus();active=false;awaitingRedirect=false;signingStore=false
        if let page=profile.page {browser.load(URLRequest(url:page,timeoutInterval:30))}
    }
    private func valid(_ ticket:UUID)->Bool {
        !Task.isCancelled && attempt==ticket && phase == .active && browser.url==url && profile.site.accepts(url)
    }
    // A suspended web process may never resolve the async JS call. The watchdog
    // runs independently of polling and invalidates that attempt before retry.
    private func watchLibrary() async {
        let ticket=attempt
        var last=(status.read,status.scanPage)
        while active && !status.committed && status.stage == .library && !status.terminal && valid(ticket) {
            do {try await Task.sleep(for:.seconds(25))} catch {return}
            guard valid(ticket),active,!status.committed,status.stage == .library,!status.terminal else {return}
            if last==(status.read,status.scanPage) {
                status.failure="Steam 暂时没有返回更多游戏，原有记录已保留。"
                stop()
                return
            }
            last=(status.read,status.scanPage)
        }
    }
    private func updateProgress() async {
        let ticket=attempt
        while active && !status.terminal && status.stage == .library && valid(ticket) {
            let js="const s=globalThis.playlogReadState;return [s?.count||0,s?.expected||0,s?.scored||0,s?.earned||0,s?.rechecking ? 1:0,s?.page||0]"
            if let pair=try? await browser.callAsyncJavaScript(js,arguments:[:],in:nil,contentWorld:.defaultClient) as? [Int],
                pair.count==6,valid(ticket),status.stage == .library,!status.committed,!status.terminal {
                status.rechecking=pair[4]==1;status.scanPage=pair[5]
                status.read=max(status.read,pair[0]);status.total=max(status.total,pair[1])
                status.scored=max(status.scored,pair[2]);status.earned=max(status.earned,pair[3])
            }
            do {try await Task.sleep(for:.milliseconds(360))}catch{return}
        }
    }

    private func loginStore() {
        stop();supplement=nil;status=SteamImportStatus();active=false;signingStore=true
        browser.load(URLRequest(url:URL(string:"https://store.steampowered.com/login/?redir=cart%2F&redir_ssl=1")!))
    }

    private func storeSnapshot(_ owner:String) async ->SteamStoreReading {
        var snapshot=SteamStoreReading(state:"unknown")
        guard profile.site.publicPlayer(owner)==owner,
              let file=Bundle.main.url(forResource:"AccountRead",withExtension:"js"),
              let script=try? String(contentsOf:file,encoding:.utf8) else {return snapshot}
        let identity = #"""
        if(location.origin!=='https://steamcommunity.com'||location.pathname.replace(/^\/|\/games\/?$/g,'')!==owner)return ''
        const el=document.querySelector('[data-profile-gameslist], [data-profile-games-list]')
        try {
          const data=JSON.parse(el?.getAttribute('data-profile-gameslist')||el?.getAttribute('data-profile-games-list')||'{}')
          const id=data.steamid||data.strSteamID
          if(typeof id==='string'&&/^\d{17}$/.test(id))return 'profiles/'+id
        } catch {}
        const link=document.querySelector('.profile_small_header_name a[href*="/profiles/"]')
        return link?.href?.match(/^https:\/\/steamcommunity\.com\/(profiles\/\d{17})\/?$/)?.[1]||''
        """#
        let canonical=(try? await browser.callAsyncJavaScript(identity,arguments:["owner":owner],in:nil,contentWorld:.defaultClient) as? String) ?? ""
        let store=profile.makeBrowser()
        store.frame=CGRect(x:0,y:0,width:1024,height:768)
        store.load(URLRequest(url:URL(string:"https://store.steampowered.com/cart/")!,
                              cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:8))
        defer {store.stopLoading()}
        var requested=false
        for _ in 0..<22 {
            do {try await Task.sleep(for:.milliseconds(350))}catch{return snapshot}
            guard let url=store.url,url.scheme=="https",url.host=="store.steampowered.com" else {continue}
            if url.path.hasPrefix("/login") {return SteamStoreReading(state:"login")}
            let args:[String:Any]=["platform":"SteamStore","owner":owner,"canonical":canonical,"requestData":!requested]
            guard let raw=try? await store.callAsyncJavaScript(script,arguments:args,in:nil,contentWorld:.defaultClient) as? String,
                  raw.utf8.count<=1_500_000,store.url==url,
                  let value=try? JSONDecoder().decode(SteamStoreReading.self,from:Data(raw.utf8)) else {continue}
            if value.state=="mismatch" || (value.state=="login" && !store.isLoading) {return value}
            guard value.state=="matched" else {continue}
            if !requested {snapshot=value;requested=true}
            snapshot.wishCount=snapshot.wishCount ?? value.wishCount
            if let cart=value.cart {
                if cart != snapshot.cart || value.cartTitles != nil {snapshot.cartTitles=value.cartTitles}
                snapshot.cart=cart
            }
            if snapshot.wishCount != nil && snapshot.cart != nil && !store.isLoading {break}
        }
        return snapshot
    }

    private func importGames(_ ticket:UUID) async throws {
        var reading:AccountReading?
        for pass in 0..<4 {
            guard valid(ticket) else {throw CancellationError()}
            do {reading=try await (supplementedProfile ?? profile).preview(in:browser,allowSubset:true);break}
            catch ProfileReadIssue.empty where pass<3 {try await Task.sleep(for:.seconds(2))}
        }
        guard let reading else {throw ProfileReadIssue.empty}
        let owner=try reading.checkedSteamOwner(allowSubset:true)
        guard profile.site.publicPlayer(owner)==owner else {throw LedgerError.identity}
        guard valid(ticket),isCurrent() else {throw LedgerError.stale}
        let games=reading.rows
        status.total=reading.expected ?? games.count;status.read=games.count
        status.stage = .achievements
        let stats=AccountLibraryOverview(games)
        status.scored=stats.earnedCoverage;status.earned=stats.knownEarned ?? 0
        var updated=reading.profile
        status.stage = .save
        if local {
            let plan = try await Task.detached(priority:.userInitiated) {
                reading.automaticPlan(existing:try LocalJournal.read())
            }.value
            guard plan.conflicts==0 else {throw SteamWriteProblem.conflict}
            guard valid(ticket),isCurrent() else {throw LedgerError.stale}
            // Keep a recoverable account snapshot if the journal write fails.
            guard save(updated) else {throw SteamWriteProblem.snapshot}
            if !plan.changes.isEmpty {_ = try LocalJournal.save(plan.rowsForSave())}
            updated.acknowledge(plan)
            status.result="新增 \(plan.inserted) · 更新 \(plan.updated)"
        } else {status.result="已保存账号资料"}
        guard save(updated) else {throw SteamWriteProblem.account}
        supplementedProfile=updated
        status.committed=true
        supplement=Supplement(profile:updated,games:games,owner:owner)
        try await enrich(ticket)
    }

    private func enrich(_ ticket:UUID) async throws {
        guard var pending=supplement,valid(ticket),isCurrent() else {throw LedgerError.stale}
        if status.missing>0 && pending.store==nil {
            status.stage = .library;status.rechecking=true
            let store=await storeSnapshot(pending.owner)
            guard valid(ticket),isCurrent() else {throw LedgerError.stale}
            pending.store=store
            store.apply(to:&pending.profile)
            if store.state=="matched" {
                guard save(pending.profile) else {throw SteamWriteProblem.account}
                supplementedProfile=pending.profile
            }
            let ids=store.missing(in:pending.games)
            let products=await BrowserProfile.missingStoreGames(ids)
            guard valid(ticket),isCurrent() else {throw LedgerError.stale}
            let extras=store.recovery(products,rows:pending.games,expected:status.total)
            if !extras.isEmpty {
                let recovered=try AccountReading(pending.profile,rows:pending.games+extras,owner:pending.owner,
                    name:nil,expected:status.total,verifiedSubset:true)
                var next=recovered.profile
                if local {
                    let plan=recovered.automaticPlan(existing:try LocalJournal.read())
                    guard plan.conflicts==0 else {throw SteamWriteProblem.conflict}
                    if !plan.changes.isEmpty {_ = try LocalJournal.save(plan.rowsForSave())}
                    next.acknowledge(plan)
                }
                guard save(next) else {throw SteamWriteProblem.account}
                pending.games=recovered.rows;pending.profile=next;supplementedProfile=next
                status.read=pending.games.count
                status.result+=" · 补读 \(extras.count)"
            }
            status.rechecking=false
            supplement=pending
        }
        let games=pending.games
        var updated=pending.profile
        var list=updated.library
        let positions=Dictionary(uniqueKeysWithValues:list.enumerated().map{($1.id,$0)})
        status.stage = .prices
        var failures=0
        for first in stride(from:status.processed,to:games.count,by:40) {
            guard valid(ticket) else {throw CancellationError()}
            let batch=games[first..<min(first+40,games.count)]
            let ids=batch.compactMap{$0.catalogueID(for:.steam)}
            if failures>=2 {break}
            if first>0 && failures<2 {try await Task.sleep(for:.milliseconds(450))}
            if failures<2 {
                do {
                    let quotes=try await ReferencePrices.shared.quotes(ids)
                    guard valid(ticket) else {throw CancellationError()}
                    for game in batch {
                        if let i=positions[game.id],let id=game.catalogueID(for:.steam),let amount=quotes[id] {
                            list[i].listCNY=amount;status.prices.prices[game.id]=amount
                        }
                    }
                    failures=0
                } catch is CancellationError {throw CancellationError()}
                catch {failures+=1;status.supplementalIssue=true}
            }
            guard valid(ticket) else {throw CancellationError()}
            status.processed=first+batch.count
            updated.games=list
            supplement=Supplement(profile:updated,games:games,owner:pending.owner,store:pending.store)
            if status.processed % 200 == 0 {
                guard isCurrent(),save(updated) else {throw LedgerError.stale}
            }
        }
        updated.games=list
        guard valid(ticket) else {throw CancellationError()}
        status.stage = .wishlist
        let counts:SteamStoreReading
        if let existing=pending.store {counts=existing}
        else {counts=await storeSnapshot(pending.owner)}
        guard valid(ticket),isCurrent() else {throw LedgerError.stale}
        status.storeState=counts.state
        status.wishes=counts.state=="matched" ? counts.wishCount:nil
        status.stage = .cart
        status.cart=counts.state=="matched" ? counts.cart:nil
        if status.wishes==nil || status.cart==nil {status.supplementalIssue=true}
        counts.apply(to:&updated)
        if !save(updated) {status.supplementalIssue=true} else {supplementedProfile=updated}
        supplement=nil
        status.done=true
    }
    private enum SteamWriteProblem:Error {case conflict,snapshot,account}
    private func finishPartial() {
        status.supplementalIssue=true;status.done=true;supplement=nil;stop()
    }
    private func watchSupplement() async {
        let ticket=attempt
        guard status.committed else {return}
        while status.committed && !status.terminal && valid(ticket) {
            let progress=status.processed,stage=status.stage
            do {try await Task.sleep(for:.seconds(25))} catch {return}
            guard valid(ticket),!status.terminal else {return}
            if progress==status.processed && stage==status.stage {finishPartial();return}
        }
    }
    private func start() async {
        guard phase == .active,!loading,!status.terminal,let url,url.scheme=="https" else {return}
        guard url.host=="steamcommunity.com" || url.host=="store.steampowered.com" else {return}
        if url.path.hasPrefix("/login") {awaitingRedirect=true;return}
        if signingStore {
            if url.host=="store.steampowered.com",url.path=="/cart" || url.path=="/cart/" || url.path=="/" || url.path.isEmpty {visit()}
            return
        }
        guard profile.site.accepts(url) else {
            if awaitingRedirect && (url.host=="store.steampowered.com" || url.path.isEmpty || url.path=="/" || url.path=="/my" || url.path=="/my/" ||
                url.path.range(of:"^/(profiles|id)/[A-Za-z0-9_-]+/?$",options:.regularExpression) != nil) {
                awaitingRedirect=false
                if let page=profile.page {browser.load(URLRequest(url:page))}
            }
            return
        }
        let ticket=attempt
        do {
            try await Task.sleep(for:.milliseconds(600))
            guard valid(ticket),!browser.isLoading else {return}
            active=true
            if status.committed {try await enrich(ticket)}
            else {try await importGames(ticket)}
        } catch {
            guard !Task.isCancelled,ticket==attempt,!status.terminal else {return}
            if status.committed {finishPartial();return}
            switch error {
            case let short as SteamReadFailure:
                status.read=short.received;status.total=short.expected ?? 0;status.failure=short.summary
            case ProfileReadIssue.privateProfile:status.failure="游戏详情不可见。请检查 Steam 隐私设置。"
            case ProfileReadIssue.empty:status.failure="没有识别到游戏。请确认游戏详情可见，或稍后重试。"
            case LedgerError.identity:status.failure="登录的玩家与绑定的账号不同，请切换 Steam 账号。"
            case LedgerError.stale:status.failure="读取期间账号发生变化，请重新进入。"
            case SteamWriteProblem.conflict:status.failure="游戏库中有重复或已删除的记录，请核对后重试。"
            case SteamWriteProblem.snapshot:status.failure="账号资料未能保存，原游戏库已保留。"
            case SteamWriteProblem.account:status.failure="游戏库已处理，但账号状态保存失败，请重新进入核对。"
            default:status.failure=status.stage == .save ? "本机写入失败，请检查存储空间。":"Steam 页面中断或响应超时，请检查网络后重试。"
            }
        }
    }
    var body:some View {
        ZStack {
            StoreBrowser(browser:browser,error:$error).allowsHitTesting(!active).accessibilityHidden(active)
            if active {
                SteamImportScreen(status:status,close:close,retry:visit,loginStore:loginStore)
            }
        }
        .preferredColorScheme(.dark)
        .toolbar(active ? .hidden:.visible,for:.navigationBar)
        .navigationTitle("Steam").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {Button("关闭",action:close)}
            ToolbarItem(placement:.primaryAction) {Button("刷新",systemImage:"arrow.clockwise",action:visit)}
        }
        .onAppear {if browser.url==nil {visit()}}
        .onReceive(browser.publisher(for:\.url)) {next in
            if next?.path.hasPrefix("/login")==true {awaitingRedirect=true}
            if url != next,active,!status.terminal {
                if status.committed {finishPartial()}
                else {stop();active=false;status=SteamImportStatus()}
            }
            url=next
        }
        .onReceive(browser.publisher(for:\.isLoading)) {loading=$0}
        .onChange(of:phase) {_,next in
            if next != .active && active && !status.terminal {
                stop()
                if !status.committed {status.failure="离开前台，读取已中断。原有记录已保留。"}
            }
        }
        .onChange(of:error) {_,value in
            if !value.isEmpty && !status.terminal {
                if status.committed {finishPartial()}
                else {stop();active=true;status.failure=value}
            }
        }
        .task(id:[url?.absoluteString ?? "",String(loading),String(phase == .active),attempt.uuidString]) {await start()}
        .task(id:active) {await updateProgress()}
        .task(id:active) {await watchLibrary()}
        .task(id:[String(status.committed),String(phase == .active),attempt.uuidString]) {await watchSupplement()}
    }
}

private struct LibraryDiagnosticGroup:View {
    let title:String
    let items:[Candidate]
    @State private var query=""
    var body:some View {
        if !items.isEmpty {
            NavigationLink {
                let matches=items.filter{query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query) || $0.appId.contains(query)}
                List(matches) { item in
                    VStack(alignment:.leading,spacing:PlayLogUI.tiny) {
                        Text(item.displayTitle).font(PlayLogUI.itemTitle)
                        Text(item.appId).font(PlayLogUI.secondaryFont).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:title))
                 .searchable(text:$query,prompt:"搜索名称或编号")
                 .overlay {if matches.isEmpty {GameStateView.search(text:query)}}
            } label:{LabeledContent(title,value:"\(items.count) 款")}
        }
    }
}

private struct PlatformSyncOverview: View {
    let accounts:[BrowserProfile]
    let retry:(BrowserProfile)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        List {
            ForEach(accounts) { profile in
                Section {
                    LabeledContent("游戏库",value:"\(profile.library.count) 款")
                    if let last=profile.lastRead {
                        LabeledContent("最近读取",value:last.formatted(date:.abbreviated,time:.shortened))
                    }
                    let report=AccountLibraryOverview.Diagnostics(profile)
                    if report.count>0 {
                        LabeledContent("平台时长",value:"\(report.count-report.missingTime.count) / \(report.count) 款")
                        LabeledContent("封面来源",value:"\(report.count-report.missingArt.count) / \(report.count) 款")
                        LabeledContent("成就数据",value:"\(report.count-report.missingProgress.count) / \(report.count) 款")
                        LibraryDiagnosticGroup(title:"本次未返回 · 已保留",items:report.retained)
                        LibraryDiagnosticGroup(title:"缺少平台时长",items:report.missingTime)
                        LibraryDiagnosticGroup(title:"缺少封面来源",items:report.missingArt)
                        LibraryDiagnosticGroup(title:"成就进度未知",items:report.missingProgress)
                    }
                    if let gap=profile.pendingSteamCount,let total=profile.steamScanTotal {
                        ProgressView(value:Double(total-gap),total:Double(total)) {
                            Text("上次读取 \(total-gap) / \(total)").monospacedDigit()
                        }.tint(.orange)
                        Text("平台总数相差 \(gap) 项，未提供缺失编号。").font(PlayLogUI.secondaryFont).foregroundStyle(.secondary)
                        Button("补读 \(gap) 款",systemImage:"arrow.clockwise") {
                            retry(profile)
                            dismiss()
                        }
                    }
                    if profile.site == .steam {
                        if let count=profile.steamWishlistCount {LabeledContent("心愿单",value:"\(count) 款")}
                        if let names=profile.steamCartTitles,!names.isEmpty {
                            DisclosureGroup("购物车 · \(names.count) 项") {
                                ForEach(names.indices,id:\.self) { index in Text(names[index]).font(PlayLogUI.bodyFont) }
                            }
                        } else if let count=profile.steamCartCount {LabeledContent("购物车",value:"\(count) 项")}
                    }
                    if let issue=profile.issue,profile.pendingSteamCount==nil {
                        Text(issue).font(.footnote).foregroundStyle(.secondary)
                    }
                } header:{
                    HStack {
                        PlatformMark(site:profile.site,size:20)
                        Text(profile.bannerTitle)
                        Spacer()
                        Text(profile.readStatus)
                    }.textCase(nil)
                }
            }
        }.modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"同步状态"))
         .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
    }
}
