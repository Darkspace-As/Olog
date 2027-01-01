Warning: truncated output (original token count: 53312)
Total output lines: 3222

#if os(iOS)
import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers
import Charts
import BookLogCore

private let selectionChanged = Notification.Name("BookLog.archiveSelectionChanged")
private let connectionChanged = Notification.Name("BookLog.connectionChanged")
private let summaryChanged = Notification.Name("BookLog.readingDigestChanged")

private let exchangeChanged = Notification.Name("BookLog.exchangeChanged")
private let backgroundFinished = Notification.Name("BookLog.backgroundFinished")

private struct BookLogBackgroundSupportedKey: EnvironmentKey {
    static let defaultValue = false
}

/// The host owns registration, app enablement, pause state and expiration.
/// Cancellation of perform's parent task reaches the shared download task.
@MainActor public enum BookLogBackgroundRefresh {
    public typealias Outcome = BookBackgroundWorker.Outcome
    public nonisolated static let authorizationDidChange = Notification.Name("BookLog.backgroundAuthorizationChanged")

    private static let credential: BookBackgroundWorker.Load = { archive in
        guard UIApplication.shared.isProtectedDataAvailable else { throw ConnectionKeychain.Failure.unavailable }
        return try ConnectionKeychain.load(archive: archive, noninteractive: true)
    }

    /// nil means temporarily unavailable. Do not interpret it as new consent.
    public static func authorization(databaseURL: URL) -> Bool? {
        guard UIApplication.shared.isProtectedDataAvailable else { return nil }
        return BookBackgroundWorker.authorization(location: .init(original: databaseURL), load: credential)
    }

    public static func perform(databaseURL: URL, readingDigestChannel: ReadingDigestChannel? = nil) async -> Outcome {
        guard !Task.isCancelled else { return .cancelled }
        guard UIApplication.shared.isProtectedDataAvailable else { return .unavailable }
        let location = BookArchiveLocation(original: databaseURL)
        let session = BookArchiveSession.shared(for: location)
        let initial = session.generation
        let center = NotificationCenter.default
        let lock = center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
                                      object: nil, queue: .main) { _ in
            Task { @MainActor in session.stopBackgroundRefresh() }
        }
        defer { center.removeObserver(lock) }
        let outcome = await BookBackgroundWorker.perform(location: location, digest: readingDigestChannel,
            load: credential, commitLoad: { archive in
                try ConnectionKeychain.load(archive: archive, noninteractive: true)
            })
        if session.generation != initial {
            center.post(name: selectionChanged, object: nil)
            center.post(name: authorizationDidChange, object: nil)
        }
        if outcome == .failed, authorization(databaseURL: databaseURL) == false {
            center.post(name: authorizationDidChange, object: nil)
        }
        if outcome == .updated || outcome == .unchanged || outcome == .failed {
            center.post(name: summaryChanged, object: nil)
            center.post(name: backgroundFinished, object: nil, userInfo: ["unchanged": outcome == .unchanged])
        }
        return outcome
    }
}

private struct BookLogAutomaticRefreshKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// Standalone hosts have no background scheduler by default.
    var bookLogBackgroundRefreshSupported: Bool {
        get { self[BookLogBackgroundSupportedKey.self] }
        set { self[BookLogBackgroundSupportedKey.self] = newValue }
    }
    /// The host may pause checks but cannot grant per-connection consent.
    var bookLogAutomaticRefreshAllowed: Bool {
        get { self[BookLogAutomaticRefreshKey.self] }
        set { self[BookLogAutomaticRefreshKey.self] = newValue }
    }
}

// The development host can omit the switch action. Each window owns its
// navigation and sheets, but a selection change replaces every stale model.
@MainActor public struct BookLogRoot: View {
    private let databaseURL: URL
    private let allowExternalConnections: Bool
    private let readingDigestChannel: ReadingDigestChannel?
    private let onReadingDigestChange: @MainActor () -> Void
    private let presentSwitcher: (() -> Void)?
    private let session: BookArchiveSession
    @State private var generation: UUID

    public init(databaseURL:URL,allowExternalConnections:Bool=true,readingDigestChannel:ReadingDigestChannel?=nil,onReadingDigestChange:@escaping @MainActor ()->Void={},presentSwitcher:(() -> Void)?=nil) {
        self.databaseURL = databaseURL
        self.allowExternalConnections = allowExternalConnections
        self.readingDigestChannel = readingDigestChannel
        self.onReadingDigestChange = onReadingDigestChange
        self.presentSwitcher = presentSwitcher
        let shared = BookArchiveSession.shared(for: BookArchiveLocation(original: databaseURL))
        session = shared
        _generation = State(initialValue: shared.generation)
    }

    public var body: some View {
        BookWindow(databaseURL: databaseURL, allowExternalConnections: allowExternalConnections,
                   readingDigestChannel: readingDigestChannel, onReadingDigestChange: onReadingDigestChange,
                   presentSwitcher: presentSwitcher, session: session, generation: generation)
            .id(generation)
            .onAppear { generation = session.generation }
            .onReceive(NotificationCenter.default.publisher(for: selectionChanged)) { _ in
                generation = session.generation
            }
    }
}

@MainActor private struct BookWindow: View {
    @StateObject private var model: BookModel
    @AppStorage("booklog.theme") private var theme="system"
    @AppStorage("booklog.palette") private var palette="pine"
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bookLogAutomaticRefreshAllowed) private var hostAllowed
    private var periodicChecks: Bool {
        scenePhase == .active && hostAllowed && model.visibility == .available && model.refreshWhileOpen
    }
    @Environment(\.colorScheme) private var systemScheme
    @SceneStorage("booklog.tab") private var tab=0
    private let presentSwitcher: (() -> Void)?
    @State private var importFile=false
    init(databaseURL: URL, allowExternalConnections: Bool, readingDigestChannel: ReadingDigestChannel?,
         onReadingDigestChange: @escaping @MainActor () -> Void, presentSwitcher: (() -> Void)?,
         session: BookArchiveSession, generation: UUID) {
        self.presentSwitcher = presentSwitcher
        _model=StateObject(wrappedValue:BookModel(url:databaseURL,allowExternalConnections:allowExternalConnections,digestChannel:readingDigestChannel,onDigestChange:onReadingDigestChange,session:session,window:generation))
    }
    @ViewBuilder private var content: some View {
        switch model.visibility {
        case .checking:
            ProgressView()
        case .held:
            HeldArchivePage(model: model, presentSwitcher: presentSwitcher)
        case .unavailable:
            VStack {
                ContentUnavailableView("无法读取档案", systemImage: "exclamationmark.triangle")
                Button("重试") { Task { await model.reload() } }
                BookAppButton(action: presentSwitcher)
            }
        case .available:
            availableTabs
        }
    }

    private var availableTabs: some View {
        TabView(selection: $tab) {
            NavigationStack {
                ReadingHome(model: model, importFile: { importFile = true }, presentSwitcher: presentSwitcher)
            }
            .tabItem { Label("阅读", systemImage: "house") }
            .tag(0)
            NavigationStack { LibraryPage(model: model) }
                .tabItem { Label("书架", systemImage: "books.vertical") }
                .tag(1)
            NavigationStack { ArchivePage(model: model) }
                .tabItem { Label("档案", systemImage: "chart.bar.xaxis") }
                .tag(2)
            NavigationStack {
                SettingsPage(model: model, theme: $theme, importFile: { importFile = true }, presentSwitcher: presentSwitcher)
            }
            .tabItem { Label("我的", systemImage: "person.crop.circle") }
            .tag(3)
        }
    }

    var body: some View {
        content
        .onAppear {
            model.setScene(active: scenePhase == .active)
            model.setHostPermission(hostAllowed)
        }
        .onDisappear { model.setScene(active: false) }
        .onChange(of: hostAllowed) { _, value in model.setHostPermission(value) }
        .onReceive(NotificationCenter.default.publisher(for: connectionChanged)) { _ in
            if model.visibility == .available { model.connectionDidChange() }
        }
        .onReceive(NotificationCenter.default.publisher(for: exchangeChanged)) { _ in
            guard scenePhase == .active, model.visibility == .available else { return }
            Task { await model.backgroundDidFinish() }
        }
        .onReceive(NotificationCenter.default.publisher(for: backgroundFinished)) { event in
            guard scenePhase == .active, model.visibility == .available else { return }
            let unchanged = event.userInfo?["unchanged"] as? Bool == true
            Task { await model.backgroundDidFinish(unchanged: unchanged) }
        }
        .onReceive(NotificationCenter.default.publisher(for: summaryChanged)) { _ in
            model.readDigestState()
        }
        .tint(BookPalette.color(palette)).accentColor(BookPalette.color(palette))
        .environment(\.colorScheme, theme=="dark" ? .dark:theme=="light" ? .light:systemScheme)
        .task(id: scenePhase) {
            guard scenePhase == .active, !Task.isCancelled else { return }
            await model.reload()
            guard !Task.isCancelled else { return }
            await model.foregroundRefresh(periodic: false)
        }
        .task(id: periodicChecks) {
            guard periodicChecks else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(ForegroundSyncGate.defaultInterval)) }
                catch { return }
                await model.foregroundRefresh(periodic: true)
            }
        }
        .onChange(of: scenePhase) { _, phase in model.setScene(active: phase == .active) }
        .fileImporter(isPresented:$importFile,allowedContentTypes:[UTType(filenameExtension:"red") ?? .data,.zip],allowsMultipleSelection:false){result in
            switch result{case .success(let urls):if let url=urls.first{Task{await model.prepare(url)}};case .failure:Task{await model.fail("IMPORT_READ_FAILED")}}
        }
        .sheet(item: Binding<ReedenImportPlan?>(
            get: { scenePhase == .active && model.visibility == .available ? model.pending : nil },
            set: { if scenePhase == .active { model.pending = $0 } }
        )) { preview in
            ImportPlanPage(model: model, plan: preview)
        }
        .alert("BookLog",isPresented:Binding(get:{scenePhase == .active && model.message != nil},set:{if !$0 && scenePhase == .active {model.message=nil}})){Button("好",role:.cancel){model.message=nil}} message:{Text(model.message ?? "")}
    }
}
private enum Design {
    static var accent:Color {Color.accentColor}
    static let spacing:CGFloat=16
    static let radius:CGFloat=20
}
private struct Surface<Content:View>:View {
    @ViewBuilder let content:Content
    var body:some View {VStack(alignment:.leading,spacing:12){content}.padding(Design.spacing).frame(maxWidth:.infinity,alignment:.leading).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:Design.radius,style:.continuous))}
}
private struct GlassAction:ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content:Content)->some View {
        if reduceTransparency {content.background(Color(uiColor:.secondarySystemBackground),in:Capsule())}
        else {
            #if compiler(>=6.2)
            if #available(iOS 26.0,*) {content.glassEffect(.regular.interactive(),in:Capsule())}
            else {content.background(.regularMaterial,in:Capsule())}
            #else
            content.background(.regularMaterial,in:Capsule())
            #endif
        }
    }
}
private extension View {
    func bookDetail()->some View {self.toolbar(.hidden,for:.tabBar).navigationBarTitleDisplayMode(.inline)}
}
private func duration(_ value:Int?)->String {
    guard let value else{return "未提供"};if value<60{return "\(value) 秒"};return value>=3600 ? "\(value/3600) 小时 \(value%3600/60) 分钟": "\(value/60) 分钟"
}
private func progress(_ value:Int?)->String {value.map{String(format:"%.2f%%",Double($0)/100)} ?? "未提供"}
private enum ArchiveVisibility:Equatable {case checking,available,held,unavailable}
private struct ImportPlanPage: View {
    @ObservedObject var model: BookModel
    let plan: ReedenImportPlan
    @State private var confirmed = false

    var body: some View {
        NavigationStack {
            List {
                Section("备份内容") {
                    LabeledContent("书籍", value: String(plan.counts["book", default: 0]))
                    LabeledContent("笔记", value: String(plan.counts["book_notes", default: 0]))
                    LabeledContent("阅读记录", value: String(plan.counts["read_record", default: 0]))
                    LabeledContent("总记录数", value: String(plan.rowCount))
                }
                Section("预计变化") {
                    LabeledContent("新增", value: String(plan.result.inserted))
                    LabeledContent("更新", value: String(plan.result.updated))
                    LabeledContent("重复", value: String(plan.result.duplicate))
                    LabeledContent("旧版本", value: String(plan.result.stale))
                    LabeledContent("沿用处理结果", value: String(plan.result.previouslyResolved))
                    LabeledContent("待核对冲突", value: String(plan.result.conflicts))
                }
                Section {
                    if plan.separateLibrary {
                        Label("没有匹配的来源书籍。不同书库建议切换到新档案。", systemImage: "exclamationmark.triangle")
                        Toggle("确认仍要合并到当前档案", isOn: $confirmed)
                    } else {
                        Text("请核对备份来自当前 Reeden 书库。").font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("确认导入") {
                        Task { await model.commit(plan, confirmSeparateLibrary: confirmed) }
                    }.disabled(model.busy || (plan.separateLibrary && !confirmed))
                }
            }
            .navigationTitle("导入预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.pending = nil } } }
        }
    }
}

private func importSummary(_ r: ReedenImportResult) -> String {
    "新增 \(r.inserted) · 更新 \(r.updated) · 重复 \(r.duplicate) · 旧版本 \(r.stale) · 沿用处理 \(r.previouslyResolved) · 冲突 \(r.conflicts)"
}

@MainActor private final class BookModel:ObservableObject {
    @Published var visibility:ArchiveVisibility = .checking
    private var currentHold:SourcePrivacyHold?
    @Published var books:[SourceBook]=[]
    @Published var days:[DayTotal]=[]
    @Published var logs:[DiagnosticEntry]=[]
    @Published var summary:SourceSummary?
    @Published var pending:ReedenImportPlan?
    @Published var message:String?
    @Published var busy=false
    @Published var generation=0
    @Published var categories:[ShelfCategory]=[]
    @Published var localCount = 0
    @Published var manualTotal:Int?
    @Published var activeArchive="original"
    @Published var savedConnection=false
    @Published var automaticRefresh=false
    @Published private(set) var foregroundConsentNeeded = false
    @Published private(set) var downloading = false
    @Published private(set) var connectionUnavailable = false
    @Published private(set) var openConflicts = 0
    @Published private(set) var syncStatus: String?
    @Published private(set) var refreshWhileOpen = false
    @Published private(set) var syncProgress: BackupSyncProgress?
    @Published private(set) var revoking = false
    @Published private(set) var backgroundGranted = false
    @Published private(set) var allowsAutomaticCellular = true
    @Published private(set) var automaticAccessPaused = false
    private var hostAllowsAutomatic = true
    private var sceneActive = false
    private var activeRequest: UUID?
    private var previewTask: Task<ReedenImportPlan, Error>?
    private let owner = UUID()
    func setScene(active: Bool) {
        sceneActive = active
        if !active {
            stopDownload()
            previewTask?.cancel()
            pending = nil
        }
    }
    func setHostPermission(_ allowed: Bool) {
        hostAllowsAutomatic = allowed
        if !allowed {
            session.stopAutomaticRefresh(owner: owner)
            session.stopBackgroundRefresh()
        }
    }
    func backgroundDidFinish(unchanged: Bool = false) async {
        guard sceneActive, visibility == .available, !busy else { return }
        syncStatus = nil
        if unchanged { await refreshSyncMetadata() }
        else { await reload() }
    }

    private func refreshSyncMetadata() async {
        do {
            let store = try database(), archive = activeArchive
            let entries = try await store.diagnostics(account: account)
            try await store.requireSourceAvailable(account: account)
            try session.check(window: window, archive: archive)
            guard !Task.isCancelled, sceneActive, visibility == .available else { return }
            logs = entries
            readConnectionState()
            readDigestState()
        } catch {
            await reload()
        }
    }
    func connectionDidChange() {
        previewTask?.cancel()
        pending = nil
        readConnectionState()
        if !savedConnection {
            activeRequest = nil
            syncStatus = nil
        }
    }
    var lastSuccessfulCheck: DiagnosticEntry? {
        logs.first { ["SYNC_OK", "SYNC_NOT_MODIFIED", "SYNC_BACKGROUND_OK", "SYNC_BACKGROUND_NOT_MODIFIED"].contains($0.code) }
    }
    func stopDownload() { session.stopDownload(owner: owner) }
    var latestSync: DiagnosticEntry? { logs.first { $0.code.hasPrefix("SYNC_") } }

    @Published var digestStatus:ReadingDigestStatus = .disabled
    @Published var digestEnabled=false
    private let digestChannel:ReadingDigestChannel?
    private let onDigestChange:@MainActor ()->Void
    private let session: BookArchiveSession
    private let window: UUID
    private var digestWriteBlocked=false
    var digestSupported:Bool {digestChannel != nil}
    private var reloadToken=UUID()
    private var store:ReedenStore?
    private let location:BookArchiveLocation
    private let allowExternalConnections:Bool
    private let recovery:ArchiveRecoveryCoordinator
    private let account="reeden.local-import" // one explicitly local source; no automatic account matching
    init(url: URL, allowExternalConnections: Bool, digestChannel: ReadingDigestChannel?,
         onDigestChange: @escaping @MainActor () -> Void, session: BookArchiveSession, window: UUID) {
        let l = BookArchiveLocation(original: url)
        location = l
        self.session = session
        self.window = window
        self.allowExternalConnections = allowExternalConnections
        recovery = ArchiveRecoveryCoordinator(location: l, account: "reeden.local-import")
        self.digestChannel = digestChannel
        self.onDigestChange = onDigestChange
    }

    func readDigestState() {
        guard visibility == .available, (try? session.check(window: window, archive: activeArchive)) != nil else {
            digestEnabled = false
            digestStatus = .disabled
            return
        }
        digestEnabled = digestChannel?.isEnabled() ?? false
        digestStatus = digestChannel?.status() ?? .disabled
    }

    private func didChangeDigest() {
        NotificationCenter.default.post(name: summaryChanged, object: nil)
        readDigestState()
        onDigestChange()
    }

    private func invalidateDigest(disable: Bool) throws {
        guard let channel = digestChannel else { return }
        _ = try session.beginDigestChange(window: window, archive: activeArchive)
        do {
            if disable { try channel.disable() } else { try channel.suspend() }
            didChangeDigest()
        } catch { digestWriteBlocked = true; readDigestState(); throw error }
    }

    func setDigestEnabled(_ enabled: Bool) async throws {
        guard visibility == .available, !busy, let channel = digestChannel else { throw ArchiveRecoveryError.busy }
        if !enabled { try invalidateDigest(disable: true); return }
        let revision = try session.beginDigestChange(window: window, archive: activeArchive)
        try await database().requireSourceAvailable(account: account)
        try session.checkPublication(window: window, archive: activeArchive, revision: revision)
        try channel.enable()
        digestWriteBlocked = false
        didChangeDigest()
        await refreshDigest()
    }

    func refreshDigest() async {
        guard visibility == .available, !digestWriteBlocked, let channel = digestChannel, channel.isEnabled(),
              let revision = try? session.beginDigestChange(window: window, archive: activeArchive)
        else { readDigestState(); return }
        do {
            let digest = try await database().readingDigest(account: account)
            try session.checkPublication(window: window, archive: activeArchive, revision: revision)
            guard visibility == .available, !digestWriteBlocked, channel.isEnabled() else { return }
            try channel.publish(digest)
            didChangeDigest()
        } catch {
            guard (try? session.checkPublication(window: window, archive: activeArchive, revision: revision)) != nil
            else { return }
            try? invalidateDigest(disable: false)
            readDigestState()
        }
    }

    private func database() throws -> ReedenStore {
        if let store {
            try session.check(window: window, archive: activeArchive)
            return store
        }
        let selected = try location.activeID()
        try session.check(window: window, archive: selected)
        activeArchive = selected
        let url = try location.activeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let s = try ReedenStore(path: url.path)
        store = s
        return s
    }
    func reload() async {
        let token=UUID();reloadToken=token
        do {let s=try database(),archive=activeArchive
            let hold=try await s.sourcePrivacyHold(account:account)
            guard token==reloadToken,archive==activeArchive else{return}
            if let hold {
                currentHold=hold;visibility = .held;pending=nil;books=[];days=[];categories=[];summary=nil;manualTotal=nil
                do{try invalidateDigest(disable:true)}catch{message="摘要撤权失败，请勿使用旧摘要。"}
                logs=(try? await s.diagnostics(account:account)) ?? [];return
            }
            let nextOpen = try await s.pendingConflicts(account: account)
            let nextSummary=try await s.summary(account:account),nextBooks=try await s.books(account:account),nextDays=try await s.days(account:account),nextLogs=try await s.diagnostics(account:account),nextCategories=try await s.shelves(account:account),nextManual=try await s.manualSeconds(account:account),nextLocalCount=try await s.localWorkCount(account:account)
            guard token==reloadToken,archive==activeArchive else{return}
            if try await s.sourcePrivacyHold(account:account) != nil {guard token==reloadToken,archive==activeArchive else{return};await reload();return}
            guard token==reloadToken,archive==activeArchive else{return}
            currentHold=nil;visibility = .available;summary=nextSummary;books=nextBooks;days=nextDays;logs=nextLogs;categories=nextCategories;manualTotal=nextManual;localCount=nextLocalCount
            openConflicts = nextOpen
            readConnectionState()
            generation += 1
            await refreshDigest()
        }catch{if token==reloadToken{visibility = .unavailable;try? invalidateDigest(disable:true);message="无法读取本地档案。"}}
    }
    func prepare(_ url: URL) async {
        guard sceneActive, visibility == .available, !busy, pending == nil else { return }
        busy = true
        defer { previewTask = nil; busy = false }
        do {
            let store = try database(), source = account
            let task = Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                try Task.checkCancellation()
                let data = try BoundedLocalFile.read(url, maxBytes: 100 * 1024 * 1024)
                try Task.checkCancellation()
                let preview = try ReedenBackup.read(data)
                try Task.checkCancellation()
                return try await store.prepareImport(preview, account: source)
            }
            previewTask = task
            let plan = try await task.value
            guard !task.isCancelled, sceneActive, visibility == .available else { return }
            try session.check(window: window, archive: activeArchive)
            pending = plan
        } catch is CancellationError {
            return
        } catch BackupSyncError.unrelatedLibrary {
            message = "相同书籍编号对应不同 ISBN，无法安全合并关联记录。请使用独立档案导入。"
        } catch { await fail(Self.errorCode(error)) }
    }
    private static func errorCode(_ error:Error)->String {
        guard let e=error as? ReedenError else{return "IMPORT_PARSE_FAILED"}
        switch e {
        case .invalidArchive:return "IMPORT_ARCHIVE_INVALID"
        case .unsupportedArchive:return "IMPORT_ARCHIVE_UNSUPPORTED"
        case .sizeLimit:return "IMPORT_LIMIT"
        case .missingTable,.unsupportedVersion:return "IMPORT_SCHEMA_UNSUPPORTED"
        case .duplicateIdentity,.orphan:return "IMPORT_IDENTITY_CONFLICT"
        case .unsupportedPrivacyState:return "IMPORT_PRIVACY_UNSUPPORTED"
        default:return "IMPORT_PARSE_FAILED"
        }
    }
    func commit(_ plan: ReedenImportPlan, confirmSeparateLibrary: Bool) async {
        guard sceneActive, visibility == .available, !busy, pending?.id == plan.id else { return }
        pending = nil
        busy = true
        defer { busy = false }
        do {
            let result = try await database().commitImport(plan, account: account,
                                                          confirmSeparateLibrary: confirmSeparateLibrary)
            await reload()
            message = importSummary(result)
        } catch ReedenError.stalePlan {
            await reload()
            message = "档案已变化。请重新选择备份，核对最新预览。"
        } catch { await fail("IMPORT_WRITE_FAILED") }
    }
    private func refreshArchiveWindows() throws {
        try session.visibilityChanged(window: window, archive: activeArchive)
        NotificationCenter.default.post(name: selectionChanged, object: nil)
        NotificationCenter.default.post(name: BookLogBackgroundRefresh.authorizationDidChange, object: nil)
    }

    func fail(_ code:String) async {
        if code == "IMPORT_PRIVACY_UNSUPPORTED" {
            visibility = .held;pending=nil;reloadToken=UUID();books=[];days=[];categories=[];summary=nil;manualTotal=nil
            do{try invalidateDigest(disable:true)}catch{message="摘要撤权失败，请勿使用旧摘要。"}
            do{let s=try database();try await s.recordFailure(account:account,code:code);try refreshArchiveWindows()}
            catch{visibility = .unavailable;message="无法持久化隐私保护状态，档案已停止展示。";return}
            message="来源含未支持的私密或删除标记，旧档案已暂停展示，数据未删除。"+(digestWriteBlocked ? " 摘要撤权失败，请勿使用旧摘要。":"");return
        }
        if let s=try? database(){try? await s.recordFailure(account:account,code:code);logs=(try? await s.diagnostics(account:account)) ?? logs}
        message="导入未完成。可在帮助与诊断中查看记录。"
    }
    func acknowledgeHold() async throws {
        guard visibility == .held,!busy,let currentHold else{throw ReedenError.stalePlan}
        busy=true;defer{busy=false};let s=try database()
        // Local review is not confirmation of upstream privacy. Stop automatic access first.
        try invalidateDigest(disable:true)
        if allowExternalConnections {try ConnectionKeychain.remove(archive:activeArchive)}
        savedConnection=false;automaticRefresh=false;try notifyConnectionChange()
        try await s.acknowledgeSourceHold(account:account,expected:currentHold);try refreshArchiveWindows()
    }
    func bookDays(_ id:String) async throws->[DayTotal] {try await database().days(account:account,bookID:id)}
    func notes(_ id:String?,query:String="",offset:Int) async throws->[SourceNote] {try await database().notes(account:account,bookID:id,query:query,limit:100,offset:offset)}
    func search(_ query:String,filter:ShelfFilter,sort:ShelfSort,category:String?,offset:Int) async throws->[SourceBook] {try await database().searchBooks(account:account,query:query,filter:filter,sort:sort,category:category,limit:100,offset:offset)}
    func activeReadings(limit: Int = 100, offset: Int = 0) async throws -> [ActiveReading] {
        try await database().activeReadings(account: account, limit: limit, offset: offset)
    }
    func history(search: String, month: String?, day: String?, offset: Int) async throws -> [ManualHistoryItem] {
        try await database().manualHistory(account: account, query: search, month: month, day: day, offset: offset)
    }
    func calendar(year: Int, month: Int, firstWeekday: Int) async throws -> ReadingCalendarMonth {
        try await database().readingCalendar(account: account, year: year, month: month, firstWeekday: firstWeekday)
    }
    func closed(filter: ClosedRoundFilter, day: String?, query: String, offset: Int) async throws -> [ClosedReading] {
        try await database().closedReadings(account: account, filter: filter, day: day, query: query, offset: offset)
    }
    func reopen(_ round: PersonalRound) async throws {
        guard visibility == .available, !busy else { throw ArchiveRecoveryError.busy }
        busy = true
        defer { busy = false }
        try await database().reopenRound(account: account, expected: round)
        await reload()
    }
    func continuingBooks() async throws->[SourceBook] {try await database().searchBooks(account:account,filter:.reading,sort:.recent,limit:3)}
    func stats(from:String?,to:String?,filter:ReadingStatisticsFilter = .all) async throws->PeriodStatistics {try await database().statistics(account:account,from:from,to:to,filter:filter)}
    func statisticsOptions(_ facet:StatisticsFacet,query:String,offset:Int) async throws->[StatisticsOption] {try await database().statisticsOptions(account:account,facet:facet,query:query,limit:100,offset:offset)}
    func smartShelves() async throws->[SmartShelf] {try await database().smartShelves(account:account)}
    func saveShelf(_ expected:SmartShelf?,name:String,query:String,filter:ShelfFilter,sort:ShelfSort,category:String?) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};_ = try await database().saveSmartShelf(account:account,expected:expected,name:name,query:query,filter:filter,sort:sort,categoryID:category);await reload()}
    func deleteShelf(_ shelf:SmartShelf) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().deleteSmartShelf(account:account,expected:shelf);await reload()}
    func profile(_ id:String) async throws->BookProfile? {try await database().profile(account:account,id:id)}
    func characters(_ id:String) async throws->[NovelCharacter] {try await database().characters(account:account,bookID:id)}
    func characterNetwork(_ id:String) async throws->CharacterNetwork {try await database().characterNetwork(account:account,bookID:id)}
    func relations(_ id:String) async throws->[NovelRelation] {try await database().relations(account:account,bookID:id)}
    func outline(_ id:String) async throws->[NovelOutline] {try await database().outline(account:account,bookID:id)}
    func integrity() async throws->IntegrityReport {try await database().integrity(account:account)}
    func conflicts(offset: Int, filter: ConflictFilter, query: String) async throws -> [ImportConflict] {
        try await database().conflictDetails(account: account, limit: 100, offset: offset, filter: filter, query: query)
    }
    func conflictReview(_ id:String) async throws->ConflictReview {try await database().reviewConflict(account:account,id:id)}
    func resolve(_ review:ConflictReview,choice:ConflictChoice) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().resolveConflict(account:account,expected:review,choice:choice);await reload()}
    func workByID(_ id:String) async throws->LibraryWork? {try await database().workByID(account:account,id:id)}
    func editWork(_ work:LibraryWork,title:String,author:String?) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().editWork(account:account,expected:work,title:title,author:author);await reload()}
    func editEdition(_ edition:LibraryEdition,label:String,format:String?,isbn:String?,publisher:String?) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().editEdition(account:account,expected:edition,label:label,format:format,isbn:isbn,publisher:publisher);await reload()}
    func editEntry(_ old:ManualReadingEntry,replacement:ManualReadingEntry) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().editManualEntry(account:account,expected:old,replacement:replacement);await reload()}
    func deleteEntry(_ entry:ManualReadingEntry) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().deleteManualEntry(account:account,expected:entry);await reload()}

    func localWorks(query:String,offset:Int) async throws->[LibraryWork] {try await database().works(account:account,localOnly:true,query:query,limit:100,offset:offset)}
    func work(_ source:String) async throws->LibraryWork? {try await database().workForSource(account:account,sourceBookID:source)}
    var publicSearchEnabled: Bool { allowExternalConnections }
    func saveCatalogEdition(_ item: CatalogEdition) async throws {
        guard !busy, visibility == .available, allowExternalConnections else { throw CatalogError.unavailable }
        busy = true
        defer { busy = false }
        _ = try await database().addCatalogEdition(account: account, item: item)
        await reload()
    }
    func addEPUB(title: String, author: String?, publisher: String?, isbn: String?) async throws {
        guard !busy, visibility == .available else { throw ArchiveRecoveryError.busy }
        busy = true
        defer { busy = false }
        _ = try await database().addEPUB(account: account, title: title, author: author, publisher: publisher, isbn: isbn)
        await reload()
    }
    func addWork(title:String,author:String?) async throws->LibraryWork {let w=try await database().createWork(account:account,title:title,author:author);await reload();return w}
    func editions(_ work:String) async throws->[LibraryEdition] {try await database().editions(account:account,workID:work)}
    func addEdition(work:String,label:String,format:String?,isbn:String?,publisher:String?) async throws {let _=try await database().createEdition(account:account,workID:work,label:label,format:format,isbn:isbn,publisher:publisher);await reload()}
    func position(_ runID: String) async throws -> ReadingPosition? {
        try await database().position(account: account, runID: runID)
    }
    func updatePosition(_ runID: String, expected: ReadingPosition?, value: ReadingPosition?) async throws {
        guard !busy, visibility == .available else { throw ArchiveRecoveryError.busy }
        busy = true
        defer { busy = false }
        try await database().setPosition(account: account, runID: runID, expected: expected, value: value)
        generation += 1
    }
    func favorite(_ id: String) async throws -> Bool {
        try await database().favorite(account: account, workID: id)
    }
    func setFavorite(_ id: String, enabled: Bool) async throws {
        guard !busy, visibility == .available else { throw ArchiveRecoveryError.busy }
        busy = true
        defer { busy = false }
        try await database().setFavorite(account: account, workID: id, enabled: enabled)
        generation += 1
    }
    func favorites(offset: Int) async throws -> [LibraryWork] {
        try await database().favorites(account: account, offset: offset)
    }
    func rounds(_ edition:String) async throws->[PersonalRound] {try await database().rounds(account:account,editionID:edition)}
    func startRound(edition:String,day:String) async throws {let _=try await database().startRound(account:account,editionID:edition,day:day);await reload()}
    func closeRound(id:String,day:String,state:ReadingRoundState) async throws {try await database().closeRound(account:account,runID:id,day:day,state:state);await reload()}
    func entries(_ id:String) async throws->[ManualReadingEntry] {try await database().manualEntries(account:account,runID:id)}
    func addEntry(_ entry:ManualReadingEntry) async throws {let _=try await database().addManualEntry(account:account,entry:entry);await reload()}
    func personalNotes(workID:String?,query:String,offset:Int) async throws->[PersonalNote] {try await database().personalNotes(account:account,workID:workID,query:query,limit:100,offset:offset)}
    func personalNote(_ id:String) async throws->PersonalNote? {try await database().personalNote(account:account,id:id)}
    func addPersonalNote(workID:String,kind:PersonalNoteKind,title:String,body:String) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};let _=try await database().createPersonalNote(account:account,workID:workID,kind:kind,title:title,body:body);await reload()}
    func editPersonalNote(_ note:PersonalNote,kind:PersonalNoteKind,title:String,body:String) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().updatePersonalNote(account:account,expected:note,kind:kind,title:title,body:body);await reload()}
    func deletePersonalNote(_ note:PersonalNote) async throws {guard !busy else{throw ArchiveRecoveryError.busy};busy=true;defer{busy=false};try await database().deletePersonalNote(account:account,expected:note);await reload()}
    func monthlyReview(_ year: Int, _ month: Int) async throws -> MonthlyReview {
        try await database().monthlyReview(account: …33312 tokens truncated…e var publisher: String
    @State private var saving = false
    @State private var error = false
    init(workID:String,model:BookModel,expected:LibraryEdition?=nil){self.workID=workID;self.model=model;self.expected=expected;_label=State(initialValue:expected?.label ?? "");_format=State(initialValue:expected?.format ?? "");_isbn=State(initialValue:expected?.isbn ?? "");_publisher=State(initialValue:expected?.publisher ?? "")}
    private var formats:[String] {let values=["","纸质书","EPUB","TXT","PDF","有声书","其他"];if let old=expected?.format,!values.contains(old){return values+[old]};return values}
    var body:some View {Form{TextField("版本名称",text:$label);Picker("格式",selection:$format){ForEach(formats,id:\.self){Text($0.isEmpty ? "未指定":$0).tag($0)}};TextField("ISBN（选填）",text:$isbn).keyboardType(.asciiCapable);TextField("出版社（选填）",text:$publisher);if error{Text("未保存，请重新检查。").foregroundStyle(.secondary)}}.navigationTitle(expected==nil ? "新增版本":"编辑版本").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)};ToolbarItem(placement:.confirmationAction){Button("保存"){Task{saving=true;defer{saving=false};do{let title=label.trimmingCharacters(in:.whitespacesAndNewlines);if let expected{try await model.editEdition(expected,label:title,format:optionalField(format),isbn:optionalField(isbn),publisher:optionalField(publisher))}else{try await model.addEdition(work:workID,label:title,format:optionalField(format),isbn:optionalField(isbn),publisher:optionalField(publisher))};dismiss()}catch{self.error=true}}}.disabled(optionalField(label)==nil || saving || model.busy)}}.interactiveDismissDisabled(saving)}
}
private struct EditionRoundsPage:View {
    let edition:LibraryEdition;@ObservedObject var model:BookModel
    @State private var rounds: [PersonalRound] = []
    @State private var failed = false
    @State private var starting = false
    @State private var day = Date()
    @State private var busy = false
    @State private var editing = false
    @State private var current: LibraryEdition?
    private var display:LibraryEdition {current ?? edition}
    var body:some View {List{Section{if let f=display.format{LabeledContent("格式",value:f)};if let i=display.isbn{LabeledContent("ISBN",value:i)};if let p=display.publisher{LabeledContent("出版社",value:p)};LabeledContent("来源",value:display.sourceBookID == nil ? "自建":"Reeden");if display.sourceBookID==nil{Button("编辑版本"){editing=true}.disabled(model.busy)}};Section("个人阅读轮次 · 手工") {ForEach(rounds){r in NavigationLink{RoundDetailPage(editionID:edition.id,runID:r.id,model:model)}label:{VStack(alignment:.leading,spacing:4){HStack{Text("第 \(r.number) 次").font(.headline);Spacer();Text(r.state.label).font(.caption).foregroundStyle(.secondary)};Text(r.started+" · "+duration(r.seconds)).font(.caption).foregroundStyle(.secondary)}}};if !rounds.contains(where:{$0.state == .active}){Button{starting=true}label:{Label(rounds.isEmpty ? "开始个人阅读":"开始重读",systemImage:"plus")}};if failed{Button("重试"){Task{await reload()}}}}}.navigationTitle(display.label).bookDetail().task(id:model.generation){await reload()}.sheet(isPresented:$editing){NavigationStack{NewEditionPage(workID:edition.workID,model:model,expected:display)}}.sheet(isPresented:$starting){NavigationStack{Form{DatePicker("开始日期",selection:$day,in:...Date(),displayedComponents:.date);if failed{Text("无法创建轮次，请检查日期。").foregroundStyle(.secondary)}}.navigationTitle("开始阅读").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){starting=false}.disabled(busy)};ToolbarItem(placement:.confirmationAction){Button("开始"){Task{busy=true;defer{busy=false};do{try await model.startRound(edition:edition.id,day:dayKey(day));starting=false;await reload()}catch{failed=true}}}.disabled(busy)}}.interactiveDismissDisabled(busy)}}}
    private func reload() async {do{current=try await model.editions(edition.workID).first{$0.id==edition.id};rounds=try await model.rounds(edition.id);failed=current==nil}catch{failed=true}}
}
private struct RoundDetailPage: View {
    let editionID: String
    let runID: String
    @ObservedObject var model: BookModel
    @State private var round: PersonalRound?
    @State private var entries: [ManualReadingEntry] = []
    @State private var adding = false
    @State private var closing = false
    @State private var canReopen = false
    @State private var closeState = ReadingRoundState.finished
    @State private var closeDay = Date()
    @State private var busy = false
    @State private var failed = false
    @State private var reopenCandidate: PersonalRound?
    @State private var actionFailed = false

    var body: some View {
        List {
            if let current = round {
                Section {
                    LabeledContent("状态", value: current.state.label)
                    LabeledContent("开始", value: current.started)
                    if let end = current.ended { LabeledContent("结束", value: end) }
                    LabeledContent("手工时长", value: duration(current.entryCount == 0 ? nil : current.seconds))
                }
                PositionSection(round: current, model: model)
                if current.state == .active {
                    Section {
                        Button { adding = true } label: { Label("补录阅读", systemImage: "plus") }
                        Button("标记读完") { beginClosing(.finished) }
                        Button("结束为弃读", role: .destructive) { beginClosing(.abandoned) }
                    }.disabled(busy || model.busy)
                } else if canReopen {
                    Section {
                        Button { reopenCandidate = current } label: {
                            Label("撤销本次结束", systemImage: "arrow.uturn.backward")
                        }
                    }.disabled(busy || model.busy)
                }
                Section("阅读记录") {
                    ForEach(entries) { entry in
                        NavigationLink {
                            ManualRecordDetailPage(entry: entry, model: model)
                        } label: {
                            LabeledContent(entry.day, value: duration(entry.seconds))
                        }
                    }
                    if entries.isEmpty { Text("本轮暂无手工记录").foregroundStyle(.secondary) }
                }
            } else if !failed { ProgressView("读取中…") }
            if failed { Button("读取失败，重试") { Task { await reload() } } }
        }
        .navigationTitle(round.map { "第 \($0.number) 次阅读" } ?? "阅读轮次").bookDetail()
        .task(id: model.generation) { await reload() }
        .sheet(isPresented: $adding) { NavigationStack { ManualEntryPage(runID: runID, model: model) } }
        .sheet(isPresented: $closing) { closingForm }
        .confirmationDialog("恢复为在读？", isPresented: Binding(get: { reopenCandidate != nil },
            set: { if !$0 { reopenCandidate = nil } }), titleVisibility: .visible, presenting: reopenCandidate) { candidate in
            Button("恢复为在读") {
                Task {
                    busy = true
                    defer { busy = false }
                    do { try await model.reopen(candidate); await reload() }
                    catch { actionFailed = true; await reload() }
                }
            }
        } message: { _ in
            Text("将移除本次结束日期，已有记录和书签保留。如需开始新轮次，请从版本页选择重读。")
        }
        .alert("无法恢复本轮", isPresented: $actionFailed) {
            Button("好", role: .cancel) {}
        } message: { Text("请检查轮次是否已在其他窗口更改。") }
    }

    @State private var closeFailed = false
    private var closingForm: some View {
        NavigationStack {
            Form {
                DatePicker("结束日期", selection: $closeDay, in: ...Date(), displayedComponents: .date)
                if closeFailed { Text("结束日期不能早于本轮已保存的记录。").foregroundStyle(.secondary) }
            }
            .navigationTitle(closeState.label).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { closing = false }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        Task {
                            busy = true
                            defer { busy = false }
                            do {
                                try await model.closeRound(id: runID, day: dayKey(closeDay), state: closeState)
                                closing = false
                                await reload()
                            } catch { closeFailed = true }
                        }
                    }.disabled(busy || model.busy)
                }
            }.interactiveDismissDisabled(busy)
        }
    }

    private func beginClosing(_ state: ReadingRoundState) {
        closeFailed = false
        closeState = state
        closeDay = Date()
        closing = true
    }

    @MainActor private func reload() async {
        do {
            let rounds = try await model.rounds(editionID)
            let records = try await model.entries(runID)
            try Task.checkCancellation()
            round = rounds.first { $0.id == runID }
            canReopen = rounds.first?.id == runID && round?.state != .active
            entries = records
            failed = round == nil
        } catch {
            if !Task.isCancelled { failed = true; round = nil; entries = [] }
        }
    }
}
private struct ManualEntryPage:View {
    let runID:String;@ObservedObject var model:BookModel;@Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var minutes = 30
    @State private var words = ""
    @State private var percent = ""
    @State private var error = false
    @State private var saving = false
    @State private var id = UUID().uuidString
    private var valid:Bool {(words.isEmpty || (Int(words).map{(0...100_000_000).contains($0)} ?? false)) && (percent.isEmpty || (Double(percent).map{$0.isFinite && (0...100).contains($0)} ?? false))}
    var body:some View {Form{DatePicker("日期",selection:$date,in:...Date(),displayedComponents:.date);Stepper("阅读时长 · \(minutes) 分钟",value:$minutes,in:1...1440);TextField("阅读字数（选填）",text:$words).keyboardType(.numberPad);TextField("当前进度 %（选填）",text:$percent).keyboardType(.decimalPad);if error{Text("记录未保存，请检查轮次、日期和时长。").foregroundStyle(.secondary)}}.navigationTitle("补录阅读").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)};ToolbarItem(placement:.confirmationAction){Button("保存"){Task{saving=true;defer{saving=false};do{try await model.addEntry(ManualReadingEntry(id:id,runID:runID,day:dayKey(date),zone:TimeZone.current.identifier,seconds:minutes*60,words:Int(words),progress:Double(percent).map{Int(($0*100).rounded())}));dismiss()}catch{self.error=true}}}.disabled(!valid || saving)}}.interactiveDismissDisabled(saving)}
}
private struct ManualRecordDetailPage:View {
    let entry:ManualReadingEntry;@ObservedObject var model:BookModel;@Environment(\.dismiss) private var dismiss
    @State private var current: ManualReadingEntry?
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var failed = false
    @State private var loaded = false
    var body:some View {List{if let value=current ?? (loaded ? nil:entry){Section{LabeledContent("日期",value:value.day);LabeledContent("时区",value:value.zone);LabeledContent("时长",value:duration(value.seconds));LabeledContent("字数",value:value.words.map{$0.formatted()} ?? "未提供");LabeledContent("进度",value:progress(value.progress))};Section{Button("编辑记录"){editing=true};Button("删除记录",role:.destructive){confirmDelete=true}}.disabled(saving || model.busy)}else{ContentUnavailableView("记录已移除",systemImage:"doc")};if failed{Button("重新读取"){Task{await reload()}}}}.navigationTitle("记录详情").bookDetail().task(id:model.generation){await reload()}.sheet(isPresented:$editing){if let value=current ?? (loaded ? nil:entry){NavigationStack{EditManualRecordPage(entry:value,model:model)}}}.confirmationDialog("删除这条手工记录？",isPresented:$confirmDelete,titleVisibility:.visible){Button("删除",role:.destructive){Task{guard let value=current ?? (loaded ? nil:entry) else{return};saving=true;defer{saving=false};do{try await model.deleteEntry(value);dismiss()}catch{failed=true}}}}}
    private func reload() async {do{current=try await model.entries(entry.runID).first{$0.id==entry.id};loaded=true;failed=false}catch{failed=true}}
}
private struct EditManualRecordPage:View {
    let entry:ManualReadingEntry;@ObservedObject var model:BookModel;@Environment(\.dismiss) private var dismiss
    @State private var day: String
    @State private var seconds: String
    @State private var words: String
    @State private var percent: String
    @State private var failed = false
    @State private var saving = false
    init(entry:ManualReadingEntry,model:BookModel){self.entry=entry;self.model=model;_day=State(initialValue:entry.day);_seconds=State(initialValue:String(entry.seconds));_words=State(initialValue:entry.words.map(String.init) ?? "");_percent=State(initialValue:entry.progress.map{String(format:"%.2f",Double($0)/100)} ?? "")}
    private var valid:Bool {(Int(seconds).map{(1...86400).contains($0)} ?? false) && (words.isEmpty || (Int(words).map{(0...100_000_000).contains($0)} ?? false)) && (percent.isEmpty || (Double(percent).map{$0.isFinite && (0...100).contains($0)} ?? false))}
    var body:some View {Form{TextField("日期 YYYY-MM-DD",text:$day).keyboardType(.numbersAndPunctuation);LabeledContent("时区",value:entry.zone);TextField("阅读时长（秒）",text:$seconds).keyboardType(.numberPad);TextField("字数（选填）",text:$words).keyboardType(.numberPad);TextField("进度 %（选填）",text:$percent).keyboardType(.decimalPad);if failed{Text("未保存。请检查记录日期与时长，或重新打开记录。").foregroundStyle(.secondary)}}.navigationTitle("编辑记录").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)};ToolbarItem(placement:.confirmationAction){Button("保存"){Task{guard valid,let seconds=Int(seconds) else{return};saving=true;defer{saving=false};do{let replacement=ManualReadingEntry(id:entry.id,runID:entry.runID,day:day,zone:entry.zone,seconds:seconds,words:Int(words),progress:Double(percent).map{Int(($0*100).rounded())});try await model.editEntry(entry,replacement:replacement);dismiss()}catch{failed=true}}}.disabled(!valid || saving || model.busy)}}.interactiveDismissDisabled(saving)}
}
private extension PersonalNoteKind {var label:String {switch self{case .note:return "笔记";case .quote:return "摘录";case .review:return "书评"}}}
private struct PersonalNotesPage:View {
    @ObservedObject var model:BookModel;let workID:String?
    @State private var items: [PersonalNote] = []
    @State private var query = ""
    @State private var loading = false
    @State private var more = true
    @State private var failed = false
    @State private var adding = false
    @State private var request = UUID()
    var body:some View {List{ForEach(items){note in NavigationLink{PersonalNoteDetailPage(initial:note,model:model)}label:{VStack(alignment:.leading,spacing:4){Text(note.title).font(.headline);Text(note.kind.label).font(.caption).foregroundStyle(.secondary);Text(note.body).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)}}};if more || failed{Button(failed ? "重试":"加载更多"){Task{await load(reset:failed)}}.disabled(loading)}}.overlay{if items.isEmpty && !loading && !more && !failed{ContentUnavailableView("暂无个人笔记",systemImage:"note.text")}}.searchable(text:$query,prompt:"标题、内容").navigationTitle("个人笔记").bookDetail().toolbar{if workID != nil{ToolbarItem(placement:.topBarTrailing){Button{adding=true}label:{Image(systemName:"square.and.pencil").accessibilityLabel("新建笔记")}.disabled(model.busy)}}}.sheet(isPresented:$adding){if let workID{NavigationStack{PersonalNoteEditor(workID:workID,model:model)}}}.task(id:"\(query)|\(model.generation)"){await load(reset:true)}}
    private func load(reset:Bool) async {if loading && !reset{return};let token=UUID();request=token;loading=true;failed=false;if reset{items=[];more=true};defer{if request==token{loading=false}};do{let next=try await model.personalNotes(workID:workID,query:query,offset:items.count);try Task.checkCancellation();guard request==token else{return};items+=next;more=next.count==100}catch{if request==token && !Task.isCancelled{failed=true}}}
}
private struct PersonalNoteDetailPage:View {
    let initial:PersonalNote;@ObservedObject var model:BookModel;@Environment(\.dismiss) private var dismiss
    @State private var current: PersonalNote?
    @State private var loaded = false
    @State private var editing = false
    @State private var remove = false
    @State private var saving = false
    @State private var failed = false
    var body:some View {List{if let note=current ?? (loaded ? nil:initial){Section{Text(note.title).font(.title2.bold());LabeledContent("类型",value:note.kind.label);LabeledContent("更新日期",value:String(note.modified.prefix(10)));Text(note.body).textSelection(.enabled)};Section{Button("编辑"){editing=true};Button("删除",role:.destructive){remove=true}}.disabled(saving || model.busy)}else{ContentUnavailableView("笔记已移除",systemImage:"note.text")};if failed{Button("重新读取"){Task{await reload()}}}}.navigationTitle("笔记详情").bookDetail().task(id:model.generation){await reload()}.sheet(isPresented:$editing){if let note=current ?? (loaded ? nil:initial){NavigationStack{PersonalNoteEditor(workID:note.workID,model:model,expected:note)}}}.confirmationDialog("删除此笔记？",isPresented:$remove,titleVisibility:.visible){Button("删除",role:.destructive){Task{guard let note=current ?? (loaded ? nil:initial) else{return};saving=true;defer{saving=false};do{try await model.deletePersonalNote(note);dismiss()}catch{failed=true}}}}}
    private func reload() async {do{current=try await model.personalNote(initial.id);loaded=true;failed=false}catch{failed=true}}
}
private struct PersonalNoteEditor:View {
    let workID:String,expected:PersonalNote?;@ObservedObject var model:BookModel;@Environment(\.dismiss) private var dismiss
    @State private var kind: PersonalNoteKind
    @State private var title: String
    @State private var content: String
    @State private var saving = false
    @State private var failed = false
    init(workID:String,model:BookModel,expected:PersonalNote?=nil){self.workID=workID;self.model=model;self.expected=expected;_kind=State(initialValue:expected?.kind ?? .note);_title=State(initialValue:expected?.title ?? "");_content=State(initialValue:expected?.body ?? "")}
    private var valid:Bool {optionalField(title) != nil && optionalField(content) != nil && title.utf8.count<=512 && content.utf8.count<=128*1024}
    var body:some View {Form{Picker("类型",selection:$kind){ForEach(PersonalNoteKind.allCases,id:\.self){Text($0.label).tag($0)}};TextField("标题",text:$title);Section("内容"){TextEditor(text:$content).frame(minHeight:220)};if failed{Text("未保存，请检查输入或重新打开笔记。").foregroundStyle(.secondary)}}.navigationTitle(expected==nil ? "新建笔记":"编辑笔记").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)};ToolbarItem(placement:.confirmationAction){Button("保存"){Task{saving=true;defer{saving=false};do{if let expected{try await model.editPersonalNote(expected,kind:kind,title:title,body:content)}else{try await model.addPersonalNote(workID:workID,kind:kind,title:title,body:content)};dismiss()}catch{failed=true}}}.disabled(!valid || saving || model.busy)}}.interactiveDismissDisabled(saving)}
}
private struct MonthlyReviewPage: View {
    @ObservedObject var model: BookModel
    @State private var anchor = Date()
    @State private var report: MonthlyReview?
    @State private var failed = false
    @State private var retry = 0
    private let calendar = Calendar(identifier: .gregorian)
    init(model: BookModel, date: Date = Date()) {
        self.model = model
        _anchor = State(initialValue: date)
    }
    private var key: String { String(dayKey(anchor).prefix(7)) }
    private func move(_ step: Int) {
        if let start = calendar.dateInterval(of: .month, for: anchor)?.start,
           let date = calendar.date(byAdding: .month, value: step, to: start) { anchor = date }
    }
    var body: some View {
        List {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("上个月").disabled(key <= "1900-01")
                Spacer()
                Text(anchor, format: .dateTime.year().month(.wide)).font(.headline)
                Spacer()
                Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel("下个月").disabled(calendar.isDate(anchor, equalTo: Date(), toGranularity: .month))
            }.buttonStyle(.borderless)
            if let report, report.month == key {
                NavigationLink("查看阅读日历") { ReadingCalendarPage(model: model, date: anchor) }
                Section("Reeden") {
                    LabeledContent("阅读时长", value: duration(report.source.seconds))
                    LabeledContent("阅读天数", value: String(report.source.days))
                    LabeledContent("读过的书", value: String(report.source.books))
                    if !report.source.daily.isEmpty { ReadingChart(days: report.source.daily) }
                    if !report.source.ranking.isEmpty {
                        NavigationLink("阅读排行") { RankingPage(rows: report.source.ranking, model: model) }
                    }
                }
                Section("手工记录") {
                    LabeledContent("阅读时长", value: duration(report.manualSeconds))
                    LabeledContent("阅读天数", value: String(report.manualDays))
                    LabeledContent("作品数", value: String(report.manualWorks))
                    LabeledContent("完成轮次", value: String(report.completedRounds))
                    LabeledContent("其中重读", value: String(report.completedRereads))
                    if report.manualDays > 0 {
                        NavigationLink("查看当月记录") {
                            ReadingActivityPage(model: model, mode: .history(month: report.month))
                        }
                    }
                }
            } else if failed {
                Button("读取失败，重试") { retry += 1 }
            } else { ProgressView("正在读取…") }
        }
        .navigationTitle("月度回顾").bookDetail()
        .task(id: "\(key)|\(model.generation)|\(retry)") {
            failed = false
            report = nil
            do {
                let value = try await model.monthlyReview(calendar.component(.year, from: anchor),
                                                          calendar.component(.month, from: anchor))
                try Task.checkCancellation()
                report = value
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct AnnualReviewPage: View {
    @ObservedObject var model: BookModel
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var review: AnnualReview?
    @State private var failed = false
    @State private var retry = 0
    @State private var manual = false
    private var currentYear: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.spacing) {
                Surface {
                    HStack {
                        Button { year -= 1 } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }.accessibilityLabel("上一年").disabled(year <= 1900)
                        Spacer()
                        Text(String(year)).font(.headline).monospacedDigit()
                        Spacer()
                        Button { year += 1 } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44)
                        }.accessibilityLabel("下一年").disabled(year >= currentYear)
                    }
                }
                if let review, review.year == year {
                    overview(review)
                    monthlyChart(review)
                    Surface {
                        NavigationLink("年度书籍排行") { RankingPage(rows: review.statistics.ranking, model: model) }
                        NavigationLink("作者排行") { ReviewGroupsPage(title: "作者排行", groups: review.authors) }
                        NavigationLink("标签排行（可重叠）") {
                            ReviewGroupsPage(title: "标签排行", groups: review.tags)
                        }
                    }
                    Surface {
                        NavigationLink {
                            AnnualPosterPage(data: AnnualPosterData(review: review))
                        } label: { Label("年度海报", systemImage: "photo") }
                        ShareLink(item: review.aggregateReport) {
                            Label("分享年度统计摘要", systemImage: "square.and.arrow.up")
                        }
                    }
                } else if failed { Button("读取失败，重试") { retry += 1 } }
                else { ProgressView("正在读取…") }
            }.padding(Design.spacing)
        }
        .background(Color(uiColor: .systemGroupedBackground)).navigationTitle("年度回顾").bookDetail()
        .task(id: "\(year)|\(model.generation)|\(retry)") {
            review = nil
            failed = false
            do {
                let result = try await model.review(year)
                try Task.checkCancellation()
                manual = result.statistics.seconds == nil && result.manualSeconds != nil
                review = result
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @ViewBuilder private func overview(_ review: AnnualReview) -> some View {
        let stats = review.statistics
        if stats.seconds != nil || stats.finished > 0 {
            Surface {
                Text("Reeden 年度阅读").font(.title3.bold())
                Text(duration(stats.seconds)).font(.largeTitle.bold()).monospacedDigit()
                LabeledContent("阅读天数", value: String(stats.days))
                LabeledContent("读过书籍", value: String(stats.books))
                LabeledContent("有完成日期", value: String(stats.finished))
                if let speed = review.wordsPerMinute, speed.isFinite {
                    LabeledContent("有字数记录的阅读速度", value: "\(speed.formatted(.number.precision(.fractionLength(0)))) 字/分钟")
                    LabeledContent("速度统计覆盖时长", value: duration(review.pairedSeconds))
                }
            }
        }
        if review.manualSeconds != nil || review.completedRounds > 0 {
            Surface {
                Text("手工阅读").font(.title3.bold())
                Text(duration(review.manualSeconds)).font(.largeTitle.bold()).monospacedDigit()
                LabeledContent("阅读天数", value: String(review.manualDays))
                LabeledContent("读完轮次", value: String(review.completedRounds))
                LabeledContent("其中重读", value: String(review.completedRereads))
            }
        }
    }

    private func monthlyChart(_ review: AnnualReview) -> some View {
        Surface {
            Text("月度阅读").font(.headline)
            Picker("时长来源", selection: $manual) {
                Text("Reeden").tag(false)
                Text("手工").tag(true)
            }.pickerStyle(.segmented)
            if (manual ? review.manualSeconds : review.statistics.seconds) == nil {
                ContentUnavailableView("本年度暂无该类时长", systemImage: "chart.bar")
            } else {
                Chart(review.months) { month in
                    if let seconds = manual ? month.manualSeconds : month.seconds {
                        BarMark(x: .value("月", String(month.month)), y: .value("小时", Double(seconds)/3600))
                            .foregroundStyle(Design.accent)
                    }
                }
                .chartXScale(domain: (1...12).map(String.init))
                .frame(height: 180)
            }
            NavigationLink("月度详情") {
                List(review.months) { item in
                    if let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: review.year,
                                                                                            month: item.month, day: 1)),
                       date <= Date() {
                        NavigationLink {
                            MonthlyReviewPage(model: model, date: date)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(item.month) 月").font(.headline)
                                LabeledContent("Reeden", value: duration(item.seconds))
                                LabeledContent("手工", value: duration(item.manualSeconds))
                                if item.completedRounds > 0 {
                                    Text("读完 \(item.completedRounds) 次 · 重读 \(item.completedRereads) 次")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }.navigationTitle("月度详情").bookDetail()
            }
        }
    }
}
private struct ReviewGroupsPage:View {let title:String,groups:[ReviewGroup];var body:some View{List(groups){g in LabeledContent(g.name,value:duration(g.seconds))}.overlay{if groups.isEmpty{ContentUnavailableView("暂无记录",systemImage:"chart.bar")}}.navigationTitle(title).bookDetail()}}

private struct BookThumbnail:View {
    let workID:String;@ObservedObject var model:BookModel;let width:CGFloat,height:CGFloat
    @State private var image:UIImage?
    var body:some View {ZStack{RoundedRectangle(cornerRadius:8).fill(Design.accent.opacity(0.13));if let image{Image(uiImage:image).resizable().scaledToFit()}else{Image(systemName:"book.closed").font(.title2).foregroundStyle(Design.accent)}}.frame(width:width,height:height).clipShape(RoundedRectangle(cornerRadius:8)).accessibilityHidden(true).task(id:"\(workID)|\(model.generation)"){let data=try? await model.cover(workID);guard !Task.isCancelled else{return};image=data.flatMap{LocalCoverImage.preview($0)}}}
}
private struct CoverEditorPage:View {
    let workID:String;@ObservedObject var model:BookModel
    @State private var choosing = false
    @State private var busy = false
    @State private var failed = false
    @State private var remove = false
    var body:some View {List{Section{HStack{Spacer();BookThumbnail(workID:workID,model:model,width:148,height:210);Spacer()}.padding(.vertical,12)};Section{Button{choosing=true}label:{Label("选择封面图片",systemImage:"photo")}.disabled(busy || model.busy);Button("移除自定义封面",role:.destructive){remove=true}.disabled(busy || model.busy);if failed{Text("封面未更新，请选择有效图片后重试。") .foregroundStyle(.secondary)}}}.navigationTitle("书籍封面").bookDetail().fileImporter(isPresented:$choosing,allowedContentTypes:[.image],allowsMultipleSelection:false){result in if case .success(let urls)=result,let url=urls.first{Task{busy=true;defer{busy=false};do{try await model.setCover(workID,url:url);failed=false}catch{failed=true}}}}.confirmationDialog("移除自定义封面？",isPresented:$remove,titleVisibility:.visible){Button("移除",role:.destructive){Task{do{try await model.removeCover(workID);failed=false}catch{failed=true}}}}}
}

private struct StatsLoadKey:Equatable {let range:String,from:String?,to:String?,generation:Int,filter:ReadingStatisticsFilter}
private extension StatisticsFacet {
    var label:String {switch self{case .author:return "作者";case .format:return "文件格式";case .category:return "分类";case .tag:return "标签"}}
}
private struct StatisticsFilterPage:View {
    @ObservedObject var model:BookModel;@Binding var filter:ReadingStatisticsFilter
    var body:some View {List {
        Section {ForEach(StatisticsFacet.allCases,id:\.self){facet in NavigationLink{StatisticsOptionPage(model:model,facet:facet,filter:$filter)}label:{LabeledContent(facet.label,value:hasValue(facet) ? "已选择":"全部")}}}
        Section{Button("清除筛选"){filter = .all}.disabled(filter == .all)}
    }.navigationTitle("统计筛选").bookDetail()}
    private func hasValue(_ facet:StatisticsFacet)->Bool {switch facet{case .author:return filter.author != nil;case .format:return filter.format != nil;case .category:return filter.categoryID != nil;case .tag:return filter.tagID != nil}}
}
private struct StatisticsOptionPage:View {
    @ObservedObject var model:BookModel;let facet:StatisticsFacet;@Binding var filter:ReadingStatisticsFilter
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var items: [StatisticsOption] = []
    @State private var more = false
    @State private var failed = false
    @State private var loading = false
    @State private var token = UUID()
    private var selected:String? {switch facet{case .author:return filter.author;case .format:return filter.format;case .category:return filter.categoryID;case .tag:return filter.tagID}}
    var body:some View {List {
        Button{choose(nil)}label:{label("全部",selected==nil)}
        ForEach(items){option in Button{choose(option.id)}label:{label(option.name,selected==option.id)}}
        if more || failed {Button(failed ? "重试":"加载更多"){Task{await load(reset:failed)}}.disabled(loading)}
    }.navigationTitle(facet.label).bookDetail().searchable(text:$query).task(id:query){await load(reset:true)}}
    private func label(_ title:String,_ checked:Bool)->some View {HStack{Text(title).foregroundStyle(.primary);Spacer();if checked{Image(systemName:"checkmark").foregroundStyle(Design.accent)}}}
    private func choose(_ id:String?){switch facet{case .author:filter.author=id;case .format:filter.format=id;case .category:filter.categoryID=id;case .tag:filter.tagID=id};dismiss()}
    private func load(reset:Bool) async {if !reset && loading{return};let request=UUID();token=request;loading=true;failed=false;if reset{items=[];more=false};defer{if token==request{loading=false}};do{let page=try await model.statisticsOptions(facet,query:query,offset:items.count);try Task.checkCancellation();guard token==request else{return};items+=page;more=page.count==100}catch{if token==request && !Task.isCancelled{failed=true}}}
}
private struct SmartShelfPage:View {
    @ObservedObject var model:BookModel;@State private var shelves: [SmartShelf] = []
    @State private var editing: SmartShelf?
    @State private var deleting: SmartShelf?
    @State private var create = false
    @State private var failed = false
    var body:some View {List {
        ForEach(shelves){shelf in NavigationLink{ShelfResults(model:model,heading:shelf.name,category:shelf.categoryID,initialFilter:shelf.filter,initialSort:shelf.sort,initialQuery:shelf.query)}label:{Label(shelf.name,systemImage:"square.stack")}.swipeActions(edge:.trailing,allowsFullSwipe:false){Button("删除",role:.destructive){deleting=shelf};Button("编辑"){editing=shelf}.tint(.indigo)}}
        if failed{Button("重试"){Task{await reload()}}}
    }.overlay{if shelves.isEmpty && !failed{ContentUnavailableView("暂无自定义书架",systemImage:"square.stack")}}.navigationTitle("自定义智能书架").bookDetail().toolbar{ToolbarItem(placement:.topBarTrailing){Button{create=true}label:{Image(systemName:"plus").accessibilityLabel("新建智能书架")}}}.task(id:model.generation){await reload()}.sheet(isPresented:$create){NavigationStack{SmartShelfEditor(model:model,expected:nil)}}.sheet(item:$editing){shelf in NavigationStack{SmartShelfEditor(model:model,expected:shelf)}}.confirmationDialog("删除此书架？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible,presenting:deleting){shelf in Button("删除",role:.destructive){Task{do{try await model.deleteShelf(shelf);await reload()}catch{failed=true}}}}}
    private func reload() async {do{shelves=try await model.smartShelves();failed=false}catch{failed=true}}
}
private struct SmartShelfEditor:View {
    @ObservedObject var model:BookModel;let expected:SmartShelf?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var query: String
    @State private var filter: ShelfFilter
    @State private var sort: ShelfSort
    @State private var category: String?
    @State private var saving = false
    @State private var failed = false
    init(model:BookModel,expected:SmartShelf?){self.model=model;self.expected=expected;_name=State(initialValue:expected?.name ?? "");_query=State(initialValue:expected?.query ?? "");_filter=State(initialValue:expected?.filter ?? .all);_sort=State(initialValue:expected?.sort ?? .title);_category=State(initialValue:expected?.categoryID)}
    var body:some View {Form {
        Section{TextField("书架名称",text:$name);TextField("书名、作者、ISBN 或标签",text:$query)}
        Section{Picker("阅读状态",selection:$filter){ForEach(ShelfFilter.allCases,id:\.self){Text($0.label).tag($0)}};Picker("排序",selection:$sort){ForEach(ShelfSort.allCases,id:\.self){Text($0.label).tag($0)}};Picker("分类",selection:$category){Text("全部分类").tag(String?.none);ForEach(model.categories){c in Text(c.name).tag(Optional(c.id))}}}
        if failed{Text("未保存，请检查名称或筛选条件。 ").foregroundStyle(.secondary)}
    }.navigationTitle(expected == nil ? "新建书架":"编辑书架").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(saving)};ToolbarItem(placement:.confirmationAction){Button("保存"){Task{saving=true;defer{saving=false};do{try await model.saveShelf(expected,name:name,query:query,filter:filter,sort:sort,category:category);dismiss()}catch{failed=true}}}.disabled(saving || model.busy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.utf8.count>120 || query.utf8.count>2048)}}.interactiveDismissDisabled(saving)}
}
#endif
