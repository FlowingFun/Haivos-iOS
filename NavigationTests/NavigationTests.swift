import XCTest
import UIKit

// Launch the tools tab with offline fixtures. Gestures, menus, navigation and
// keyboard focus use the same SwiftUI hierarchy as an ordinary launch.
@MainActor
final class NavigationTests: XCTestCase {
    private func launch(_ page: String = "tools") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["GALLERY"] = page
        app.launchEnvironment["PIN_TRACE"] = "1"
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-appearance", "0"]
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func find(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let item = app.descendants(matching: .any).matching(identifier: name).firstMatch
        if !item.waitForExistence(timeout: 30) {
            capture("navMissing")
            XCTFail("Missing \(name) in \(app.debugDescription)")
        }
        return item
    }

    // A menu label can resolve to the SF Symbol instead of the action on
    // iOS 26. Hit the visible centre of the menu row in screen coordinates.
    private func choose(_ item: XCUIElement, in app: XCUIApplication) {
        let row = item.frame
        let origin = app.frame.origin
        let point = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: row.midX - origin.x, dy: row.midY - origin.y))
        print("Menu action \(item.label) at \(row)")
        point.tap()
        if !item.waitForNonExistence(timeout: 4) {
            capture("navMenuStillOpen")
            print("Menu still visible: \(item.debugDescription)")
            XCTFail("Menu ignored the first tap")
        }
    }

    func testSignInLayout() {
        let app = launch("login")
        let user = find(app, "auth-user")
        let password = find(app, "auth-password")
        let initial = [user.frame, password.frame]
        XCTAssertTrue(find(app, "authenticate").isHittable)
        XCTAssertLessThan(initial[0].midY, initial[1].midY)
        find(app, "auth-switch").tap()
        let invitation = find(app, "auth-invitation")
        XCTAssertTrue(invitation.isHittable)
        XCTAssertEqual(user.frame.midY, initial[0].midY, accuracy: 1)
        XCTAssertEqual(password.frame.midY, initial[1].midY, accuracy: 1)
        XCTAssertGreaterThan(invitation.frame.midY, password.frame.midY)
        capture("navRegister")
        find(app, "auth-switch").tap()
        XCTAssertTrue(invitation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(user.frame.midY, initial[0].midY, accuracy: 1)
        find(app, "authenticate").tap()
        _ = find(app, "auth-validation")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        capture("navSignInValidation")
    }

    func testComputerFileReview() {
        let app = launch("activityOpenDiff")
        let open = app.buttons["查看文件"]
        XCTAssertTrue(open.waitForExistence(timeout: 30))
        open.tap()
        let loaded = app.staticTexts["// 电脑会话"].waitForExistence(timeout: 15)
        capture("navComputerDocument")
        XCTAssertTrue(loaded, app.debugDescription)
        XCTAssertFalse(app.buttons["编辑"].exists)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
    }

    func testFileReview() {
        let app = launch("fileReview")
        let open = app.buttons["查看文件"]
        XCTAssertTrue(open.waitForExistence(timeout: 30))
        open.tap()
        let loaded = app.staticTexts["import SwiftUI"].waitForExistence(timeout: 15)
        capture("navReferencedFile")
        XCTAssertTrue(loaded, app.debugDescription)
        app.buttons["关闭"].firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        app.buttons["展开差异"].firstMatch.tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 10))
        capture("navExpandedDiff")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
    }

    func testAnswerSources() {
        let app = launch("answerHavi")
        XCTAssertFalse(app.staticTexts["answer-ui"].exists)
        let sources = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "来源 · 3 项")).firstMatch
        XCTAssertTrue(sources.waitForExistence(timeout: 20))
        sources.tap()
        XCTAssertTrue(app.staticTexts["北京市气象局"].waitForExistence(timeout: 5) ||
                      app.links.matching(NSPredicate(format: "label CONTAINS %@", "北京市气象局")).firstMatch.exists ||
                      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "北京市气象局")).firstMatch.exists)
        app.swipeUp()
        capture("navAnswerSources")
    }

    func testAnswerSelect() {
        let app = launch("answerCompare")
        let first = find(app, "answer-option-0")
        let second = find(app, "answer-option-1")
        XCTAssertTrue(first.isSelected)
        second.tap()
        XCTAssertTrue(second.isSelected)
        capture("navAnswerSelected")
        find(app, "answer-reset").tap()
        XCTAssertTrue(first.isSelected)
    }

    func testAnswerProgram() {
        let app = launch("answerProgram")
        find(app, "answer-preview").tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 30))
        // WebKit creates the accessibility tree before loading the document.
        // Check the worker result, then exercise the worker a second time.
        func output(_ text: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@ OR value == %@", text, text)).firstMatch
        }
        let computed = output("计算结果 6").waitForExistence(timeout: 50)
        capture("navAnswerProgram")
        XCTAssertTrue(computed)
        let button = app.webViews.buttons.matching(NSPredicate(format: "label == %@", "增加一倍")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let updated = output("计算结果 12").waitForExistence(timeout: 30)
        capture("navAnswerUpdated")
        XCTAssertTrue(updated)
    }

    func testHaviStatusOpensActivity() {
        let app = launch("haviWorking")
        let title = find(app, "havi-activity")
        let active = NSPredicate(format: "value == %@", "处理中")
        let showsStatus = XCTNSPredicateExpectation(predicate: active, object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [showsStatus], timeout: 20), .completed)
        let composer = find(app, "composer-input").frame
        let baseline = title.frame.midX
        title.tap()
        _ = find(app, "havi-activity-list")
        find(app, "havi-activity-close").tap()
        let restored = find(app, "havi-activity")
        XCTAssertEqual(restored.value as? String, "处理中")
        XCTAssertEqual(restored.frame.midX, baseline, accuracy: 1)
        XCTAssertEqual(find(app, "composer-input").frame.midY, composer.midY, accuracy: 1)
        capture("navHaviResumed")
    }

    func testHaviProfileShowsActivity() {
        let app = launch("haviThread")
        let tab = find(app, "workspace-tab-1")
        let baseline = tab.frame
        let composer = find(app, "composer-input").frame
        find(app, "havi-activity").tap()
        _ = find(app, "havi-activity-list")
        _ = find(app, "havi-work-a")
        capture("navHaviActivity")
        let active = find(app, "havi-group-处理中")
        active.tap()
        XCTAssertTrue(app.buttons["havi-work-a"].waitForNonExistence(timeout: 5))
        _ = find(app, "havi-work-d")
        capture("navHaviCollapsed")
        active.tap()
        _ = find(app, "havi-work-a")
        find(app, "havi-activity-close").tap()
        _ = find(app, "havi-activity")
        XCTAssertTrue(tab.isSelected)
        XCTAssertEqual(tab.frame, baseline)
        XCTAssertEqual(find(app, "composer-input").frame.minY, composer.minY, accuracy: 1)
        capture("navHaviClosed")
    }

    func testHaviTopicOpensOutsideSheet() {
        let app = launch("haviThread")
        find(app, "havi-topics").tap()
        find(app, "havi-topic-day").tap()
        _ = find(app, "composer-input")
        XCTAssertTrue(find(app, "workspace-tab-1").isSelected)
        XCTAssertTrue(app.buttons["havi-topic-day"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["havi-topics"].exists)
        capture("navHaviTopic")
    }

    func testSettingsSections() {
        let app = launch("preferences")
        _ = find(app, "settings-profile")
        _ = find(app, "settings-appearance")
        let general = find(app, "settings-通用")
        if !general.isHittable { app.swipeUp() }
        capture("navSettingsGroups")
        general.tap()
        _ = find(app, "settings-reading")
        _ = find(app, "settings-pins")
        capture("navGeneral")
    }

    func testSettingsSearchAndProfile() {
        let app = launch("preferences")
        let searchButton = find(app, "搜索设置")
        let close = find(app, "settings-close")
        for item in [searchButton, close] {
            print("Settings control \(item.label) \(item.frame)")
            XCTAssertGreaterThanOrEqual(item.frame.width, 44)
            XCTAssertGreaterThanOrEqual(item.frame.height, 44)
        }
        XCTAssertEqual(searchButton.frame.midY, close.frame.midY, accuracy: 1)
        searchButton.tap()
        let search = find(app, "搜索设置内容")
        search.tap()
        search.typeText("Havi")
        _ = find(app, "Havi 记忆")
        capture("navSettingsSearch")
        find(app, "退出搜索").tap()
        find(app, "settings-profile").tap()
        _ = find(app, "更换头像")
        capture("navSettingsProfile")
    }

    func testUsagePeriods() {
        let app = launch("preferences")
        find(app, "settings-usage").tap()
        let month = find(app, "usage-period-30")
        func amount(_ element: XCUIElement) -> String {
            (element.value as? String ?? "").filter { $0.isNumber }
        }
        XCTAssertEqual(amount(month), "238700")
        let cumulative = find(app, "usage-lifetime")
        let initial = cumulative.label
        XCTAssertFalse(app.textFields["profile-name"].exists)
        capture("navUsageMonth")
        find(app, "7 天").tap()
        XCTAssertEqual(amount(find(app, "usage-period-7")), "233300")
        capture("navUsageWeek")
        find(app, "一年").tap()
        XCTAssertEqual(amount(find(app, "usage-period-365")), "1150000")
        XCTAssertEqual(cumulative.label, initial)
        capture("navUsageYear")
    }

    func testProfileDraft() {
        let app = launch("preferences")
        let profile = find(app, "settings-profile")
        let original = profile.label
        profile.tap()
        let name = find(app, "profile-name")
        XCTAssertFalse(app.segmentedControls.firstMatch.exists)
        name.tap()
        name.typeText("Test")
        capture("navProfileEditing")
        find(app, "取消编辑").tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 8))
        XCTAssertEqual(profile.label, original)
        profile.tap()
        let field = find(app, "profile-name")
        field.tap()
        field.typeText("New")
        find(app, "保存个人资料").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        XCTAssertTrue(profile.label.contains("New"))
    }

    private func assertComposerClearance(_ app: XCUIApplication) {
        let tab = find(app, "workspace-tab-0")
        let input = find(app, "composer-input")
        let gap = tab.frame.minY - input.frame.maxY
        print("Composer clearance: \(gap)")
        XCTAssertGreaterThanOrEqual(gap, 8)
    }

    func testStableTurn() {
        let app = launch("flowStable")
        let input = find(app, "composer-input")
        input.tap()
        input.typeText("Hello")
        find(app, "发送").tap()
        _ = find(app, "停止执行")
        // The copy control has a constant size and sits directly below the
        // prompt. Its Y position must survive the change to stored messages.
        let prompt = find(app, "copy-prompt")
        let start = prompt.frame.minY
        capture("navTurnLive")
        assertComposerClearance(app)
        // The fixture produces one event per character. Wait for actual
        // completion even when the simulator is running below real time.
        let reply = app.descendants(matching: .any).matching(identifier: "copy-answer").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 90))
        let done = find(app, "copy-prompt").frame.minY
        capture("navTurnDone")
        assertComposerClearance(app)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.58))
        middle.press(forDuration: 0.08, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -70)))
        let scrolled = find(app, "copy-prompt").frame.minY
        capture("navTurnScrolled")
        print("Turn positions: \(start), \(done), \(scrolled)")
        XCTAssertEqual(start, done, accuracy: 2)
        XCTAssertEqual(done, scrolled, accuracy: 2)
        XCTAssertEqual(app.buttons.matching(identifier: "copy-prompt").count, 1)
    }

    func testInlineSend() {
        let app = launch("flowTap")
        let input = find(app, "composer-input")
        input.tap()
        input.typeText("Hello")
        find(app, "发送").tap()
        _ = find(app, "inline-sidebar")
        _ = find(app, "停止执行")
        capture("navAfterSend")
        XCTAssertTrue(find(app, "workspace-tab-0").isSelected)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "composer-input").count, 1)
        XCTAssertFalse(app.buttons["recent-expand"].exists)
        capture("navInlineSend")
        find(app, "新会话").tap()
        _ = find(app, "composer-input")
        XCTAssertTrue(app.buttons["inline-sidebar"].waitForNonExistence(timeout: 5))
    }

    func testApprovalScopes() async throws {
        let app = launch("questionsPermission")
        let once = find(app, "approval-allow_once")
        let session = find(app, "approval-allow_always")
        let deny = find(app, "approval-deny")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertLessThanOrEqual(once.frame.maxY, session.frame.minY)
        XCTAssertLessThanOrEqual(session.frame.maxY, deny.frame.minY)
        XCTAssertTrue(once.isHittable && session.isHittable && deny.isHittable)
        capture("approvalChoices")
        deny.tap()
        XCTAssertTrue(deny.waitForNonExistence(timeout: 5))
    }

    func testExecutionSummary() async throws {
        let app = launch("agent")
        let timing = find(app, "execution-summary")
        let copy = find(app, "copy-answer")
        let fork = find(app, "fork-answer")
        XCTAssertEqual(fork.frame.midX - copy.frame.midX, 32, accuracy: 1)
        XCTAssertLessThanOrEqual(copy.frame.maxX, fork.frame.minX + 0.5)
        XCTAssertTrue(copy.isHittable && fork.isHittable)
        XCTAssertEqual(copy.label, "复制")
        copy.tap()
        // XCTest's first predicate poll may be delayed on a busy simulator.
        XCTAssertTrue(copy.label == "已复制" || copy.wait(for: \.label, toEqual: "已复制", timeout: 2))
        capture("navAnswerCopied")
        XCTAssertTrue(copy.wait(for: \.label, toEqual: "复制", timeout: 5))
        XCTAssertFalse(app.buttons["分享回复"].exists)
        XCTAssertFalse(app.buttons["更多操作"].exists)
        XCTAssertFalse(app.buttons["tool-summary"].exists)
        timing.tap()
        find(app, "tool-summary").tap()
        capture("navExecutionOpening")
        try await Task.sleep(for: .milliseconds(450))
        capture("navExecutionTools")
        timing.tap()
        capture("navExecutionClosing")
        XCTAssertTrue(app.buttons["tool-summary"].waitForNonExistence(timeout: 5))
        capture("navExecutionClosed")
    }

    // UIKit exposes the toolbar item's host frame to accessibility.
    // Measure the visible two-line glyph independently inside that target.
    private func menuCenter(_ control: XCUIElement, in app: XCUIApplication) throws -> CGPoint {
        let frame = control.frame
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        let bounds = app.frame
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / bounds.width
        let crop = CGRect(x: (frame.midX - 16) * scale, y: (frame.midY - 9) * scale,
                          width: 32 * scale, height: 18 * scale).integral
        let symbol = try XCTUnwrap(image.cropping(to: crop))
        let context = try XCTUnwrap(CGContext(data: nil, width: symbol.width, height: symbol.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(symbol, in: CGRect(x: 0, y: 0, width: symbol.width, height: symbol.height))
        let gray = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let columns = (0..<symbol.width).filter { x in
            (0..<symbol.height).contains { y in gray[y * context.bytesPerRow + x] < 128 }
        }
        let left = try XCTUnwrap(columns.first)
        let right = try XCTUnwrap(columns.last)
        XCTAssertEqual(CGFloat(right - left + 1) / scale, 18, accuracy: 1)
        let x = (crop.minX + CGFloat(left + right + 1) / 2) / scale
        let point = CGPoint(x: x, y: frame.midY)
        XCTAssertTrue(frame.contains(point))
        print("Workspace menu at \(point) within \(frame)")
        return point
    }

    func testWorkspaceHeader() throws {
        let app = launch("avatar")
        let home = find(app, "home-sidebar")
        let account = find(app, "workspace-account")
        XCTAssertGreaterThanOrEqual(account.frame.width, 42)
        XCTAssertEqual(account.frame.midY, home.frame.midY, accuracy: 1)
        let homeFrame = home.frame
        let center = try menuCenter(home, in: app)
        capture("navHomeAvatar")
        find(app, "workspace-tab-1").tap()
        let topics = find(app, "havi-topics")
        let haviCenter = try menuCenter(topics, in: app)
        XCTAssertEqual(haviCenter.x, center.x, accuracy: 1)
        XCTAssertEqual(haviCenter.y, center.y, accuracy: 1)
        capture("navHaviHeader")
        find(app, "workspace-tab-0").tap()
        _ = find(app, "home-sidebar")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: center.x, dy: center.y)).tap()
        _ = find(app, "sidebar-tab-0")
        find(app, "sidebar-tab-2").tap()
        let tools = find(app, "tools-sidebar")
        let settings = find(app, "workspace-account")
        XCTAssertEqual(tools.frame.midY, settings.frame.midY, accuracy: 1)
        XCTAssertEqual(tools.frame.midX, homeFrame.midX, accuracy: 1)
        let toolsCenter = try menuCenter(tools, in: app)
        XCTAssertEqual(toolsCenter.x, center.x, accuracy: 1)
        XCTAssertEqual(toolsCenter.y, center.y, accuracy: 1)
        capture("navToolsAvatar")
        settings.tap()
        _ = find(app, "settings-profile")
    }

    func testHomeInputClearance() {
        let app = launch()
        let home = find(app, "workspace-tab-0")
        home.tap()
        let input = find(app, "composer-input")
        capture("navHome")
        XCTAssertGreaterThanOrEqual(home.frame.minY - input.frame.maxY, 8)
        XCTAssertGreaterThanOrEqual(home.frame.height, 44)
    }

    func testHomeStackSwipes() {
        let app = launch("home")
        let start = find(app, "recent-expand").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -88)))
        capture("navSwipeUp")
        let middle = find(app, "recent-room-2").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.08, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 88)))
        _ = find(app, "recent-expand")
        capture("navSwipeDown")
        XCTAssertTrue(app.buttons["recent-room-2"].waitForNonExistence(timeout: 5))
    }

    func testRecentStackExpandsBeforeOpening() {
        let app = launch("home")
        let expand = find(app, "recent-expand")
        XCTAssertGreaterThanOrEqual(expand.frame.width, 44)
        XCTAssertFalse(app.buttons["recent-room-2"].exists)
        expand.tap()
        _ = find(app, "recent-room-2")
        capture("navRecentExpanded")
        find(app, "recent-collapse").tap()
        find(app, "recent-expand").tap()
        find(app, "recent-room-1").tap()
        _ = find(app, "新会话")
        capture("navRecentThread")
    }

    func testPhotoGroup() {
        let app = launch("photoGroup")
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "预览图片")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        first.tap()
        let next = app.buttons["下一张图片"]
        let previous = app.buttons["上一张图片"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(next.isEnabled && !previous.isEnabled)
        next.tap()
        XCTAssertTrue(previous.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertFalse(next.isEnabled)
        capture("navPhotoGroup")
        previous.tap()
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 8))
    }

    func testQuestionQueue() {
        let app = launch("questions")
        let next = find(app, "decision-next")
        XCTAssertFalse(next.isEnabled)
        XCTAssertFalse(app.buttons["choice-周五"].exists)
        let internalOnly = find(app, "choice-内部测试")
        internalOnly.tap()
        internalOnly.tap()
        XCTAssertTrue(next.isEnabled)
        capture("navQuestionFirst")
        find(app, "decision-next").tap()
        XCTAssertTrue(find(app, "decision-skip").isEnabled)
        XCTAssertTrue(find(app, "decision-other").exists)
        find(app, "choice-文件预览").tap()
        find(app, "decision-back").tap()
        find(app, "decision-close").tap()
        find(app, "decision-open").tap()
        XCTAssertTrue(find(app, "decision-next").isEnabled)
        find(app, "decision-next").tap()
        XCTAssertTrue(find(app, "decision-submit").isEnabled)
        capture("navQuestionMulti")
        find(app, "decision-submit").tap()
        find(app, "choice-周五").tap()
        capture("navQuestionQueued")
        find(app, "decision-submit").tap()
        XCTAssertTrue(app.buttons["decision-open"].waitForNonExistence(timeout: 5))
    }

    func testUnpinSelectedTab() {
        let app = launch("pinnedComputer")
        let pinned = find(app, "workspace-tab-7")
        XCTAssertTrue(pinned.isSelected)
        pinned.press(forDuration: 1.2)
        choose(find(app, "从底部导航移除"), in: app)
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 10))
        _ = find(app, "tool-7")
        XCTAssertTrue(find(app, "workspace-tab-2").isSelected)
        capture("navTabUnpinned")
    }

    func testHomeModelControl() {
        let app = launch("home")
        find(app, "composer-input").tap()
        let model = find(app, "composer-model")
        XCTAssertGreaterThanOrEqual(model.frame.height, 44)
        XCTAssertTrue(app.buttons["workspace-tab-0"].waitForNonExistence(timeout: 5))
        model.tap()
        _ = find(app, "使用默认模型")
        capture("navModelPicker")
    }

    func testRemoveImmediatelyAfterPin() {
        let app = launch()
        find(app, "tool-7").press(forDuration: 1.2)
        capture("navFirstPinMenu")
        choose(find(app, "添加到底部导航"), in: app)
        _ = find(app, "workspace-tab-7")
        find(app, "tool-7").press(forDuration: 1.2)
        capture("navImmediateUnpinMenu")
        choose(find(app, "从底部导航移除"), in: app)
        XCTAssertTrue(app.buttons["workspace-tab-7"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(find(app, "workspace-tab-2").isSelected)
    }

    func testSidebarKeepsControlsFixed() {
        let app = launch("sidebar")
        let header = find(app, "sidebar-tab-0")
        let footer = find(app, "新建聊天")
        let row = find(app, "sidebar-history-9")
        let initial = (header.frame, footer.frame, row.frame)
        let gutter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.71))
        gutter.press(forDuration: 0.08, thenDragTo: gutter.withOffset(CGVector(dx: -8, dy: -160)), withVelocity: .slow, thenHoldForDuration: 0.4)
        capture("navSidebarScroll")
        XCTAssertEqual(header.frame, initial.0)
        XCTAssertEqual(footer.frame, initial.1)
        XCTAssertLessThan(row.frame.midY, initial.2.midY - 40)
        let scrolled = row.frame
        gutter.press(forDuration: 0.08, thenDragTo: gutter.withOffset(CGVector(dx: -25, dy: 2)),
                     withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertEqual(header.frame, initial.0)
        XCTAssertEqual(footer.frame, initial.1)
        XCTAssertEqual(row.frame.midY, scrolled.midY, accuracy: 1)
        capture("navSidebarCancelled")
        gutter.press(forDuration: 0.08, thenDragTo: gutter.withOffset(CGVector(dx: -160, dy: 15)))
        let closed = header.waitForNonExistence(timeout: 5)
        capture("navSidebarReleased")
        if !closed { print(app.debugDescription) }
        XCTAssertTrue(closed)
        XCTAssertFalse(footer.exists)
        XCTAssertFalse(row.exists)
    }

    func testSidebarSwipeAndReverse() {
        let app = launch("home")
        _ = find(app, "recent-expand")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.52))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.55))
        edge.press(forDuration: 0.08, thenDragTo: edge.withOffset(CGVector(dx: 150, dy: 1)))
        let home = find(app, "sidebar-tab-0")
        capture("navSidebarDrag")
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: -155, dy: 3)))
        let closed = home.waitForNonExistence(timeout: 5)
        capture("navSidebarClosed")
        if !closed { print(app.debugDescription) }
        XCTAssertTrue(closed)
        XCTAssertTrue(find(app, "workspace-tab-0").isSelected)
        find(app, "recent-expand").tap()
        _ = find(app, "recent-room-2")
    }

    func testRemovePinnedCard() {
        let app = launch("toolsPinnedStart")
        _ = find(app, "workspace-tab-7")
        find(app, "tool-7").press(forDuration: 1.2)
        let unpin = find(app, "从底部导航移除")
        capture("navFreshPinnedMenu")
        choose(unpin, in: app)
        XCTAssertTrue(app.buttons["workspace-tab-7"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(find(app, "workspace-tab-2").isSelected)
    }

    func testLongPressAndRemove() {
        let app = launch()
        let computer = find(app, "tool-7")
        computer.press(forDuration: 1.2)
        let pin = find(app, "添加到底部导航")
        capture("navPinMenu")
        choose(pin, in: app)
        _ = find(app, "workspace-tab-7")
        find(app, "tool-7").tap()
        _ = find(app, "computer-project-p")
        XCTAssertTrue(find(app, "workspace-tab-7").isSelected)
        capture("navFromPin")
        find(app, "workspace-tab-2").tap()
        find(app, "tools-sidebar").tap()
        let shortcut = find(app, "sidebar-tab-7")
        let standard = find(app, "sidebar-tab-0").frame
        capture("navSidebarPinned")
        XCTAssertEqual(shortcut.frame.minX, standard.minX, accuracy: 1)
        XCTAssertEqual(shortcut.frame.height, standard.height, accuracy: 1)
        shortcut.tap()
        _ = find(app, "computer-project-p")
        XCTAssertTrue(find(app, "workspace-tab-7").isSelected)
        find(app, "workspace-tab-2").tap()
        find(app, "tool-7").press(forDuration: 1.2)
        let unpin = find(app, "从底部导航移除")
        capture("navUnpinMenu")
        choose(unpin, in: app)
        let removed = app.buttons["workspace-tab-7"].waitForNonExistence(timeout: 10)
        capture("navRemoved")
        XCTAssertTrue(removed)
        find(app, "tools-sidebar").tap()
        _ = find(app, "sidebar-tab-2")
        XCTAssertFalse(app.buttons["sidebar-tab-7"].exists)
        capture("navSidebarRemoved")
    }

    func testOpenThreadFromTools() {
        let app = launch()
        capture("navTools")
        find(app, "tool-7").tap()
        find(app, "computer-project-p").tap()
        find(app, "computer-thread-1").tap()
        // Both the task launcher and thread expose a composer. Wait for
        // the thread heading before measuring the new screen.
        _ = find(app, "computer-thread-title")
        let input = find(app, "composer-input")
        let more = find(app, "workspace-tab-2")
        XCTAssertTrue(more.isSelected)
        capture("navThread")
        XCTAssertGreaterThanOrEqual(more.frame.minY - input.frame.maxY, 8)
    }

    func testFocusAndDismiss() {
        let app = launch()
        find(app, "tool-7").tap()
        _ = find(app, "computer-project-p")
        XCTAssertFalse(app.buttons["选择项目"].exists)
        find(app, "composer-input").tap()
        let project = find(app, "选择项目")
        capture("navFocus")
        XCTAssertFalse(app.buttons["workspace-tab-2"].exists)
        project.tap()
        let projectChoice = find(app, "target-project-p")
        capture("navProjectSheet")
        projectChoice.tap()
        let branch = find(app, "选择分支")
        capture("navProject")
        branch.tap()
        let branchChoice = find(app, "target-branch-feature/drafts")
        capture("navBranchSheet")
        branchChoice.tap()
        _ = find(app, "收起新任务输入框")
        capture("navBranch")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
        _ = find(app, "workspace-tab-2")
        XCTAssertFalse(app.buttons["选择分支"].exists)
        _ = find(app, "computer-project-p")
        capture("navClosed")
    }
}
