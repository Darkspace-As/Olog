import SwiftUI
import UserNotifications

/// Local edits are independent of the imported archive. Each write checks
/// the version that the editor actually read, including clears.
struct ComputerRatingFile {
    static let writeLock=NSLock()
    let url: URL
    private static let limit = 2_000_000
    private let original: Data?
    let values: [String:Int]

    init(url: URL) throws {
        self.url = url
        let bytes = try TransferDisk.readIfPresent(url, limit: Self.limit)
        original = bytes
        values = try bytes.map { try JSONDecoder().decode([String:Int].self, from: $0) } ?? [:]
        guard values.values.allSatisfy({ (1...10).contains($0) }) else { throw TransferFailure.invalid }
    }

    private init(url: URL, original: Data, values: [String:Int]) {
        self.url = url
        self.original = original
        self.values = values
    }

    func setting(_ key: String, value: Int?) throws -> Self {
        ComputerRatingFile.writeLock.lock()
        defer {ComputerRatingFile.writeLock.unlock()}
        guard value.map({ (1...10).contains($0) }) ?? true else { throw TransferFailure.invalid }
        var next = values
        next[key] = value
        let bytes = try JSONEncoder().encode(next)
        guard bytes.count <= Self.limit else { throw TransferFailure.large }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard try TransferDisk.readIfPresent(url, limit: Self.limit) == original else { throw TransferFailure.changedFile }
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        return Self(url: url, original: bytes, values: next)
    }
}

struct ComputerNoteFile {
    let url: URL

    func read() throws -> String {
        // Legacy cleared notes are valid zero-byte files. Never follow links.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           attrs[.type] as? FileAttributeType == .typeRegular,
           (attrs[.size] as? NSNumber)?.intValue == 0 { return "" }
        guard let data = try TransferDisk.readIfPresent(url, limit: 1_048_576) else { return "" }
        guard let text = String(data: data, encoding: .utf8) else { throw TransferFailure.invalid }
        return text
    }

    func save(_ draft: String, expecting initial: String) throws {
        ComputerRatingFile.writeLock.lock()
        defer {ComputerRatingFile.writeLock.unlock()}
        guard try read() == initial else { throw TransferFailure.changedFile }
        let data = Data(draft.utf8)
        guard data.count <= 1_048_576 else { throw TransferFailure.large }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

private struct ReminderFailure: LocalizedError {
    let description: String
    var errorDescription: String? { description }
}

/// Phone-only preferences. Never mutate the exchange data or an online profile.
@MainActor final class ComputerPersonal: ObservableObject {
    @Published private(set) var ratings = [String:Int]()
    @Published private(set) var reminders = [String:Date]()
    @Published private(set) var covers = [GroupMember:Session]()
    @Published private(set) var quotes = [GroupMember:Int]()
    @Published private(set) var ratingsError: String?
    private let file: URL
    private var sheet: ComputerRatingFile?
    private var ratingRead = UUID()
    private var reminderRead = UUID()

    init(folder: URL = .applicationSupportDirectory) {
        file = folder.appending(path: "PlayLogComputerNotes/ratings-v1.json")
    }

    func loadRatings() async {
        let token = UUID()
        ratingRead = token
        let url = file
        do {
            let current = try await Task.detached(priority: .userInitiated) {
                try ComputerRatingFile(url: url)
            }.value
            guard !Task.isCancelled, ratingRead == token else { return }
            sheet = current
            ratings = current.values
            ratingsError = nil
        } catch {
            guard !Task.isCancelled, ratingRead == token else { return }
            sheet = nil
            ratings = [:]
            ratingsError = "评分暂时无法读取"
        }
    }

    func rate(_ key: String, value: Int?) throws {
        guard let sheet else { throw TransferFailure.invalid }
        let saved = try sheet.setting(key, value: value)
        ratingRead = UUID()
        self.sheet = saved
        ratings = saved.values
    }

    func resolve(_ games: [ComputerGame], visible: [Session], catalogue: CatalogueVersionIndex) async {
        covers = [:]
        quotes = [:]
        guard !games.isEmpty else { return }
        let (matches, prices) = await Task.detached(priority: .userInitiated) {
            let products = Set(games.compactMap(\.product))
            var images = [GroupMember:Session](), amounts = [GroupMember:Int]()
            for row in visible where row.kind == "library" && row.deleted != true {
                guard let id = row.appId, !id.isEmpty else { continue }
                let member = GroupMember(platform: row.platform.lowercased(), appId: id)
                guard products.contains(member) else { continue }
                if images[member] == nil || images[member]?.cover == nil { images[member] = row }
                if let cents = catalogue.record(row)?.listCNY, (0...100_000_000).contains(cents) {
                    amounts[member] = cents
                }
            }
            return (images, amounts)
        }.value
        guard !Task.isCancelled else { return }
        covers = matches
        var result = prices
        for game in games {
            if let id = game.steamID, let product = game.product, let price = AccountPriceBook.shared.steamQuote(id) {
                if result[product] == nil || AccountPriceBook.shared.steamQuoteIsRecent(id) { result[product] = price }
            }
        }
        quotes = result
    }

    // Only a deliberate catalogue refresh sends public app IDs. No device,
    // account, local title, save, screenshot or play history is sent.
    func updatePrices(_ games: [ComputerGame]) async throws -> Int {
        let ids = Set(games.compactMap(\.steamID)).sorted()
        var updates = [Int:Int]()
        for i in stride(from: 0, to: ids.count, by: 40) {
            if i > 0 { try await Task.sleep(for: .seconds(1)) }
            try Task.checkCancellation()
            let batch = Array(ids[i..<min(i+40,ids.count)])
            let prices = try await ReferencePrices.shared.quotes(batch, refresh: true)
            updates.merge(prices) { _, new in new }
        }
        try Task.checkCancellation()
        AccountPriceBook.shared.rememberSteamQuotes(updates)
        var result = quotes
        for (id, cents) in updates { result[GroupMember(platform: "steam", appId: String(id))] = cents }
        quotes = result
        return updates.count
    }

    func price(_ game: ComputerGame) -> Int? { game.product.flatMap { quotes[$0] } }

    nonisolated static func reminderID(_ id: String) -> String { "playlog.pc." + agentHash(Data(id.utf8)) }
    private func identifier(_ game: ComputerGame) -> String { Self.reminderID(game.id) }
    func date(_ game: ComputerGame) -> Date? {
        guard !reminders.isEmpty, let date = reminders[identifier(game)], date > Date() else { return nil }
        return date
    }

    func refreshReminders() async {
        let token = UUID()
        reminderRead = token
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        var result = [String:Date]()
        for request in pending where request.identifier.hasPrefix("playlog.pc.") {
            if let trigger = request.trigger as? UNCalendarNotificationTrigger, let date = trigger.nextTriggerDate() {
                result[request.identifier] = date
            }
        }
        if !Task.isCancelled && reminderRead == token { reminders = result }
    }

    func schedule(_ game: ComputerGame, at date: Date) async throws {
        guard date > Date() else { throw ReminderFailure(description: "请选择未来的时间") }
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw ReminderFailure(description: "请在系统设置中允许 OneLog 发送通知")
        }
        var components = Calendar.current.dateComponents([.year,.month,.day,.hour,.minute], from: date)
        components.timeZone = .current
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        guard let next = trigger.nextTriggerDate(), next > Date() else {
            throw ReminderFailure(description: "请选择未来的时间")
        }
        let content = UNMutableNotificationContent()
        content.title = game.game.title
        content.body = "游玩提醒"
        content.sound = .default
        let key = identifier(game)
        let request = UNNotificationRequest(identifier: key, content: content, trigger: trigger)
        try await center.add(request)
        reminderRead = UUID()
        reminders[key] = next
    }

    func cancel(_ game: ComputerGame) {
        let key = identifier(game)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [key])
        reminderRead = UUID()
        reminders[key] = nil
    }
}

struct ComputerDataScope: ViewModifier {
    let snapshot: ComputerSnapshot
    let visible: [Session]
    let catalogue: CatalogueVersionIndex
    @EnvironmentObject private var personal: ComputerPersonal
    @Environment(\.scenePhase) private var phase
    private struct Request: Equatable {
        let revision: UUID
        let visible: [Session]
        let catalogue: CatalogueVersionIndex
    }
    func body(content: Content) -> some View {
        content.task(id: Request(revision: snapshot.revision, visible: visible, catalogue: catalogue)) {
            await personal.resolve(snapshot.games, visible: visible, catalogue: catalogue)
        }.task(id: phase) {
            if phase == .active {
                await personal.loadRatings()
                await personal.refreshReminders()
            }
        }
    }
}
