import XCTest
@testable import PlayLog

final class ProfileShelfTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func copy(_ id: String, minutes: Int? = nil, platform: String = "Steam") -> Session {
        Session(id: id, title: "Test " + id, platform: platform, device: "test",
                start: 0, end: 0, rev: 1, account: "A", kind: "library", appId: id, minutes: minutes)
    }
    private func computer(_ id: String, ms: Int64) -> ComputerGame {
        let archive = AgentDeviceArchive(games: [:], installations: [:], products: [:], sessions: [:], assets: [:],
            media_events: [:], save_versions: [:], steam_history: [:], steam_builds: [:],
            steam_shortcuts: [:], steam_details: [:], legacy: [:])
        let row = AgentObservedSession(id: id, game_id: "71", installation_id: "one", end_reason: "exit",
            start_ms: 1_799_999_999_000 - ms, end_ms: 1_799_999_999_000, observed_run_ms: ms,
            foreground_observed_ms: 0, foreground_known_ms: 0)
        return ComputerGame(device: id, game: AgentGame(id: "71", title: "星露谷物语", platform: "Local", enabled: true),
            archive: archive, product: GroupMember(platform: "steam", appId: "71"), playedMS: ms, latest: 1_799_999_999,
            media: 0, saves: 1, medals: 0, thumbnail: nil, observations: [row])
    }
    private func line(_ item: GameEditionSet) -> WorkLine {
        WorkLine(item, catalogue: CatalogueVersionIndex([]), period: ComputerPeriod(now: now), quotes: [:], ledger: nil)
    }

    func testAchievementNeverRepresentsTime() throws {
        let progress = ShelfAwards(earned: 2, total: 6)
        XCTAssertEqual(try XCTUnwrap(progress.ratio), 1.0/3, accuracy: 0.000001)
        XCTAssertNotEqual(progress.ratio, 13.4/15)
        XCTAssertNil(ShelfAwards(earned: 2, total: 6, complete: false).ratio)
        XCTAssertNil(ShelfAwards(earned: 7, total: 6).ratio)
        XCTAssertNil(ShelfAwards(earned: 0, total: 0).ratio)
        XCTAssertEqual(ShelfAwards(earned: 0, total: 6).ratio, 0)
        XCTAssertEqual(ShelfAwards.best([progress,ShelfAwards(earned: 3, total: 6)]).ratio, 0.5)
    }
    func testNumericAndAlphabeticalOrder() {
        for key in ["总时长","两周时长","成就","评分","名称"] {
            let first = ProfileMetric.nextOrder(key, current: "最近活动")
            XCTAssertEqual(first, key)
            XCTAssertEqual(ProfileMetric.ascending(first), key == "名称")
            let next = ProfileMetric.nextOrder(key, current: first)
            XCTAssertNotEqual(ProfileMetric.ascending(first), ProfileMetric.ascending(next))
            XCTAssertEqual(ProfileMetric.nextOrder(key, current: next), key)
        }
        XCTAssertEqual(ProfileMetric.nextOrder("总时长", current: "记录时长"), "总时长")
        XCTAssertEqual(ProfileMetric.nextOrder("成就", current: "奖杯进度↑"), "成就")
    }
    func testUnknownIsDistinctFromZero() {
        XCTAssertEqual(ProfileMetric.time(nil), "—")
        XCTAssertEqual(ProfileMetric.time(-1), "—")
        XCTAssertEqual(ProfileMetric.time(0), "0 分")
        XCTAssertEqual(ProfileMetric.time(59_000), "59 秒")
        XCTAssertEqual(ProfileMetric.milliseconds(Int.max), Int64.max)
        XCTAssertEqual(ProfileMetric.milliseconds(10), 600_000)
        let x = line(GameEditionSet(id: "x", title: "X", online: [copy("1")]))
        let y = line(GameEditionSet(id: "y", title: "Y", online: [copy("2", minutes: 0)]))
        XCTAssertEqual(WorkFilter(order: "总时长↑").results([x,y]).map(\.id), ["y","x"])
        XCTAssertEqual(WorkFilter(order: "总时长").results([x,y]).map(\.id), ["y","x"])
        XCTAssertEqual(WorkSummary([x,y]).measured, 1)
        XCTAssertNil(WorkSummary([x]).played)
        XCTAssertNil(WorkSummary([x]).value)
    }
    func testExplicitMarksArePerComputerAndReversible() throws {
        let a = computer("desktop", ms: 3_000), b = computer("laptop", ms: 5_000)
        let encoded = try XCTUnwrap(LocalGameMarks.toggling(a.id, in: Data()))
        let marks = try XCTUnwrap(LocalGameMarks.decode(encoded))
        XCTAssertTrue(DesktopFacet.marked.includes(a, reminders: [], marked: marks))
        XCTAssertFalse(DesktopFacet.marked.includes(b, reminders: [], marked: marks))
        XCTAssertTrue(DesktopFacet.saves.includes(b, reminders: [], marked: marks))
        XCTAssertFalse(DesktopFacet.offline.includes(b, reminders: [], marked: marks))
        let cleared = try XCTUnwrap(LocalGameMarks.toggling(a.id, in: encoded))
        XCTAssertEqual(LocalGameMarks.decode(cleared), [])
        XCTAssertNil(LocalGameMarks.toggling(a.id, in: Data("broken".utf8)))
    }
    func testOwnershipNeverInferredFromListPrice() {
        var book = GamePurchases()
        book.record("a", amount: nil, kind: .purchased)
        book.record("b", amount: nil, kind: .shared)
        book.record("c", amount: nil, kind: .claimed)
        book.record("d", amount: 1299, kind: nil)
        book.record("e", amount: 0, kind: nil)
        XCTAssertEqual(["a","b","c","d","e","f"].filter { ShelfOwnership.paid.accepts($0,ledger:book) }, ["a","d"])
        XCTAssertTrue(ShelfOwnership.other.accepts("e", ledger: book))
        XCTAssertTrue(ShelfOwnership.shared.accepts("b", ledger: book))
        XCTAssertTrue(ShelfOwnership.free.accepts("c", ledger: book))
        XCTAssertFalse(ShelfOwnership.paid.accepts("f", ledger: nil))
    }
    func testMergedCopiesKeepSourceIdentity() throws {
        let a = computer("desktop", ms: 3_600_000), b = computer("laptop", ms: 2_000)
        let row = copy("71", minutes: 90)
        var profile = BrowserProfile(site: .steam, alias: "A", id: UUID())
        try profile.receive([Candidate(title: row.title, appId: "71", cover: "", earned: 2, total: 6,
                                       fortnight: 5, listCNY: 15000)])
        var ledger = GamePurchases()
        ledger.record(row.id, amount: 4999, kind: .purchased)
        let items = GameEditionSet.catalogue([row], groups: [], games: [a,b])
        XCTAssertEqual(items.count, 1)
        let merged = WorkLine(try XCTUnwrap(items.first), catalogue: CatalogueVersionIndex([profile]),
                              period: ComputerPeriod(now: now), quotes: [try XCTUnwrap(a.product):12000],
                              ledger: ledger, marked: [b.id])
        XCTAssertEqual(merged.platform, 5_400_000)
        XCTAssertEqual(merged.total, 5_400_000)
        XCTAssertEqual(merged.local, 3_600_000)
        XCTAssertEqual(merged.recent, 3_600_000)
        XCTAssertEqual(merged.awards.label, "2/6")
        XCTAssertEqual(merged.price, 15000)
        XCTAssertTrue(merged.labels.contains("含假入库版本"))
        XCTAssertTrue(merged.labels.contains { $0.hasPrefix("个人购买") })
        let stats = WorkSummary([merged])
        XCTAssertEqual(stats.platforms, 1)
        XCTAssertEqual(stats.desktops, 2)
        XCTAssertEqual(stats.multiple, 1)
        XCTAssertEqual(stats.perfect, 0)
        XCTAssertEqual(stats.value, 15000)
        XCTAssertEqual(WorkFilter(scope: .multiple, query: "星露").results([merged]).count, 1)
        XCTAssertTrue(WorkFilter(scope: .computer).results([merged]).isEmpty)
        XCTAssertTrue(WorkFilter(scope: .platform).results([merged]).isEmpty)
        XCTAssertTrue(WorkFilter(source: "GOG").results([merged]).isEmpty)
        XCTAssertEqual(WorkFilter(source: "本地", awardsOnly: true).results([merged]).count, 1)
    }
    func testPlatformLifetimeDoesNotBorrowRecordedFortnight() {
        var a = copy("a")
        a.kind = nil; a.start = 1_799_999_400; a.end = 1_800_000_000
        let item = line(GameEditionSet(id: "z", title: "Zero", online: [copy("a", minutes: 0)], sessions: [a]))
        XCTAssertEqual(item.total, 0)
        XCTAssertEqual(item.recordedMS, 600_000)
        XCTAssertNil(item.recent)
        let short = ProfileMetric.playback(platform: nil, fortnight: nil, recorded: 59_000, recent: 59_000)
        XCTAssertEqual(ProfileMetric.time(short.total), "59 秒")
        XCTAssertEqual(short.total, short.recent)
        XCTAssertNil(ProfileMetric.playback(platform: 0, fortnight: 20, recorded: nil, recent: nil).recent)
    }
    func testImportedLocalNameMatchesSourceWithoutChangingEditionScope() {
        let imported = copy("local", platform: "本地")
        let only = line(GameEditionSet(id: "a", title: "A", online: [imported]))
        let both = line(GameEditionSet(id: "b", title: "B", online: [imported], local: [computer("pc", ms: 1000)]))
        XCTAssertEqual(both.work.sources, "本地")
        XCTAssertEqual(WorkSummary([only,both]).distribution.first?.1, 3)
        XCTAssertEqual(WorkFilter(source: "本地").results([only,both]).count, 2)
        XCTAssertTrue(WorkFilter(scope: .computer).results([only]).isEmpty)
    }
    func testInvalidAndOverlappingIntervals() {
        var a = copy("1")
        a.kind = nil; a.start = 1_799_999_980; a.end = 1_800_000_020
        var b = a; b.id = "2"; b.end = Int.max
        var c = a; c.id = "3"; c.start += 2
        let result = line(GameEditionSet(id: "x", title: "X", sessions: [a,b,c]))
        XCTAssertNil(result.platform)
        XCTAssertEqual(result.recordedMS, 20_000)
        XCTAssertEqual(result.total, 20_000)
        XCTAssertEqual(result.recent, 20_000)
    }
    func testDistinctHighlightsPreserveFirstReminder() {
        let list = (0..<6).map { computer(String($0), ms: 10_000) }
        let info = ComputerOverview(list, period: ComputerPeriod(now: now))
        let cards = info.spotlights([list[3].id: now, list[2].id: now.addingTimeInterval(60)])
        XCTAssertEqual(cards.first?.id, list[0].id)
        XCTAssertEqual(cards[1].id, list[3].id)
        XCTAssertEqual(Set(cards.map(\.id)).count, 3)
    }
    func testTransientSpaceAndArchiveIsolation() {
        let state = ShelfWorkspace()
        state.search = "Steam"; state.computer.query = "电脑"; state.combined.query = "全部"
        state.pcScroll.offset = 422
        XCTAssertEqual(state.search, "Steam")
        XCTAssertEqual(state.combined.query, "全部")
        XCTAssertEqual(state.allScroll.offset, 0)
        let clean = ShelfWorkspace()
        XCTAssertEqual(clean.computer.query, "")
        XCTAssertEqual(clean.pcScroll.offset, 0)
        XCTAssertEqual(ShelfPresentationPreference.resolved("compact", legacyGrid: true), "compact")
        XCTAssertEqual(ShelfPresentationPreference.resolved("tree", legacyGrid: true), "tree")
    }
}
