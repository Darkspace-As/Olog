import XCTest
@testable import PlayLog

final class ComputerMetricsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var period: ComputerPeriod { ComputerPeriod(now: now) }

    private func session(_ start: Int64, _ end: Int64, _ observed: Int64) -> AgentObservedSession {
        AgentObservedSession(id: "s", game_id: "g", installation_id: "i", end_reason: "exit",
                             start_ms: start, end_ms: end, observed_run_ms: observed,
                             foreground_observed_ms: 0, foreground_known_ms: 0)
    }

    private func sheet(_ id: String, _ n: Int, _ total: Int, complete: Bool = true) -> AgentMedalSheet {
        AgentMedalSheet(game_id: "g", profile_id: id, product_id: "50", source: "cache",
                        observed_at: 100, read_at: 110, earned: n, total: total, complete: complete, entries: [])
    }

    private func game(_ title: String, _ machine: String, ms: Int64?, product: String? = "50",
                      medals: [AgentMedalSheet] = []) -> ComputerGame {
        let g = AgentGame(id: "g", title: title, platform: "Local", enabled: true)
        let links = product.map { ["p": AgentRecord(cursor: 1, row: AgentProduct(game_id: "g", provider: "Steam", product_id: $0, profile_id: nil))] } ?? [:]
        let sessions = ms.map { ["s": AgentRecord(cursor: 1, row: session(period.end - $0, period.end, $0))] } ?? [:]
        let archive = AgentDeviceArchive(
            achievements: Dictionary(uniqueKeysWithValues: medals.map { ($0.id, AgentRecord(cursor: 1, row: $0)) }),
            games: ["g": AgentRecord(cursor: 1, row: g)], installations: [:], products: links, sessions: sessions,
            assets: [:], media_events: [:], save_versions: [:], steam_history: [:], steam_builds: [:],
            steam_shortcuts: [:], steam_details: [:], legacy: [:])
        let index = AgentArchiveIndex(version: 1, receipts: [:], cursors: [:], devices: [machine: archive])
        return ComputerSnapshot.make(index, receipts: []).games[0]
    }

    func testBoundaryAndPartialObservation() {
        let span = period, a = span.start, b = span.end
        XCTAssertNil(span.observed([]))
        XCTAssertEqual(span.observed([session(a-2000,a,2000), session(b,b+2000,2000)]), 0)
        XCTAssertEqual(span.observed([session(a-2000,a+2000,4000), session(b-600,b+600,1200)]), 2600)
        XCTAssertEqual(span.observed([session(a+100,a+2000,123)]), 123)
        XCTAssertNil(span.observed([session(a-2000,a+2000,300)]))
        XCTAssertNil(span.observed([session(b-2000,b+2000,300)]))
        XCTAssertEqual(ComputerPeriod.sum(.max,1), Int64.max)
    }

    func testLocalCalendarAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12)))
        let span = ComputerPeriod(now: date, calendar: calendar)
        XCTAssertEqual(span.end-span.start, Int64((13*24+12-1)*3_600_000))
    }

    func testAccountsRemainSeparate() {
        let records = [sheet("a", 6, 10),sheet("b", 4, 10),sheet("c", 10, 10, complete: false)]
        let first = game("A", "1", ms: nil, medals: records)
        XCTAssertEqual(first.medals, 3)
        XCTAssertEqual(first.bestSheet?.earned, 6)
        XCTAssertFalse(first.perfect)
        XCTAssertFalse(sheet("d",0,0).isPerfect)
        XCTAssertFalse(sheet("e",1,1,complete: false).isPerfect)
        let perfect = game("A", "2", ms: nil, medals: records + [sheet("d",1,1)])
        XCTAssertTrue(perfect.perfect)
        let info = ComputerOverview([first,perfect], period: period)
        XCTAssertEqual(info.perfect, 1)
        XCTAssertEqual(ComputerFilter(tab: .perfect).results(info.lines, ratings: [:]).map(\.id), [perfect.id])
    }

    func testPriceCoverageAndUnknownTime() {
        let games = [game("A", "1", ms: 90_000), game("A", "2", ms: 60_000), game("A", "3", ms: nil, product: nil)]
        let info = ComputerOverview(games, period: period)
        let product = GroupMember(platform: "steam", appId: "50")
        XCTAssertEqual(info.priceCount, 2)
        XCTAssertEqual(info.estimate([product: 5800]).cents, 5800)
        XCTAssertEqual(info.estimate([product: 5800]).count, 1)
        XCTAssertEqual(info.estimate([product: 0]).cents, 0)
        XCTAssertNil(info.estimate([product: -1]).cents)
        XCTAssertNil(info.estimate([:]).cents)
        XCTAssertEqual(info.played, 150_000)
        XCTAssertEqual(info.measured, 2)
        XCTAssertNil(info.lines[2].recent)
        XCTAssertNil(ComputerOverview([], period: period).played)
        XCTAssertNil(game("A","4",ms:nil,product:"-5").steamID)
    }

    func testSearchSortAndRatingIsolation() {
        let a = game("Echo 10", "1", ms: 9_000, medals: [sheet("x",1,4)])
        let b = game("Echo 2", "2", ms: 1_000, medals: [sheet("y",3,4)])
        let c = game("无记录", "3", ms: nil)
        let lines = ComputerOverview([c,a,b], period: period).lines
        var filter = ComputerFilter()
        let scores = [b.id: 9]
        func ids() -> [String] { filter.results(lines, ratings: scores).map(\.id) }
        XCTAssertEqual(ids(), [a.id,b.id,c.id])
        filter.select(.total)
        XCTAssertEqual(ids(), [b.id,a.id,c.id])
        filter.select(.recent)
        XCTAssertEqual(ids(), [a.id,b.id,c.id])
        filter.query = " ECHO "
        filter.select(.name)
        XCTAssertEqual(ids(), [b.id,a.id])
        filter.select(.name)
        XCTAssertEqual(ids(), [a.id,b.id])
        filter.select(.achievement)
        XCTAssertEqual(ids(), [b.id,a.id])
        filter.tab = .rated
        XCTAssertEqual(ids(), [b.id])
        filter.query = "不存在"
        XCTAssertTrue(ids().isEmpty)
    }

    func testEditionIdentityAndFilters() {
        let local = game("A", "1", ms: 1000)
        var owned = Session(id: "owned", title: "A", platform: "Steam", device: "", start: 0, end: 0, rev: 1, kind: "library")
        let played = Session(id: "play", title: "A", platform: "Steam", device: "", start: 0, end: 2, rev: 1, appId: "50")
        let separate = GameEditionSet.catalogue([played,owned], groups: [], games: [local])
        XCTAssertEqual(separate.count, 2)
        XCTAssertEqual(separate.filter(EditionScope.platform.includes).count, 1)
        XCTAssertEqual(separate.filter(EditionScope.computer.includes).count, 1)
        owned.appId = "50"
        let joined = GameEditionSet.catalogue([played,owned], groups: [], games: [local])
        XCTAssertEqual(joined.count, 1)
        XCTAssertTrue(EditionScope.multiple.includes(joined[0]))
        XCTAssertFalse(EditionScope.computer.includes(joined[0]))
        XCTAssertFalse(EditionScope.platform.includes(joined[0]))
        owned.deleted = true
        XCTAssertEqual(GameEditionSet.catalogue([owned], groups: [], games: [local]).first?.online.count, 0)
    }

    func testPersistenceAndStaleWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("ratings.json")
        let old = try ComputerRatingFile(url: file)
        let current = try old.setting("pc1:g", value: 8).setting("pc2:g", value: 4)
        XCTAssertEqual(try ComputerRatingFile(url: file).values, ["pc1:g":8, "pc2:g":4])
        XCTAssertThrowsError(try old.setting("pc1:g", value: 1))
        XCTAssertThrowsError(try current.setting("pc1:g", value: 11))
        let cleared = try current.setting("pc1:g", value: nil)
        XCTAssertEqual(cleared.values, ["pc2:g":4])
        let broken = Data("corrupt".utf8)
        try broken.write(to: file)
        XCTAssertThrowsError(try ComputerRatingFile(url: file))
        XCTAssertThrowsError(try cleared.setting("pc2:g", value: 9))
        XCTAssertEqual(try Data(contentsOf: file), broken)
    }

    func testClearReopenAndProtectNote() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let note = ComputerNoteFile(url: directory.appendingPathComponent("note.txt"))
        try note.save("第一条", expecting: "")
        XCTAssertThrowsError(try note.save("覆盖", expecting: ""))
        try note.save("", expecting: "第一条")
        XCTAssertEqual(try note.read(), "")
        try note.save("新手记", expecting: "")
        XCTAssertEqual(try note.read(), "新手记")
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: note.url)
        XCTAssertThrowsError(try ComputerNoteFile(url: link).read())
        XCTAssertThrowsError(try ComputerNoteFile(url: link).save("", expecting: "新手记"))
    }
}
