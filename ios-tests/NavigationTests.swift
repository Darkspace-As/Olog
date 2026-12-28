import XCTest
import UIKit
import SwiftUI
@testable import PlayLog

final class NavigationTests: XCTestCase {
    func testRemovingAnImportPreviewOnlyAppliesToThatArchiveAndSnapshot() {
        let item=ImportedLibrary(platform:"Steam",account:"Sample",source:"web-login",synced:123,games:2)
        let newer=ImportedLibrary(platform:"Steam",account:"Sample",source:"web-login",synced:124,games:2)
        XCTAssertNotEqual(item.visibilityKey(scope:"local"),item.visibilityKey(scope:"other"))
        XCTAssertNotEqual(item.visibilityKey(scope:"local"),newer.visibilityKey(scope:"local"))
        let linked=ImportedLibrary(platform:"Steam",account:"A",source:"local",synced:123,games:2)
        let detached=ImportedLibrary(platform:"Steam",account:"A",source:"local",synced:0,games:2)
        XCTAssertEqual(linked.visibilityKey(scope:"local"),detached.visibilityKey(scope:"local"))
        let changed=ImportedLibrary(platform:"Steam",account:"A",source:"local",synced:0,games:3)
        XCTAssertNotEqual(linked.visibilityKey(scope:"local"),changed.visibilityKey(scope:"local"))
    }

    func testPlatformStripTracksDirectionWithoutJitter() {
        var scroll = BoardScrollDirection()
        XCTAssertFalse(scroll.update(from: 0, to: 18, hidden: false))
        XCTAssertTrue(scroll.update(from: 18, to: 46, hidden: false))
        XCTAssertTrue(scroll.update(from: 46, to: 42, hidden: true))
        XCTAssertFalse(scroll.update(from: 42, to: 31, hidden: true))
        XCTAssertFalse(scroll.update(from: 6, to: 0, hidden: true))
    }

    @MainActor func testConsoleSnapshotsAreBoundedAndScoped() {
        let cache = ConsoleSnapshots()
        let xbox = ConsoleCatalog.url(.xbox, "热销")
        let psn = ConsoleCatalog.url(.psn, "热销")
        let now = Date(timeIntervalSince1970: 1000)
        let row = ConsoleCatalog.Offer(title: "Sample", href: xbox.absoluteString, image: "",
                                       cents: 300, original: 600, discount: 50, start: nil, end: 1200)
        cache.put([row], for: xbox, now: now)
        XCTAssertEqual(cache.get(xbox, now: now)?.first?.title, "Sample")
        XCTAssertNil(cache.get(psn, now: now))
        XCTAssertNil(cache.get(xbox, now: now.addingTimeInterval(200)))
        XCTAssertNil(cache.get(xbox, now: now.addingTimeInterval(601)))
    }

    @MainActor func testGameDetailLayoutForCompactPhone() {
        var item = StoreItem(id: 42, name: "测试游戏")
        for n in [0, 14, 1] {
            item.shots = (0..<n).map { "https://shared.fastly.steamstatic.com/steam/apps/42/shot\($0).jpg" }
            item.genres = ["动作", "冒险"]
            item.description = String(repeating: "介绍", count: 80)
            let controller = UIHostingController(rootView: SteamDetail(seed: item))
            let measured = controller.sizeThatFits(in: CGSize(width: 375, height: 780))
            XCTAssertTrue(measured.height.isFinite && measured.height > 0)
            XCTAssertEqual(item.galleryPictures.count, min(11, n + 1))
        }
    }

    @MainActor func testTabSymbolsAndPreferences() {
        XCTAssertEqual(NavigationGlyph.ordered(""),[.today,.discover,.library,.profile])
        XCTAssertEqual(NavigationGlyph.standard.map(\.title),["首页","发现","踪迹","我的"])
        let tabs = NavigationGlyph.ordered("profile,footprint,library,discover,today")
        XCTAssertEqual(tabs,[.profile,.library,.discover,.today])
        XCTAssertEqual(Set(tabs.map(\.symbol)).count,4)
        XCTAssertEqual(NavigationGlyph.ordered("profile,library,discover,today"), tabs)
        XCTAssertEqual(NavigationGlyph.ordered("profile,footprint,footprint,library,discover,today"),NavigationGlyph.standard)
        for tab in tabs { XCTAssertNotNil(UIImage(systemName:tab.symbol)) }
        XCTAssertEqual(NavigationGlyph.ordered("profile,profile"),NavigationGlyph.standard)
        XCTAssertEqual(PlayLogLayout.allCases.count,6)
        XCTAssertEqual(PlayLogPalette.allCases.count,8)
        XCTAssertTrue(PlayLogChromeSurface.usesMaterial(true,reduceTransparency:false))
        XCTAssertFalse(PlayLogChromeSurface.usesMaterial(true,reduceTransparency:true))
        XCTAssertFalse(PlayLogChromeSurface.usesMaterial(false,reduceTransparency:false))
    }

    @MainActor func testAccessibleTabReorderAndHelpSearch() throws {
        XCTAssertNil(NavigationGlyph.moved(.today,in:"",by:-1))
        XCTAssertNil(NavigationGlyph.moved(.profile,in:"",by:1))
        let order=try XCTUnwrap(NavigationGlyph.moved(.library,in:"bad",by:-1))
        XCTAssertEqual(NavigationGlyph.ordered(order),[.today,.library,.discover,.profile])
        let restored=try XCTUnwrap(NavigationGlyph.moved(.library,in:order,by:1))
        XCTAssertEqual(NavigationGlyph.ordered(restored),NavigationGlyph.standard)
        let topics=GameHelpTopic.all
        XCTAssertEqual(Set(topics.map(\.id)).count,topics.count)
        let backup=try XCTUnwrap(topics.first{$0.id=="backup"})
        let matches=backup.matches("  前序 pc   增量包")
        XCTAssertEqual(matches.count,1)
        let index=try XCTUnwrap(matches.first)
        XCTAssertTrue(backup.questions[index].0.contains("前序"))
        XCTAssertTrue(backup.matches("未收录问题合成样例").isEmpty)
        XCTAssertEqual(topics.flatMap{$0.matches("订单 epic 资料")}.count,1)
    }

    @MainActor func testV4RootPathControlsVisibilityAndRouteIdentity() {
        let id = UUID()
        let first = PlayLogRootRoute(id:id) { Text("合成详情") }
        let same = PlayLogRootRoute(id:id) { Text("同一路由") }
        let separate = PlayLogRootRoute { Text("合成管理") }
        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, separate)
        var path = NavigationPath()
        XCTAssertFalse(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        path.append(first)
        XCTAssertTrue(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        path.append(GameSettingsRoute.help)
        path.append(GameHelpRoute.article("backup",question:0))
        XCTAssertTrue(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        path.removeLast()
        XCTAssertEqual(path.count,2)
        XCTAssertTrue(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        path.removeLast()
        XCTAssertTrue(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        path.removeLast()
        XCTAssertFalse(PlayLogTabPolicy.hidesTabBar(rootDepth:path.count))
        XCTAssertFalse(PlayLogTabPolicy.hidesTabBar(rootDepth:0))
    }

    func testDiagnosticsRetainOnlyRecentStatusAndClear() throws {
        var log = GameDiagnosticLog()
        for index in 0...GameDiagnosticLog.limit {
            log.record(.folderSynced, at: Date(timeIntervalSince1970: Double(index)))
        }
        XCTAssertEqual(log.entries.count, 50)
        XCTAssertEqual(log.entries.last?.date.timeIntervalSince1970, 1)
        log.record(.historyChanged)
        XCTAssertEqual(log.entries.first?.event, .historyChanged)
        XCTAssertEqual(Set(log.entries.map(\.id)).count, 50)
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testAllBundledToolsCanBeInstalledOpenedAndRevoked() throws {
        let manifests = BundledTools.manifests
        XCTAssertEqual(manifests.map(\.id),["demo.week","demo.backlog","mygames.dashboard","mygames.weekend"])
        XCTAssertEqual(manifests.first?.name,"我的七天")
        for app in manifests {
            var install = ToolInstall(app:app)
            XCTAssertFalse(install.ready)
            install.enabled = true
            XCTAssertFalse(install.ready)
            install.grant = app.permissions
            install.pinned = true
            let bytes = try JSONEncoder().encode(ToolRegistry(entries:[install]))
            var recovered = try XCTUnwrap(ToolRegistry.read(bytes).entries.first)
            XCTAssertTrue(recovered.ready && recovered.pinned)
            recovered.grant = []
            XCTAssertFalse(recovered.ready)
        }
    }
}
