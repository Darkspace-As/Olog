import XCTest
import CoreGraphics

#if targetEnvironment(simulator)
/// Runs only in the iPhone simulator. No web login or signed device is required.
final class NavigationUITests: XCTestCase {
    private let rootTabs = ["首页","发现","踪迹","我的"]

    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        return app
    }

    @MainActor private func tap(_ app:XCUIApplication,_ id:String) {
        // Avoid polling a compound exists/hittable predicate that can consume
        // its entire timeout refreshing the AX tree on a slow simulator.
        // Tap the real control (no fixed screen coordinates); XCTest handles
        // scrolling when it has a valid accessibility element.
        let button = app.buttons.matching(identifier:id).firstMatch
        let other = app.descendants(matching:.any).matching(identifier:id).firstMatch
        let target = button.exists ? button : other
        if !target.waitForExistence(timeout:12) {
            // Lazy list rows may not be in the tree until scrolled into view.
            for _ in 0..<3 {
                app.swipeUp()
                if target.exists { break }
            }
        }
        XCTAssertTrue(target.exists,"Missing \(id)")
        target.tap()
    }

    @MainActor private func selectRoot(_ app:XCUIApplication,_ title:String) {
        let tab=app.tabBars.buttons[title]
        XCTAssertTrue(tab.waitForExistence(timeout:15),"Missing tab \(title)")
        if !tab.isSelected { tab.tap() }
        expectRoot(app,title)
    }

    @MainActor private func expectPage(_ app:XCUIApplication,_ title:String) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:25),"Missing \(title)")
        // The system can keep a tab bar container in the accessibility tree
        // even when its tab controls are hidden by a pushed page.
        // Resolve one matching collection instead of separate full-tree exists
        // queries per poll; still require every exposed root button to be hidden.
        let tabs = app.tabBars.buttons.matching(
            NSPredicate(format:"label IN %@ OR identifier IN %@",rootTabs,rootTabs))
        let hidden = NSPredicate { _,_ in !tabs.allElementsBoundByIndex.contains { $0.isHittable } }
        let check = XCTNSPredicateExpectation(predicate:hidden,object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[check],timeout:15),.completed,"Unexpected bottom bar on \(title)")
    }

    @MainActor private func expectRoot(_ app:XCUIApplication,_ title:String) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout:25),"Missing root page \(title); app state \(app.state.rawValue)")
        let tab = app.tabBars.buttons[title]
        XCTAssertTrue(tab.waitForExistence(timeout:15),"Missing root tab \(title)")
        XCTAssertTrue(tab.isHittable,"Root tab is obscured: \(title)")
        XCTAssertTrue(tab.isSelected,"Wrong selected root tab: \(title)")
    }

    @MainActor private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy:0)
        XCTAssertTrue(button.waitForExistence(timeout:5))
        button.tap()
    }

    @MainActor private func evidence(_ app:XCUIApplication,_ name:String) {
        let attachment=XCTAttachment(screenshot:app.screenshot())
        attachment.name=name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testV47VisualRootEvidence() {
        let app=launch()
        for title in rootTabs {
            selectRoot(app,title)
            evidence(app,"V47-root-"+title)
        }
        tap(app,"profile.accounts")
        expectPage(app,"导入来源")
        evidence(app,"V47-accounts-depth2")
        back(app)
        expectRoot(app,"我的")
    }

    // Run with the saved synthetic account, not the empty import hero.
    @MainActor private func verifyProfileRailAfterRoundTripScroll(_ app:XCUIApplication) {
        tap(app,"profile.all")
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"profile.summary").firstMatch.waitForExistence(timeout:6))
        let more=app.buttons["profile.accounts"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout:6))
        app.swipeUp()
        app.swipeUp()
        for _ in 0..<6 {
            app.swipeDown()
            if more.isHittable {break}
        }
        XCTAssertTrue(more.isHittable)
        XCTAssertTrue(app.buttons["profile.all"].isHittable)
        XCTAssertTrue(app.buttons["library.platform.Switch"].isHittable)
        evidence(app,"profile-after-round-trip")
        more.tap()
        expectPage(app,"导入来源")
    }

    @MainActor func testV47SixLayoutEvidence() {
        for value in ["journal","arena","focus","stream","cinema","studio"] {
            let app=XCUIApplication()
            app.launchArguments=["-appearanceLayout",value,"-appearanceMode","light","-appearancePalette","sea","-playlogTabMinimize","NO"]
            app.launch()
            expectRoot(app,"首页")
            evidence(app,"V47-layout-"+value)
            app.terminate()
        }
    }

    @MainActor func testV47EightPaletteEvidence() {
        for value in ["sea","blue","violet","amber","graphite","sky","jade","rose"] {
            let app=XCUIApplication()
            app.launchArguments=["-appearancePalette",value,"-appearanceMode","dark","-appearanceLayout","arena","-playlogTabMinimize","NO"]
            app.launch()
            expectRoot(app,"首页")
            evidence(app,"V47-palette-"+value)
            app.terminate()
        }
    }

    /// This lane has its own disposable simulator. No seed data, test database
    /// redirection, platform credentials or process-local DevHost defaults.
    @MainActor func testThreeLibrariesSurviveRelaunch() {
        let app = launch()
        let suffix = UUID().uuidString.prefix(6)
        let game = "Game \(suffix)", book = "Book \(suffix)", film = "Film \(suffix)"
        func wait(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 20), "Missing \(element)")
        }
        func close(_ element: XCUIElement) {
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 20), .completed)
        }
        func write(_ field: XCUIElement, _ value: String) {
            wait(field)
            field.tap()
            field.typeText(value)
        }
        func openBooks() {
            let shelf = app.tabBars.buttons["书架"]
            wait(shelf)
            shelf.tap()
            let local = app.buttons["自建书籍与版本"]
            wait(local)
            local.tap()
            wait(app.navigationBars["自建书籍"])
        }
        func leaveBooks() {
            back(app)
            wait(app.navigationBars["书架"])
            let home = app.tabBars.buttons["阅读"]
            wait(home)
            home.tap()
            wait(app.navigationBars["阅读"])
            tap(app, "shell.switch.books")
        }
        func startGame() {
            expectRoot(app, "首页")
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"),
                                                   object: app.buttons["today.record"].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
            tap(app,"today.record")
            tap(app,"today.manual")
            wait(app.navigationBars["记录游玩"])
        }

        expectRoot(app, "首页")
        evidence(app, "delivery-launch")
        startGame()
        if !app.textFields["record.title"].exists { tap(app, "record.manual") }
        write(app.textFields["record.title"], game)
        tap(app, "record.save")
        close(app.navigationBars["记录游玩"])
        expectRoot(app, "首页")
        evidence(app, "delivery-games-added")
        tap(app, "shell.switch.games")
        tap(app, "shell.open.books")
        openBooks()
        wait(app.buttons["新建书籍"])
        app.buttons["新建书籍"].tap()
        write(app.textFields["书名"], book)
        app.buttons["保存"].tap()
        wait(app.buttons[book])
        evidence(app, "delivery-books-added")
        leaveBooks()
        tap(app, "shell.open.film")
        wait(app.tabBars.buttons["片库"])
        tap(app, "film.library.options")
        tap(app, "film.library.offline")
        write(app.textFields["film.manual.title"], film)
        tap(app, "film.manual.save")
        let movie = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", film)).firstMatch
        wait(movie)
        movie.tap()
        tap(app, "film.work.record")
        wait(app.navigationBars["新增观影记录"])
        tap(app, "film.watch.save")
        close(app.navigationBars["新增观影记录"])
        wait(app.navigationBars["作品详情"])
        evidence(app, "delivery-film-added")
        app.terminate()
        app.launch()

        wait(app.tabBars.buttons["片库"])
        app.tabBars.buttons["片库"].tap()
        wait(movie)
        evidence(app, "delivery-film-reopened")
        app.tabBars.buttons["档案"].tap()
        tap(app, "film.archive.report")
        let count = app.staticTexts["film.report.count"]
        wait(count)
        XCTAssertEqual(count.label, "1")
        evidence(app, "delivery-film-history")
        back(app)
        wait(app.navigationBars["档案"])
        wait(app.tabBars.buttons["片库"])
        app.tabBars.buttons["片库"].tap()
        wait(app.navigationBars["片库"])
        tap(app, "shell.switch.film")
        tap(app, "shell.open.books")
        openBooks()
        wait(app.buttons[book])
        evidence(app, "delivery-books-reopened")
        leaveBooks()
        tap(app, "shell.open.games")
        startGame()
        tap(app, "record.library")
        wait(app.navigationBars["选择游戏"])
        let recorded = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                       "record.choice", game)).firstMatch
        wait(recorded)
        evidence(app, "delivery-game-reopened")
        recorded.tap()
        wait(app.navigationBars["记录游玩"])
        tap(app, "record.manual")
        let title = app.textFields["record.title"]
        wait(title)
        XCTAssertEqual(title.value as? String, game)
    }

    // Check the navigation bar itself. A switcher in scrolling content or
    // Settings must not satisfy the home-screen placement contract.
    @MainActor private func expectHomeToolbar(_ app: XCUIApplication, switcher: String, leading: [String] = [], trailing: [String]) {
        let bars = app.navigationBars
        let button = bars.buttons[switcher].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12), switcher)
        XCTAssertTrue(button.isHittable, switcher)
        let center = app.frame.midX
        XCTAssertLessThan(button.frame.midX, center, switcher)
        var previous = button.frame.midX
        for id in leading {
            let action = bars.buttons[id].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 8), id)
            XCTAssertGreaterThan(action.frame.midX, previous, id)
            XCTAssertLessThan(action.frame.midX, center, id)
            previous = action.frame.midX
        }
        previous = center
        for id in trailing {
            let action = bars.buttons[id].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 8), id)
            XCTAssertGreaterThan(action.frame.midX, previous, id)
            previous = action.frame.midX
        }
    }

    @MainActor private func openHome(_ app: XCUIApplication) {
        tap(app, "shell.switch.games")
        let home = app.buttons["shell.open.home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertLessThan(home.frame.midY, app.frame.midY)
        for item in ["shell.settings", "shell.manage", "shell.backup", "shell.cloud", "shell.checks"] {
            XCTAssertFalse(app.buttons[item].exists, item)
        }
        home.tap()
        XCTAssertTrue(app.navigationBars["OneLog"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shell.home.games"].waitForExistence(timeout: 10))
    }

    @MainActor func testModuleSwitchRestoresNavigationAndLastApplication() {
        let app = launch()
        selectRoot(app, "我的")
        tap(app, "profile.settings")
        expectPage(app, "设置")
        XCTAssertFalse(app.buttons["shell.switch.games"].exists)
        back(app)
        selectRoot(app, "首页")
        tap(app, "shell.switch.games")
        tap(app, "shell.open.books")
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.tabBars.buttons["游戏库"].exists)
        expectHomeToolbar(app, switcher: "shell.switch.books", trailing: ["导入备份"])
        evidence(app, "shell-books")
        tap(app, "shell.switch.books")
        tap(app, "shell.open.film")
        XCTAssertTrue(app.tabBars.buttons["片库"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.tabBars.buttons["书架"].exists)
        expectHomeToolbar(app, switcher: "shell.switch.film",
                          leading: ["片库筛选与排序"], trailing: ["搜索影视并加入", "film.library.options"])
        evidence(app, "shell-film")
        tap(app, "shell.switch.film")
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
        tap(app, "shell.switch.games")
        tap(app, "shell.open.books")
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        tap(app, "shell.switch.books")
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.settings")
        let privacy = app.switches["shell.settings.privacy"].firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 10))
        let original = privacy.value as? String
        tapNativeSwitch(privacy, hasReorderHandle: false)
        back(app)
        tap(app, "shell.settings")
        XCTAssertTrue(privacy.waitForExistence(timeout: 10))
        XCTAssertNotEqual(privacy.value as? String, original)
        tapNativeSwitch(privacy, hasReorderHandle: false)
        back(app)
        tap(app, "shell.manage")
        let film = app.switches["shell.enable.film"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        tapNativeSwitch(film, hasReorderHandle: true)
        tap(app, "shell.apply")
        XCTAssertTrue(app.buttons["shell.home.books"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["shell.home.film"].exists)
        tap(app, "shell.switch.home")
        XCTAssertTrue(app.buttons["shell.open.books"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["shell.open.film"].exists)
        tap(app, "shell.open.home")
        tap(app, "shell.manage")
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        tapNativeSwitch(film, hasReorderHandle: true)
        tap(app, "shell.apply")
        XCTAssertTrue(app.buttons["shell.home.film"].waitForExistence(timeout: 10))
        tap(app, "shell.home.games")
        expectRoot(app, "首页")
    }

    @MainActor func testBackupCenterAndIndependentRoots() {
        let app = launch()
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.backup")
        XCTAssertTrue(app.navigationBars["备份与恢复"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shell.backup.add"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shell.backup.split"].exists)
        XCTAssertFalse(app.buttons["shell.backup.verifyCopy"].exists)
        evidence(app, "shell-backup-empty")
        tap(app, "shell.backup.open.books")
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        app.tabBars.buttons["我的"].tap()
        tap(app, "shell.switch.books")
        tap(app, "shell.open.film")
        XCTAssertTrue(app.tabBars.buttons["片库"].waitForExistence(timeout: 15))
        tap(app, "shell.switch.film")
        tap(app, "shell.open.books")
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["我的"].isSelected)
        evidence(app, "shell-books-settings-restored")
        app.tabBars.buttons["阅读"].tap()
        tap(app, "shell.switch.books")
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
    }

    @MainActor func testBookBackupRequiresMatchingPasswordsInHost() {
        let app = launch()
        expectRoot(app, "首页")
        tap(app, "shell.switch.games")
        tap(app, "shell.open.books")
        XCTAssertTrue(app.tabBars.buttons["书架"].waitForExistence(timeout: 15))
        app.tabBars.buttons["我的"].tap()
        tap(app, "连接与导入")
        tap(app, "备份与恢复")
        tap(app, "book.backup.create")
        let toggle = app.switches["book.backup.encrypt"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "1")
        let submit = app.buttons["book.backup.submit"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 8))
        XCTAssertFalse(submit.isEnabled)
        evidence(app, "shell-book-protected-backup")
        let password = app.secureTextFields["book.backup.password"].firstMatch
        let confirmation = app.secureTextFields["book.backup.confirm"].firstMatch
        password.tap()
        password.typeText("synthetic-archive")
        confirmation.tap()
        confirmation.typeText("synthetic-archiv")
        XCTAssertFalse(submit.isEnabled)
        confirmation.typeText("e")
        XCTAssertTrue(submit.isEnabled)
        back(app)
        back(app)
        tap(app, "shell.switch.books")
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
    }

    @MainActor func testFilmBackupRequiresMatchingPasswordsInHost() {
        let app = launch()
        expectRoot(app, "首页")
        tap(app, "shell.switch.games")
        tap(app, "shell.open.film")
        XCTAssertTrue(app.tabBars.buttons["档案"].waitForExistence(timeout: 15))
        app.tabBars.buttons["档案"].tap()
        tap(app, "film.archive.settings")
        tap(app, "film.settings.backup")
        XCTAssertTrue(app.buttons["film.backup.plain"].waitForExistence(timeout: 10))
        tap(app, "film.backup.export")
        let submit = app.buttons["film.backup.submitPassword"].firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        XCTAssertFalse(submit.isEnabled)
        evidence(app, "shell-film-protected-backup")
        let password = app.secureTextFields["film.backup.password"].firstMatch
        let confirmation = app.secureTextFields["film.backup.confirmPassword"].firstMatch
        password.tap()
        password.typeText("synthetic-archive")
        confirmation.tap()
        confirmation.typeText("synthetic-archiv")
        XCTAssertFalse(submit.isEnabled)
        confirmation.typeText("e")
        XCTAssertTrue(submit.isEnabled)
        tap(app, "film.backup.cancelPassword")
        XCTAssertTrue(app.buttons["film.backup.export"].waitForExistence(timeout: 10))
        back(app)
        back(app)
        app.tabBars.buttons["片库"].tap()
        tap(app, "shell.switch.film")
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
    }

    @MainActor func testCloudSetupRequiresExplicitPairedAuthorization() {
        let app = launch()
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.cloud")
        XCTAssertTrue(app.navigationBars["加密云同步"].waitForExistence(timeout: 10))
        for (id, name) in [("games", "PlayLog"), ("books", "BookLog"), ("film", "FilmLog")] {
            tap(app, "shell.cloud." + id)
            XCTAssertTrue(app.navigationBars[name + " 云同步"].waitForExistence(timeout: 10))
            let network = app.switches["shell.cloud.cellular"].firstMatch
            XCTAssertTrue(network.waitForExistence(timeout: 8))
            XCTAssertEqual(network.value as? String, "1")
            tapNativeSwitch(network)
            XCTAssertEqual(network.value as? String, "0")
            let authorize = app.buttons["shell.cloud.authorize"].firstMatch
            if !authorize.waitForExistence(timeout: 3) { app.swipeUp() }
            XCTAssertTrue(authorize.waitForExistence(timeout: 8))
            XCTAssertFalse(authorize.isEnabled)
            XCTAssertFalse(app.buttons["立即同步"].exists)
            evidence(app, "shell-cloud-" + id)
            back(app)
        }
        back(app)
        tap(app, "shell.home.games")
        expectRoot(app, "首页")
    }

    @MainActor func testPauseChecksAndPreserveIndividualChoices() {
        let app = launch()
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.checks")
        let books = app.switches["shell.checks.books"].firstMatch
        let games = app.switches["shell.checks.games"].firstMatch
        XCTAssertTrue(books.waitForExistence(timeout: 10))
        XCTAssertTrue(games.waitForExistence(timeout: 10))
        let original = books.value as? String
        let gameOriginal = games.value as? String
        XCTAssertEqual(original, "1")
        tapNativeSwitch(books)
        XCTAssertEqual(books.value as? String, "0")
        tap(app, "shell.checks.all")
        XCTAssertFalse(books.isEnabled)
        XCTAssertFalse(games.isEnabled)
        evidence(app, "shell-pause-automatic")
        tap(app, "shell.checks.all")
        tap(app, "恢复")
        XCTAssertTrue(books.isEnabled)
        XCTAssertEqual(books.value as? String, "0")
        XCTAssertEqual(games.value as? String, gameOriginal)
        tapNativeSwitch(books)
        tap(app, "取消")
        XCTAssertEqual(books.value as? String, "0")
        tapNativeSwitch(books)
        tap(app, "恢复")
        XCTAssertEqual(books.value as? String, original)
        back(app)
        tap(app, "shell.home.games")
        expectRoot(app, "首页")
    }

    @MainActor func testBackgroundStatusDoesNotGrantPermission() {
        let app = launch()
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.checks")
        let status = app.descendants(matching: .any).matching(identifier: "shell.background.books").firstMatch
        if !status.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        XCTAssertFalse(app.switches["shell.background.books"].exists)
        let interval = app.descendants(matching: .any).matching(identifier: "shell.background.interval").firstMatch
        if !interval.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(interval.waitForExistence(timeout: 8))
        XCTAssertFalse(app.switches["shell.background.interval"].exists)
        evidence(app, "shell-background-status")
        back(app)
        tap(app, "shell.home.games")
        expectRoot(app, "首页")
    }

    @MainActor func testDiscardModuleManagementDraft() {
        let app = launch()
        expectRoot(app, "首页")
        openHome(app)
        tap(app, "shell.manage")
        let startup = app.descendants(matching: .any)["shell.startup"].firstMatch
        XCTAssertTrue(startup.waitForExistence(timeout: 10))
        let film = app.switches["shell.enable.film"].firstMatch
        XCTAssertTrue(film.waitForExistence(timeout: 10))
        XCTAssertEqual(film.value as? String, "1")
        tapNativeSwitch(film, hasReorderHandle: true)
        XCTAssertEqual(film.value as? String, "0")
        evidence(app, "shell-management-unsaved")
        tap(app, "shell.cancel")
        let discard = app.buttons["放弃更改"].firstMatch
        if discard.waitForExistence(timeout: 3) { discard.tap() }
        else { tap(app, "shell.discard") }
        XCTAssertTrue(app.buttons["shell.home.film"].waitForExistence(timeout: 10))
        tap(app, "shell.switch.home")
        XCTAssertTrue(app.buttons["shell.open.film"].waitForExistence(timeout: 10))
        tap(app, "shell.open.games")
        expectRoot(app, "首页")
    }

    @MainActor private func assertComputerShelf(_ app:XCUIApplication) {
        for title in ["成就","提醒","统计","档案"] {
            XCTAssertTrue(app.buttons["computer.tool."+title].waitForExistence(timeout:8),title)
        }
        for title in ["拥有游戏","完美通关","我的评分"] {
            XCTAssertTrue(app.segmentedControls.buttons[title].waitForExistence(timeout:8),title)
        }
        XCTAssertTrue(app.textFields["computer.search"].waitForExistence(timeout:8))
        for title in ["名称","总时长","两周时长","成就"] {
            XCTAssertTrue(app.buttons["computer.sort."+title].waitForExistence(timeout:8),title)
        }
    }

    @MainActor func testComputerMultipleDevices() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments.append("-PlayLogMultipleDevicesTest")
        app.launch()
        selectRoot(app,"我的")
        tap(app,"profile.space")
        tap(app,"本地游戏")
        let first="computer.game.Desktop:1245620"
        XCTAssertTrue(app.buttons[first].waitForExistence(timeout:12))
        XCTAssertTrue(app.buttons["computer.device"].exists)
        tap(app,"computer.sort.名称")
        tap(app,"computer.sort.总时长")
        XCTAssertTrue(app.buttons[first].waitForExistence(timeout:8))
        evidence(app,"computer-five-games")
        tap(app,first)
        expectPage(app,"艾尔登法环")
        evidence(app,"computer-five-detail")
        tap(app,"computer.detail.timeline")
        expectPage(app,"游玩时间线")
        evidence(app,"computer-five-timeline")
        back(app)
        back(app)
        expectRoot(app,"我的")
        tap(app,"computer.device")
        tap(app,"电脑 Laptop")
        XCTAssertTrue(app.buttons["computer.game.Laptop:offline"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons[first].exists)
        evidence(app,"computer-laptop")
        tap(app,"profile.space")
        tap(app,"平台游戏")
    }


    @MainActor func testComputerShelfToolsAndSorts() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments.append("-PlayLogComputerShelfTest")
        app.launch()
        selectRoot(app,"我的")
        tap(app,"profile.space")
        tap(app,"本地游戏")
        assertComputerShelf(app)
        let row="computer.game.fixture:game"
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["computer.card.fixture:game"].exists)
        evidence(app,"computer-with-games")
        for title in ["成就","提醒","统计","档案"] {
            tap(app,"computer.tool."+title)
            expectPage(app,"本地"+title)
            evidence(app,"computer-tool-"+title)
            back(app)
            expectRoot(app,"我的")
        }
        tap(app,"computer.sort.两周时长")
        XCTAssertEqual(app.buttons["computer.sort.两周时长"].value as? String,"降序")
        tap(app,"computer.sort.两周时长")
        XCTAssertEqual(app.buttons["computer.sort.两周时长"].value as? String,"升序")
        tap(app,"完美通关")
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout:8))
        tap(app,"我的评分")
        XCTAssertTrue(app.buttons["computer.sort.评分"].waitForExistence(timeout:8))
        tap(app,"拥有游戏")
        let field=app.textFields["computer.search"]
        field.tap()
        field.typeText("ZZZ-No-Such-Game-775")
        XCTAssertTrue(app.staticTexts["没有匹配的游戏"].waitForExistence(timeout:8))
        tap(app,"清空搜索")
        field.tap()
        field.typeText("\n")
        tap(app,row)
        expectPage(app,"Orbit 01")
        XCTAssertTrue(app.buttons["computer.rating"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["computer.detail.medals"].exists)
        XCTAssertTrue(app.buttons["computer.detail.alert"].exists)
        XCTAssertTrue(app.buttons["computer.detail.note"].exists)
        evidence(app,"computer-game-detail")
        tap(app,"computer.detail.medals")
        expectPage(app,"本地成就")
        back(app)
        tap(app,"computer.detail.note")
        expectPage(app,"本机手记")
        back(app)
        XCTAssertTrue(app.buttons["computer.rating"].waitForExistence(timeout:8))
        back(app)
        expectRoot(app,"我的")
        tap(app,"profile.space")
        tap(app,"平台游戏")
    }

    @MainActor func testComputerEmptyShelf() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments.append("-PlayLogEmptyComputerTest")
        app.launch()
        selectRoot(app,"我的")
        tap(app,"profile.space")
        tap(app,"本地游戏")
        assertComputerShelf(app)
        XCTAssertTrue(app.staticTexts["暂无本地游戏"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'computer.game.'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["computer.import"].exists)
        evidence(app,"computer-without-games")
        tap(app,"profile.space")
        tap(app,"平台游戏")
    }

    @MainActor func testProfileSpaceSwitch() {
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.space")
        tap(app,"本地游戏")
        XCTAssertTrue(app.buttons["computer.import"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["profile.accounts"].exists)
        XCTAssertFalse(app.buttons["library.versions"].exists)
        assertComputerShelf(app)
        evidence(app,"profile-computer")
        tap(app,"computer.import")
        XCTAssertTrue(app.navigationBars["PC 游戏档案"].waitForExistence(timeout:8))
        back(app)
        expectRoot(app,"我的")
        selectRoot(app,"首页")
        selectRoot(app,"我的")
        XCTAssertTrue(app.buttons["computer.import"].waitForExistence(timeout:8))
        tap(app,"profile.space")
        tap(app,"全部游戏")
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"多版本").firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["computer.import"].exists)
        XCTAssertFalse(app.buttons["profile.accounts"].exists)
        evidence(app,"profile-combined")
        tap(app,"profile.space")
        tap(app,"平台游戏")
        XCTAssertTrue(app.buttons["library.versions"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["computer.import"].exists)
        expectRoot(app,"我的")
    }

    @MainActor func testRootTabsAndHelpHierarchy() {
        let app=launch()
        for title in rootTabs {
            selectRoot(app,title)
        }
        tap(app,"profile.settings")
        expectPage(app,"设置")
        tap(app,"settings.help")
        expectPage(app,"帮助与常见问题")
        tap(app,"help.account")
        expectPage(app,"账号与授权")
        evidence(app,"games-help-account")
        back(app)
        expectPage(app,"帮助与常见问题")
        back(app)
        expectPage(app,"设置")
        tap(app,"settings.diagnostics")
        expectPage(app,"诊断日志")
        back(app)
        expectPage(app,"设置")
        back(app)
        expectRoot(app,"我的")
    }

    @MainActor func testHomeShortcutsPopOnce() {
        let app = launch()
        expectRoot(app, "首页")
        for (id, title) in [("annual", "年度游戏报告"), ("picks", "今天玩什么"), ("memories", "那年今日"), ("monthlyReview", "月度回顾")] {
            let control = app.buttons["today." + id]
            for _ in 0..<6 {
                if control.exists && control.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(control.waitForExistence(timeout: 8))
            control.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
            back(app)
            XCTAssertTrue(app.navigationBars["首页"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.navigationBars[title].exists)
        }
    }

    @MainActor func testLibraryToolbarAndReturn() {
        let app = launch()
        selectRoot(app,"我的")
        let bar=app.navigationBars["我的"]
        XCTAssertFalse(bar.buttons["library.shelves"].exists)
        XCTAssertFalse(bar.buttons["library.sort"].exists)
        XCTAssertFalse(bar.buttons["library.filters"].exists)
        XCTAssertTrue(app.buttons["library.filters"].waitForExistence(timeout:8))
        let ids=["library.versions","library.presentation","profile.settings"]
        for id in ids {XCTAssertTrue(bar.buttons[id].waitForExistence(timeout:5))}
        let positions=ids.map {bar.buttons[$0].frame.midX}
        XCTAssertEqual(positions,positions.sorted())
        XCTAssertLessThan(positions[1],bar.frame.midX)
        XCTAssertGreaterThan(positions[2],bar.frame.midX)
        tap(app,"library.versions")
        expectPage(app,"版本管理")
        tap(app,"versions.refresh")
        evidence(app,"library-version-matches")
        back(app)
        expectRoot(app,"我的")
        tap(app,"library.filters")
        XCTAssertFalse(app.buttons["library.shelves"].exists)
        XCTAssertFalse(app.buttons["切换账号"].exists)
        tap(app,"升序")
        expectRoot(app,"我的")
        tap(app,"library.versions")
        expectPage(app,"版本管理")
        back(app)
        expectRoot(app,"我的")
    }

    @MainActor func testGroupedHomeRoutesReturnInOneStep() {
        let app=launch()
        expectRoot(app,"首页")
        for (identifier,title) in [("today.statistics","游玩统计"),("today.picks","今天玩什么"),
                                   ("today.annual","年度游戏报告"),("today.monthlyReview","月度回顾"),
                                   ("today.memories","那年今日")] {
            tap(app,identifier)
            expectPage(app,title)
            back(app)
            expectRoot(app,"首页")
        }
        evidence(app,"home-recaps")
    }

    @MainActor func testTodaySettingsAndRecordingAcrossLaunch() {
        let app=launch()
        expectRoot(app,"首页")
        expectHomeToolbar(app, switcher: "shell.switch.games", leading: ["today.edit"], trailing: ["today.record"])
        tap(app,"today.edit")
        expectPage(app,"首页组件")
        XCTAssertFalse(app.navigationBars.buttons["shell.switch.games"].exists)
        XCTAssertTrue(app.switches["today.resume"].waitForExistence(timeout:6))
        tap(app,"today.onlyEnabled")
        XCTAssertFalse(app.staticTexts["首页顺序"].exists)
        XCTAssertTrue(app.switches["today.resume"].exists)
        back(app)
        tap(app,"today.record")
        tap(app,"today.manual")
        XCTAssertTrue(app.navigationBars["记录游玩"].waitForExistence(timeout:20))
        let title=app.textFields["record.title"]
        if !title.exists {tap(app,"record.manual")}
        XCTAssertTrue(title.waitForExistence(timeout:10),"Manual title must be editable")
        title.tap()
        title.typeText("PlayLog Sample")
        XCTAssertTrue(app.buttons["record.save"].isEnabled)
        tap(app,"record.save")
        expectRoot(app,"首页")
        XCTAssertFalse(app.navigationBars["记录游玩"].exists)
        app.terminate()
        app.launch()
        expectRoot(app,"首页")
        tap(app,"today.record")
        tap(app,"today.library")
        XCTAssertTrue(app.navigationBars["选择游戏"].waitForExistence(timeout:8))
        tap(app,"record.choice")
        XCTAssertTrue(app.navigationBars["记录游玩"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["record.save"].isEnabled)
    }

    @MainActor func testWeeklyInstallAndPermissionControls() {
        let app=launch()
        selectRoot(app,"我的")
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"profile.week").firstMatch.exists)
        tap(app,"profile.tools")
        tap(app,"tool.demo.week")
        expectPage(app,"我的七天")
        if app.buttons["tool.install"].waitForExistence(timeout:4) {tap(app,"tool.install")}
        if !app.buttons["tool.allow"].exists && !app.buttons["tool.revoke"].exists {tap(app,"tool.enable")}
        if app.buttons["tool.allow"].waitForExistence(timeout:4) {tap(app,"tool.allow")}
        tap(app,"tool.pin")
        tap(app,"tool.revoke")
        XCTAssertTrue(app.buttons["tool.allow"].waitForExistence(timeout:5))
    }

    @MainActor func testWeeklyToolAndSettingsHaveNativeBackPaths() {
        let app = launch()
        selectRoot(app,"我的")
        tap(app,"profile.tools")
        expectPage(app,"小程序")
        evidence(app,"profile-tools")
        tap(app,"tool.demo.week")
        expectPage(app,"我的七天")
        back(app)
        expectPage(app,"小程序")
        back(app)
        expectRoot(app,"我的")
        tap(app,"profile.settings")
        expectPage(app,"设置")
        evidence(app,"settings-menu")
        tap(app,"profile.sync")
        expectPage(app,"同步与备份")
        tap(app,"sync.server")
        expectPage(app,"个人服务器与档案")
        back(app)
        expectPage(app,"同步与备份")
        back(app)
        expectPage(app,"设置")
        XCTAssertFalse(app.buttons["appearance.layouts"].exists)
        tap(app,"profile.appearance")
        expectPage(app,"外观与主题")
        evidence(app,"settings-appearance")
        tap(app,"appearance.layouts")
        expectPage(app,"界面风格")
        back(app)
        expectPage(app,"外观与主题")
        back(app)
        expectPage(app,"设置")
        XCTAssertFalse(app.buttons["appearance.layouts"].exists)
        back(app)
        expectRoot(app,"我的")
    }

    @MainActor func testBoardPlatformVisibilityAndMergedLibrary() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-PlayLogBoardScrollTest"]
        app.launch()
        selectRoot(app,"踪迹")
        XCTAssertFalse(app.tabBars.buttons["足迹"].exists)
        XCTAssertFalse(app.tabBars.buttons["游戏库"].exists)
        XCTAssertFalse(app.buttons["数据"].exists)
        XCTAssertFalse(app.buttons["library.filters"].exists)
        XCTAssertTrue(app.buttons["footprint.day"].waitForExistence(timeout:8))
        evidence(app,"library-history")
        selectRoot(app,"我的")
        XCTAssertFalse(app.buttons["footprint.day"].exists)
        XCTAssertTrue(app.buttons["library.filters"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["profile.settings"].exists)
        evidence(app,"library-data")
        selectRoot(app,"发现")
        tap(app,"榜单")
        let pc=app.buttons["discover.platform.Steam"]
        XCTAssertTrue(pc.waitForExistence(timeout:10))
        evidence(app,"board-before")
        let upper=app.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:0.44))
        let lower=app.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:0.77))
        lower.press(forDuration:0.15,thenDragTo:upper)
        XCTAssertTrue(pc.waitForNonExistence(timeout:5))
        XCTAssertTrue(app.buttons["榜单"].isHittable)
        evidence(app,"board-collapsed")
        let intermediate=app.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:0.50))
        upper.press(forDuration:0.2,thenDragTo:intermediate,withVelocity:.slow,thenHoldForDuration:0.3)
        XCTAssertFalse(pc.exists)
        for _ in 0..<4 where !pc.exists {app.swipeDown()}
        XCTAssertTrue(pc.waitForExistence(timeout:5))
        evidence(app,"board-restored")
    }

    @MainActor func testAppearanceThirdLevelAndLibraryFilters() {
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.settings")
        expectPage(app,"设置")
        tap(app,"profile.appearance")
        expectPage(app,"外观与主题")
        evidence(app,"appearance-page")
        XCTAssertFalse(app.buttons["appearance.colors"].exists)
        XCTAssertFalse(app.buttons["appearance.shelf"].exists)
        for (id,title) in [("appearance.palette","主题配色"),("appearance.mode","显示模式"),("appearance.material","液态玻璃")] {
            tap(app,id)
            expectPage(app,title)
            back(app)
            expectPage(app,"外观与主题")
        }
        back(app)
        expectPage(app,"设置")
        back(app)
        expectRoot(app,"我的")
        selectRoot(app,"我的")
        tap(app,"library.filters")
        XCTAssertFalse(app.navigationBars["筛选游戏"].exists)
        // Selecting an action leaves the root navigation intact.
        tap(app,"清除筛选")
        expectRoot(app,"我的")
        let layout = app.buttons["library.presentation"]
        XCTAssertTrue(layout.waitForExistence(timeout:15))
        layout.tap()
        // Native menu buttons are direct actions, not another Picker hierarchy.
        // Resolve by stable ID or native localized label; require a real action.
        let tree = app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@",
            "library.presentation.tree","平台树")).firstMatch
        XCTAssertTrue(tree.waitForExistence(timeout:15),"Missing platform tree action")
        tree.tap()
        expectRoot(app,"我的")
        XCTAssertTrue(layout.waitForExistence(timeout:15))
        XCTAssertEqual(layout.value as? String,"平台树","Platform tree selection must be applied")
    }

    @MainActor func testDayStatisticsAndWishlistHierarchy() {
        let app=launch()
        selectRoot(app,"踪迹")
        XCTAssertTrue(app.buttons["footprint.day"].waitForExistence(timeout:8))
        evidence(app,"footprint-calendar-day")
        tap(app,"footprint.previousMonth")
        XCTAssertTrue(app.buttons["footprint.nextMonth"].isEnabled)
        tap(app,"footprint.nextMonth")
        XCTAssertFalse(app.buttons["footprint.nextMonth"].isEnabled)
        tap(app,"footprint.chooseDate")
        XCTAssertTrue(app.navigationBars["选择日期"].waitForExistence(timeout:20))
        app.navigationBars["选择日期"].buttons["取消"].tap()
        expectRoot(app,"踪迹")
        tap(app,"footprint.day")
        expectPage(app,"当天活动")
        back(app)
        expectRoot(app,"踪迹")
        XCTAssertTrue(app.tabBars.buttons["踪迹"].isSelected)
        XCTAssertTrue(app.buttons["footprint.day"].isHittable)
        tap(app,"时间轴")
        tap(app,"自选日期")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout:8))
        XCTAssertEqual(app.datePickers.count,2)
        evidence(app,"footprint-date-range")
        tap(app,"生涯")
        let year=app.staticTexts["career.year"]
        XCTAssertTrue(year.waitForExistence(timeout:8))
        XCTAssertFalse(app.datePickers.firstMatch.exists)
        let current=year.label
        XCTAssertFalse(app.buttons["下一年"].isEnabled)
        tap(app,"上一年")
        XCTAssertNotEqual(year.label,current)
        XCTAssertTrue(app.buttons["下一年"].isEnabled)
        evidence(app,"footprint-previous-year")
        tap(app,"下一年")
        XCTAssertEqual(year.label,current)
        let calendar=app.staticTexts.matching(NSPredicate(format:"label IN %@",["365 天","366 天"])).firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout:12))
        evidence(app,"footprint-annual-heatmap")
        tap(app,"时间轴")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout:8))
        XCTAssertEqual(app.datePickers.count,2)
        evidence(app,"footprint-restored-range")
        tap(app,"日历")
        XCTAssertTrue(app.buttons["footprint.day"].waitForExistence(timeout:8))
        selectRoot(app,"我的")
        tap(app,"profile.devices")
        expectPage(app,"设备与平台统计")
        evidence(app,"profile-device-statistics")
        back(app)
        expectRoot(app,"我的")
        tap(app,"profile.wishlist")
        expectPage(app,"降价与发行提醒")
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"wishlist.region").firstMatch.waitForExistence(timeout:5))
        evidence(app,"profile-wishlist-region")
        back(app)
        expectRoot(app,"我的")
    }

    @MainActor func testTimeEditorIsPresentedSeparately() {
        let app=launch()
        selectRoot(app,"首页")
        tap(app,"today.record")
        tap(app,"today.manual")
        XCTAssertTrue(app.navigationBars["记录游玩"].waitForExistence(timeout:20))
        tap(app,"record.start")
        XCTAssertTrue(app.navigationBars["开始时间"].waitForExistence(timeout:8))
        app.navigationBars["开始时间"].buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["记录游玩"].waitForExistence(timeout:8))
    }

    @MainActor func testDiscoverHasSeparateSearchAndFilters() {
        let app=launch()
        selectRoot(app,"发现")
        tap(app,"discover.section.特惠")
        expectPage(app,"特惠")
        tap(app,"discover.filter")
        XCTAssertTrue(app.staticTexts["全部筛选"].waitForExistence(timeout: 5))
        app.buttons["重置"].firstMatch.tap()
        app.buttons["确定"].firstMatch.tap()
        back(app)
        expectRoot(app,"发现")
        tap(app,"discover.section.新品")
        expectPage(app,"新品")
        back(app)
        expectRoot(app,"发现")
        tap(app,"discover.search")
        expectPage(app,"搜索游戏")
        let query=app.textFields["search.query"]
        let filters=app.descendants(matching:.any).matching(identifier:"search.year").firstMatch
        XCTAssertTrue(query.waitForExistence(timeout:8))
        XCTAssertTrue(filters.waitForExistence(timeout:8))
        let scope = app.segmentedControls["search.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 8))
        scope.buttons["Steam 已入库"].tap()
        XCTAssertTrue(app.textFields["search.query"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "search.empty").firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(filters.exists)
        scope.buttons["Steam 商店"].tap()
        XCTAssertTrue(filters.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(filters.frame.minY,query.frame.maxY)
        XCTAssertTrue(app.descendants(matching:.any).matching(identifier:"search.empty").firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.descendants(matching:.any).matching(identifier:"search.result").firstMatch.exists)
        filters.tap()
        XCTAssertTrue(app.navigationBars["搜索游戏"].waitForExistence(timeout:8))
    }

    @MainActor func testAccountAndWishlistNeverShowRootTabs() {
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.accounts")
        expectPage(app,"导入来源")
        back(app)
        expectRoot(app,"我的")
        tap(app,"profile.wishlist")
        expectPage(app,"降价与发行提醒")
        back(app)
        expectRoot(app,"我的")
        selectRoot(app,"发现")
        tap(app,"discover.wishlist")
        expectPage(app,"降价与发行提醒")
        back(app)
        expectRoot(app,"发现")
    }

    @MainActor func testNativeBackSwipeKeepsSecondLevelHidden() {
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.settings")
        expectPage(app,"设置")
        tap(app,"settings.help")
        expectPage(app,"帮助与常见问题")
        let start=app.coordinate(withNormalizedOffset:CGVector(dx:0.01,dy:0.45))
        let end=app.coordinate(withNormalizedOffset:CGVector(dx:0.83,dy:0.45))
        evidence(app,"native-back-swipe-before")
        start.press(forDuration:0.05,thenDragTo:end)
        evidence(app,"native-back-swipe-after")
        // Keep the original assertion: a screenshot is diagnostic evidence,
        // not a substitute for the native back gesture or hidden-tab check.
        expectPage(app,"设置")
        XCTAssertFalse(app.navigationBars["帮助与常见问题"].exists)
        evidence(app,"native-back-swipe-settled")
        back(app)
        expectRoot(app,"我的")
        evidence(app,"native-back-profile")
    }

    @MainActor private func tapNativeSwitch(_ toggle:XCUIElement, hasReorderHandle: Bool = false) {
        XCTAssertTrue(toggle.isHittable,"Native switch is obscured")
        // SwiftUI may expose the whole labeled row as the switch. Hit its
        // actual trailing control (relative to its own frame, not the screen).
        // Edit-mode lists reserve the far edge for the drag handle.
        let x: CGFloat = toggle.frame.width < 100 ? 0.5 : (hasReorderHandle ? 0.82 : 0.92)
        toggle.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.5)).tap()
    }

    @MainActor func testMinimizeSettingDoesNotExposeTabsInDeepPages() throws {
        guard #available(iOS 26, *) else {throw XCTSkip("Native minimization requires iOS 26 on iPhone")}
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.settings")
        expectPage(app,"设置")
        tap(app,"profile.appearance")
        expectPage(app,"外观与主题")
        evidence(app,"appearance-page")
        let toggle=app.switches["appearance.tabMinimize"]
        XCTAssertTrue(toggle.waitForExistence(timeout:8))
        let previous=try XCTUnwrap(toggle.value as? String)
        XCTAssertTrue(["0","1"].contains(previous))
        let expected=previous == "0" ? "1":"0"
        tapNativeSwitch(toggle)
        let changed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",expected),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[changed],timeout:15),.completed,"Native switch did not change")
        expectPage(app,"外观与主题")
        tap(app,"appearance.tabs")
        expectPage(app,"底部导航")
        back(app)
        expectPage(app,"外观与主题")
        back(app)
        expectPage(app,"设置")
        back(app)
        expectRoot(app,"我的")
        // Verify the actual setting survives a cold launch; no launch-argument
        // override of this preference is passed in this test.
        app.terminate()
        app.launch()
        selectRoot(app,"我的")
        tap(app,"profile.settings")
        expectPage(app,"设置")
        tap(app,"profile.appearance")
        expectPage(app,"外观与主题")
        evidence(app,"appearance-page")
        XCTAssertTrue(toggle.waitForExistence(timeout:8))
        XCTAssertEqual(toggle.value as? String,expected,"Native preference did not persist")
        tapNativeSwitch(toggle)
        let restored = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",previous),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:15),.completed,"Native switch did not restore")
        back(app)
        expectPage(app,"设置")
        back(app)
        expectRoot(app,"我的")
    }

    // A synthetic Switch entry exercises both stores without contacting a provider.
    @MainActor func testWrittenSwitchAccountSurvivesRestart() {
        let app=launch()
        selectRoot(app,"我的")
        tap(app,"profile.accounts")
        expectPage(app,"导入来源")
        evidence(app,"import-options")
        let platforms=["Steam","Epic","GOG","Switch","PSN","Xbox"].map { app.buttons["account.add."+$0] }
        for button in platforms {
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height,72)
        }
        XCTAssertGreaterThan(platforms[1].frame.minX,platforms[0].frame.maxX+8)
        XCTAssertGreaterThan(platforms[3].frame.minY,platforms[0].frame.maxY+8)
        tap(app,"account.add.Switch")
        expectPage(app,"Switch1")
        tap(app,"account.manual")
        let field=app.textFields["console.title"]
        XCTAssertTrue(field.waitForExistence(timeout:10))
        field.tap()
        field.typeText("PlayLog Switch Sample")
        let minutes=app.textFields["console.minutes"]
        minutes.tap()
        minutes.typeText("125")
        tap(app,"console.save")
        tap(app,"account.review")
        let save=app.alerts.buttons["保存已选变更"]
        XCTAssertTrue(save.waitForExistence(timeout:8))
        save.tap()
        XCTAssertTrue(app.staticTexts["account.synced"].waitForExistence(timeout:10))
        tap(app,"account.games.expand")
        expectPage(app,"全部游戏")
        XCTAssertTrue(app.textFields["account.library.search"].waitForExistence(timeout:10))
        evidence(app,"account-full-library")
        back(app)
        expectPage(app,"Switch1")
        tap(app,"account.manage")
        expectPage(app,"账号设置")
        back(app)
        expectPage(app,"Switch1")
        app.terminate()
        app.launch()
        selectRoot(app,"我的")
        tap(app,"player.Switch")
        XCTAssertTrue(app.staticTexts["account.synced"].waitForExistence(timeout:12))
        expectPage(app,"Switch1")
        XCTAssertTrue(app.buttons["account.refresh"].isHittable)
        XCTAssertTrue(app.buttons["account.manage"].isHittable)
        for title in ["重试图片","批量补图","匹配公开资料","资料覆盖与缺失项"] {
            XCTAssertFalse(app.buttons[title].exists)
            XCTAssertFalse(app.staticTexts[title].exists)
        }
        evidence(app,"account-detail")
        app.swipeUp()
        evidence(app,"account-bars")
        tap(app,"distribution.1")
        evidence(app,"account-values")
        tap(app,"distribution.0")
        tap(app,"account.achievements.all")
        expectPage(app,"游戏成就进度")
        back(app)
        expectPage(app,"Switch1")
        back(app)
        expectRoot(app,"我的")
        evidence(app,"direct-return")
        XCTAssertTrue(app.textFields["library.search"].waitForExistence(timeout:12))
        XCTAssertEqual(app.buttons.matching(identifier:"拥有游戏").count,1)
        XCTAssertFalse(app.textFields["profile.search"].exists)
        for (name,tag) in [("拥有游戏","owned"),("完美通关","perfect"),("我的评分","rated"),("心愿单","wishes")] {
            tap(app,name)
            let search=app.textFields[name=="心愿单" ? "library.wishSearch":"library.search"]
            let filter=app.buttons["library.filters"]
            XCTAssertTrue(search.waitForExistence(timeout:5))
            XCTAssertTrue(filter.waitForExistence(timeout:5))
            XCTAssertLessThan(search.frame.midX,filter.frame.midX)
            evidence(app,"library-"+tag)
        }
        tap(app,"拥有游戏")
        for _ in 0..<3 where !app.buttons["profile.achievements"].isHittable {app.swipeDown()}
        for id in ["profile.achievements","profile.wishlist","profile.devices","profile.tools"] {
            let card=app.buttons[id]
            XCTAssertTrue(card.isHittable)
            // The compact strip still needs an independent system-sized target per action.
            XCTAssertGreaterThanOrEqual(card.frame.height,44)
            XCTAssertLessThanOrEqual(card.frame.height,58)
            XCTAssertEqual(card.frame.midY,app.buttons["profile.achievements"].frame.midY,accuracy:2)
            XCTAssertGreaterThanOrEqual(card.frame.width,44)
        }
        tap(app,"profile.achievements")
        expectPage(app,"成就与里程碑")
        evidence(app,"milestones")
        let account=app.buttons["achievements.account.Switch"]
        XCTAssertTrue(account.waitForExistence(timeout:6))
        account.tap()
        expectPage(app,"游戏成就进度")
        let heading=app.staticTexts["account.progress.heading"]
        XCTAssertTrue(heading.waitForExistence(timeout:6))
        XCTAssertEqual(heading.label,"我的成就")
        XCTAssertGreaterThanOrEqual(heading.frame.minX,12)
        XCTAssertLessThanOrEqual(heading.frame.maxX,app.frame.maxX-12)
        evidence(app,"achievement-title")
        back(app)
        back(app)
        expectRoot(app,"我的")
        verifyProfileRailAfterRoundTripScroll(app)
        XCTAssertFalse(app.buttons["accounts.layout"].exists)
        XCTAssertFalse(app.buttons["source.account.Switch"].exists)
        tap(app,"source.Switch")
        expectPage(app,"导入来源")
        evidence(app,"sources-expanded")
        tap(app,"source.account.Switch")
        expectPage(app,"Switch1")
        back(app)
        expectPage(app,"导入来源")
        let rows=app.cells.containing(.any,identifier:"source.Switch")
        let source=rows.firstMatch
        XCTAssertTrue(source.waitForExistence(timeout:8))
        XCTAssertEqual(rows.count,1)
        XCTAssertTrue(source.isHittable)
        source.swipeRight()
        XCTAssertTrue(app.buttons["移除"].waitForExistence(timeout:6))
        evidence(app,"swipe-remove")
        app.buttons["移除"].tap()
        XCTAssertTrue(app.alerts.buttons["取消"].waitForExistence(timeout:5))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(source.waitForExistence(timeout:5))
        back(app)
        expectRoot(app,"我的")
        tap(app,"profile.devices")
        expectPage(app,"设备与平台统计")
        evidence(app,"stats-platform")
    }
}
#endif
