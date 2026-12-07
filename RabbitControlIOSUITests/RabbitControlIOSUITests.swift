import XCTest

final class RabbitControlIOSUITests: XCTestCase {
    @MainActor private func capture(_ name: String, app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingMockAuth"]
        app.launch()
        return app
    }

    /// 未登录且尚未配置服务器的首次启动参数（仅覆盖本次启动的参数域，不改动持久化数据）。
    private let firstRunArguments = ["-auth.session", "signed-out", "-auth.savedServers", "", "-auth.serverTarget", ""]

    /// 首次启动先停在服务器引导；模拟器选用本机调试服务后进入登录表单。
    @MainActor private func continueWithLocalServer(_ app: XCUIApplication) -> XCUIElement {
        let useLocal = app.buttons["login.server.useLocal"]
        XCTAssertTrue(useLocal.waitForExistence(timeout: 5))
        useLocal.tap()
        let submit = app.buttons["login.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        return submit
    }

    /// 从品牌区服务器胶囊菜单中选择指定项。
    @MainActor private func chooseServerMenuItem(_ title: String, in app: XCUIApplication) {
        app.buttons["login.serverMenu"].tap()
        let item = app.buttons[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
    }

    /// 点设备行进入详情页并等待目标控件出现：启动后首帧偶发吞掉点击，未进入详情时重试一次。
    @MainActor private func openDevice(_ id: String, waitFor identifier: String, in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons["device.\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let target = app.buttons[identifier]
        if !target.waitForExistence(timeout: 3), row.exists, row.isHittable {
            row.tap()
        }
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        return target
    }

    @MainActor private func tapRow(_ id: String, in app: XCUIApplication) {
        let row = app.buttons[id]
        _ = row.waitForExistence(timeout: 3)
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
    }

    @MainActor func testBottomTabsUseStandardFullWidthSize() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 使用左侧常驻导航栏而非底部等分栏")
        let app = launch()
        let tabs = [
            app.buttons["tab.我的设备"],
            app.buttons["tab.远程协助"],
            app.buttons["tab.我的"],
        ]
        for tab in tabs {
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            XCTAssertTrue(tab.isHittable)
            XCTAssertGreaterThanOrEqual(tab.frame.width, app.frame.width / 3 - 1)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 49)
        }
    }

    @MainActor func testAssistIsStandaloneAndReturnsToOrigin() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 协助页验证由专属分栏测试覆盖")
        let app = launch()
        capture("devices-home", app: app)
        app.buttons["tab.远程协助"].tap()
        let connect = app.buttons["assist.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(connect.isEnabled)
        // 协助页是底部 Tab,底栏在协助页可见、进会话后隐藏
        XCTAssertTrue(app.buttons["tab.我的设备"].exists)
        capture("assist-page", app: app)
        let target = app.textFields["assist.partnerID"]
        target.tap(); target.typeText("123")
        app.buttons["清除连接目标"].tap()
        XCTAssertEqual(target.value as? String, "九位设备 ID 或 IP:端口")
        let field = app.textFields["assist.partnerID"]
        field.tap(); field.typeText("127.0.0.1:9901\n")
        let exit = app.buttons["session.exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab.我的"].exists)
        app.buttons["session.controlCenter"].tap()
        app.buttons["完成"].tap()
        exit.tap()
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "127.0.0.1:9901")
    }

    @MainActor func testAccountDeviceSearchAndOfflineState() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 搜索已内联集成在设备分栏中")
        let app = launch()
        app.buttons["devices.allDevices"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let tabGone = NSPredicate(format: "exists == false")
        expectation(for: tabGone, evaluatedWith: app.buttons["tab.我的"])
        waitForExpectations(timeout: 3)
        if !search.isHittable { app.swipeDown() }; search.tap(); search.typeText("Gaming")
        let row = app.buttons["all.device.gaming"]
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertFalse(app.buttons["detail.enterDesktop"].isEnabled)
        XCTAssertFalse(app.buttons["detail.watchMode"].isEnabled)
        let wolButton = app.buttons["detail.wakeOnLan"]
        XCTAssertTrue(wolButton.waitForExistence(timeout: 3))
        XCTAssertTrue(wolButton.isEnabled)
        wolButton.tap()
        XCTAssertTrue(app.staticTexts["已发送远程开机指令"].waitForExistence(timeout: 2))
        capture("offline-detail", app: app)
        app.buttons["detail.copyID"].tap()
        XCTAssertTrue(app.staticTexts["已复制设备 ID"].waitForExistence(timeout: 2))
    }

    @MainActor func testClearUnmatchedSearchRestoresDevices() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 搜索已内联集成在设备分栏中")
        let app = launch()
        app.buttons["devices.allDevices"].tap()
        let search = app.searchFields.firstMatch
        if !search.isHittable { app.swipeDown() }
        search.tap(); search.typeText("no-such-device\n")
        let clear = app.buttons["清除搜索"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(app.buttons["all.device.mac-mini"].waitForExistence(timeout: 5))
    }

    @MainActor func testSignedOutRequiresLoginAndServerValidation() {
        let app = XCUIApplication()
        app.launchArguments = firstRunArguments
        app.launch()

        // 首次使用先连接服务器：非法地址不可检测，粘贴完整地址可识别协议与端口
        let address = app.textFields["login.server.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab.我的"].exists)
        let probe = app.buttons["login.server.probe"]
        XCTAssertFalse(probe.isEnabled)
        capture("login-server-setup", app: app)
        address.tap()
        address.typeText("bad host")
        XCTAssertFalse(probe.isEnabled)
        app.buttons["login.server.clearAddress"].tap()
        address.typeText("https://rc.example.com:8443/")
        XCTAssertTrue(probe.isEnabled)

        let submit = continueWithLocalServer(app)
        XCTAssertFalse(submit.isEnabled)
        capture("login-page", app: app)

        // 校验邮箱清理、明密文切换与注册强度反馈
        let emailField = app.textFields["login.email"]
        XCTAssertTrue(emailField.exists)
        emailField.tap()
        emailField.typeText("bad@")
        let securePass = app.secureTextFields["login.password"]
        securePass.tap()
        securePass.typeText("short1")
        XCTAssertFalse(app.buttons["login.submit"].isEnabled)
        app.buttons["login.clearEmail"].tap()
        emailField.typeText("demo@example.com")
        app.buttons["login.togglePassword"].tap()
        let plainPass = app.textFields["login.password"]
        XCTAssertTrue(plainPass.waitForExistence(timeout: 2))
        XCTAssertEqual(plainPass.value as? String, "short1")
        XCTAssertTrue(app.buttons["login.submit"].isEnabled)
        app.buttons["login.tab.register"].tap()
        XCTAssertFalse(app.buttons["login.submit"].isEnabled)
        XCTAssertTrue(app.otherElements["login.passwordStrength"].exists || app.staticTexts["login.passwordStrength"].exists)
        plainPass.tap()
        plainPass.typeText("2345")
        XCTAssertTrue(app.buttons["login.submit"].isEnabled)
        capture("register-page-filled", app: app)

        // 服务器胶囊：内联添加服务器可返回登录，管理服务器打开完整的服务器管理面板
        chooseServerMenuItem("添加服务器", in: app)
        XCTAssertTrue(app.textFields["login.server.address"].waitForExistence(timeout: 5))
        app.buttons["login.server.back"].tap()
        XCTAssertTrue(app.buttons["login.submit"].waitForExistence(timeout: 5))

        chooseServerMenuItem("管理服务器", in: app)
        let addServer = app.buttons["server.add"]
        XCTAssertTrue(addServer.waitForExistence(timeout: 5))
        addServer.tap()
        let host = app.textFields["服务器主机名或 IP"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        host.tap(); host.typeText("/path")
        XCTAssertFalse(app.buttons["server.editor.save"].isEnabled)
        XCTAssertFalse(app.buttons["server.editor.testConnection"].isEnabled)
        app.buttons["server.editor.cancel"].tap()
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["login.submit"].waitForExistence(timeout: 5))
    }

    @MainActor func testPasswordFieldsAndCancel() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 修改密码内嵌在设置分栏右侧")
        let app = launch()
        app.buttons["tab.我的"].tap()
        capture("profile-page", app: app)
        tapRow("profile.修改密码", in: app)
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.secureTextFields.count, 3)
        XCTAssertFalse(app.buttons["确定"].isEnabled)
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["profile.修改密码"].waitForExistence(timeout: 5))
    }

    @MainActor func testEndFromControlHubReturnsToDevice() {
        let app = launch()
        let desktop = openDevice("mac-mini", waitFor: "detail.enterDesktop", in: app)
        desktop.tap()
        let controls = app.buttons["session.controlCenter"]
        XCTAssertTrue(controls.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controls.isHittable && !desktop.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        controls.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)).tap()
        let end = app.buttons["结束远程协助"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        XCTAssertTrue(end.isHittable)
        end.tap()
        app.buttons["结束会话"].tap()
        let button = app.buttons["detail.enterDesktop"]
        let returned = NSPredicate(format: "isHittable == true")
        expectation(for: returned, evaluatedWith: button)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(app.buttons["session.exit"].exists)
    }

    @MainActor func testWatchSessionDoesNotExposeControlTools() {
        let app = launch()
        openDevice("mac-mini", waitFor: "detail.watchMode", in: app).tap()
        XCTAssertFalse(app.buttons["tab.我的设备"].exists)
        app.buttons["session.controlCenter"].tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 5))
        capture("watch-controls", app: app)
        XCTAssertFalse(app.buttons["文件传输"].exists)
        XCTAssertFalse(app.buttons["hub.tool.files"].exists)
        XCTAssertFalse(app.buttons["hub.route.input"].exists)
        XCTAssertFalse(app.switches["悬浮鼠标工具条"].exists)
        XCTAssertFalse(app.buttons["session.keyboard"].exists)
        app.buttons["完成"].tap(); app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testProfileSettingsAndServerCancel() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 设置采用主从同屏内嵌面板")
        let app = launch()
        app.buttons["tab.我的"].tap(); tapRow("profile.设置", in: app)
        XCTAssertTrue(app.buttons["settings.quality.自动"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab.我的设备"].exists)
        let hud = app.switches["settings.showHUD"]
        for _ in 0..<3 where !hud.exists { app.swipeUp() }
        XCTAssertTrue(hud.exists)
        app.navigationBars.buttons.firstMatch.tap()
        tapRow("profile.网络代理", in: app)
        XCTAssertTrue(app.buttons["proxy.save"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tapRow("profile.服务器设置", in: app)
        XCTAssertTrue(app.buttons["server.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["保存"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["profile.设置"].waitForExistence(timeout: 5))
    }

    @MainActor func testProfileRoutesOpenFocusedPages() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 设置采用主从同屏内嵌面板")
        let app = launch()
        app.buttons["tab.我的"].tap()
        let pages: [(String, XCUIElement)] = [
            ("profile.操控方式", app.buttons["settings.touchMode.trackpad"]),
            ("profile.会话与连接", app.switches["settings.audioDefault"]),
            ("profile.应用锁", app.navigationBars["本地应用锁"]),
            ("profile.本机设备", app.textFields["settings.localDeviceName"]),
            ("profile.诊断日志", app.switches["debugLog.toggle"]),
            ("profile.关于", app.navigationBars["关于 RabbitControl"]),
        ]
        for (row, marker) in pages {
            tapRow(row, in: app)
            XCTAssertTrue(marker.waitForExistence(timeout: 5), row)
            XCTAssertFalse(app.buttons["tab.我的"].exists, row)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["tab.我的"].waitForExistence(timeout: 5), row)
        }
        app.swipeDown(); app.swipeDown()
        app.buttons["profile.hero.devices"].tap()
        XCTAssertTrue(app.buttons["devices.allDevices"].waitForExistence(timeout: 5))
    }

    @MainActor func testAssistHistoryPageFillsTarget() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 协助页验证由专属分栏测试覆盖")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingMockAuth", "-assist.recent", "(192.168.1.10:9901)", "-assist.favorites", "()"]
        app.launch()
        app.buttons["tab.远程协助"].tap()
        let all = app.buttons["assist.history.all"]
        for _ in 0..<3 where !(all.exists && all.isHittable) { app.swipeUp() }
        all.tap()
        let row = app.buttons["history.row.192.168.1.10:9901"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let field = app.textFields["assist.partnerID"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "192.168.1.10:9901")
        XCTAssertTrue(app.buttons["assist.connect"].isEnabled)
    }

    @MainActor func testLandscapeRegistrationFitsAboveNavigationAfterClosingSettings() {
        let app = XCUIApplication()
        // Override the persisted account only in this launch's argument domain.
        app.launchArguments = firstRunArguments + ["-AppleInterfaceStyle", "Dark"]
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        _ = continueWithLocalServer(app)
        app.buttons["login.tab.register"].tap()
        chooseServerMenuItem("管理服务器", in: app)
        app.buttons["关闭"].tap()
        let submit = app.buttons["login.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertEqual(submit.label, "注册并登录")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertLessThanOrEqual(submit.frame.maxY, app.windows.firstMatch.frame.maxY)
    }

    @MainActor func testMoreToolsMenuUsesDesignedModalAndPowerConfirm() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad 详情台直接平铺工具与电源磁贴")
        let app = launch()
        openDevice("mac-mini", waitFor: "detail.more", in: app).tap()

        XCTAssertTrue(app.staticTexts["更多工具"].waitForExistence(timeout: 5))
        for id in ["moreTools.files", "moreTools.watch", "moreTools.terminal", "moreTools.portMapping", "moreTools.reboot", "moreTools.shutdown"] {
            XCTAssertTrue(app.buttons[id].exists, id)
        }
        XCTAssertTrue(app.buttons["moreTools.reorder"].exists)
        XCTAssertTrue(app.buttons["moreTools.close"].exists)
        capture("more-tools-menu", app: app)

        app.buttons["moreTools.reboot"].tap()
        XCTAssertTrue(app.staticTexts["重启设备"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["powerConfirm.cancel"].exists)
        XCTAssertTrue(app.buttons["powerConfirm.confirm"].exists)
        capture("more-tools-power-confirm", app: app)
        app.buttons["powerConfirm.cancel"].tap()
        XCTAssertTrue(app.buttons["moreTools.files"].waitForExistence(timeout: 3))

        app.buttons["moreTools.close"].tap()
        let menuGone = NSPredicate(format: "exists == false")
        expectation(for: menuGone, evaluatedWith: app.staticTexts["更多工具"])
        waitForExpectations(timeout: 3)
    }

    @MainActor func testSessionPillQuickModeCollapseAndGuideReplay() {
        let app = launch()
        openDevice("mac-mini", waitFor: "detail.enterDesktop", in: app).tap()

        let quickMode = app.buttons["session.quickTouchMode"]
        XCTAssertTrue(quickMode.waitForExistence(timeout: 5))
        let initialLabel = quickMode.label
        quickMode.tap()
        XCTAssertNotEqual(quickMode.label, initialLabel)
        quickMode.tap()
        XCTAssertEqual(quickMode.label, initialLabel)

        app.buttons["session.collapseControls"].tap()
        let expand = app.buttons["session.expandControls"]
        XCTAssertTrue(expand.waitForExistence(timeout: 3))
        expand.tap()
        XCTAssertTrue(app.buttons["session.controlCenter"].waitForExistence(timeout: 3))

        app.buttons["session.controlCenter"].tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 5))
        let replay = app.buttons["hub.replayGuide"]
        for _ in 0..<5 where !(replay.exists && replay.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(replay.waitForExistence(timeout: 3))
        replay.tap()
        let skip = app.buttons["跳过"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        capture("session-gesture-guide", app: app)
        skip.tap()

        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    // MARK: - 会话工具条、键盘扩展条与控制中心

    /// 以全屏布局进入 mock 会话：固定直点触控与隐藏的扩展条，避免上一用例持久化的偏好影响布局。
    @MainActor private func launchSession(extraArguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestingMockAuth", "-rc.hasSeenGestureGuide", "YES", "-rc.toolbarAutoFade", "NO",
            "-rc.touchMode", "directTouch", "-rc.portraitLayout", "fullscreen",
            "-rc.keyboardBarVisible", "NO", "-rc.keyboardPage", "basic", "-rc.mousePaletteVisible", "NO",
            "-rc.toolbarHideWhenCollapsed", "NO",
        ] + extraArguments
        app.launch()
        openDevice("mac-mini", waitFor: "detail.enterDesktop", in: app).tap()
        XCTAssertTrue(app.buttons["session.controlCenter"].waitForExistence(timeout: 8))
        return app
    }

    /// 长按工具条按钮弹出原生菜单后点选菜单项（菜单出现动画结束前点击会被系统忽略）。
    @MainActor private func choose(_ item: String, fromMenuOf identifier: String, in app: XCUIApplication) {
        app.buttons[identifier].press(forDuration: 1.0)
        let entry = app.buttons[item]
        XCTAssertTrue(entry.waitForExistence(timeout: 3), item)
        sleep(2)
        entry.tap()
    }

    @MainActor func testToolbarKeyboardBarPagesAndClose() {
        let app = launchSession()
        app.buttons["session.keyboard"].tap()
        let typing = app.buttons["sessionbar.typing"]
        XCTAssertTrue(typing.waitForExistence(timeout: 3))
        typing.tap()
        XCTAssertTrue(app.buttons["sessionbar.key.Esc"].exists)
        let page = app.buttons["sessionbar.page"]
        page.tap()
        XCTAssertTrue(app.buttons["sessionbar.key.←"].waitForExistence(timeout: 2))
        page.tap()
        XCTAssertTrue(app.buttons["sessionbar.key.F5"].waitForExistence(timeout: 2))
        page.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sessionbar.combo.'")).firstMatch.waitForExistence(timeout: 2))
        capture("session-keyboard-shortcuts", app: app)
        app.buttons["sessionbar.close"].tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: typing)
        waitForExpectations(timeout: 3)
        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testToolbarMenusOpenMousePaletteAndQualityPage() {
        let app = launchSession()
        choose("悬浮鼠标条", fromMenuOf: "session.quickTouchMode", in: app)
        let left = app.buttons["mouse.left"]
        XCTAssertTrue(left.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["mouse.drag"].exists)
        XCTAssertTrue(app.buttons["mouse.scrollUp"].exists)
        capture("session-mouse-palette", app: app)
        app.buttons["mouse.close"].tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: left)
        waitForExpectations(timeout: 3)

        app.buttons["session.qualityMenu"].tap()
        let settings = app.buttons["画质与显示器设置…"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        sleep(1)
        settings.tap()
        XCTAssertTrue(app.buttons["hub.quality.自动"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["画质与分辨率"].exists)
        app.buttons["完成"].tap()
        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testControlCenterQuickTogglesAndCategoryPages() {
        let app = launchSession()
        app.buttons["session.controlCenter"].tap()
        let keyboardToggle = app.buttons["hub.toggle.keyboard"]
        XCTAssertTrue(keyboardToggle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["hub.tool.files"].exists)
        keyboardToggle.tap()
        XCTAssertEqual(keyboardToggle.value as? String, "已显示")
        keyboardToggle.tap()
        XCTAssertEqual(keyboardToggle.value as? String, "已隐藏")

        let back = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' AND label == '控制中心'")).firstMatch
        let pages: [(route: String, marker: String)] = [
            ("hub.route.input", "input.touchMode.trackpad"),
            ("hub.route.security", "hub.watchOnlyToggle"),
            ("hub.route.layout", "layout.toolbarDock"),
        ]
        for page in pages {
            let row = app.buttons[page.route]
            for _ in 0..<4 where !(row.exists && row.isHittable) {
                app.collectionViews.firstMatch.swipeUp()
            }
            XCTAssertTrue(row.waitForExistence(timeout: 3), page.route)
            row.tap()
            let marker = app.descendants(matching: .any)[page.marker]
            XCTAssertTrue(marker.waitForExistence(timeout: 3), page.marker)
            back.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 3))
        }
        capture("control-center-categories", app: app)
        app.buttons["完成"].tap()
        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testFadedToolbarStillRespondsToTaps() {
        // 闲置淡出后的工具条叠在画面触控层之上，轻点必须由工具条按钮处理，不能穿透成远端点击
        let app = launchSession(extraArguments: ["-rc.toolbarAutoFade", "YES"])
        sleep(6)
        app.buttons["session.collapseControls"].tap()
        let expand = app.buttons["session.expandControls"]
        XCTAssertTrue(expand.waitForExistence(timeout: 3))
        sleep(6)
        expand.tap()
        let controls = app.buttons["session.controlCenter"]
        XCTAssertTrue(controls.waitForExistence(timeout: 3))
        sleep(6)
        controls.tap()
        // iPhone 竖屏为底部面板（「完成」关闭），iPad 为并排检查器（inspector.close 关闭）
        let done = app.buttons["完成"]
        let inspectorClose = app.buttons["inspector.close"]
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            done.exists || inspectorClose.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 5), .completed)
        if done.exists { done.tap() } else { inspectorClose.tap() }
        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testFourFingerTapRestoresFullyHiddenToolbar() {
        // 仅覆盖本次启动的参数域：收起后完全隐藏工具条
        let app = launchSession(extraArguments: ["-rc.toolbarHideWhenCollapsed", "YES"])
        let exit = app.buttons["session.exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        app.buttons["session.collapseControls"].tap()
        let hint = app.staticTexts["工具条已隐藏，四指轻点画面可重新显示"]
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        XCTAssertFalse(exit.exists)
        XCTAssertFalse(app.buttons["session.expandControls"].exists)
        capture("session-toolbar-hidden", app: app)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 8))

        // 四指轻点画面：工具条重新出现；再次四指轻点收起
        app.windows.firstMatch.tap(withNumberOfTaps: 1, numberOfTouches: 4)
        XCTAssertTrue(exit.waitForExistence(timeout: 3))
        app.windows.firstMatch.tap(withNumberOfTaps: 1, numberOfTouches: 4)
        XCTAssertTrue(exit.waitForNonExistence(timeout: 3))
        app.windows.firstMatch.tap(withNumberOfTaps: 1, numberOfTouches: 4)
        XCTAssertTrue(exit.waitForExistence(timeout: 3))

        exit.tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    // MARK: - iPad 独立分栏工作台验证

    @MainActor func testIPadWorkspaceSplitAndSessionInspector() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "仅在 iPad 模拟器运行分栏工作台验证")
        XCUIDevice.shared.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingMockAuth", "-AppleInterfaceStyle", "Light"]
        app.launch()

        // 1. 左侧常驻导航 + 中栏设备列表 + 右栏常驻详情台同时同屏可见
        XCTAssertTrue(app.buttons["tab.我的设备"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["device.mac-mini"].exists)
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["detail.files"].exists)
        XCTAssertTrue(app.buttons["detail.terminal"].exists)
        XCTAssertTrue(app.buttons["detail.portMapping"].exists)
        capture("ipad-01-devices-landscape-light", app: app)

        // 切换离线设备后右侧详情原地更新远程开机入口
        app.buttons["device.gaming"].tap()
        let wol = app.buttons["detail.wakeOnLan"]
        XCTAssertTrue(wol.waitForExistence(timeout: 3))
        XCTAssertTrue(wol.isEnabled)
        app.buttons["device.mac-mini"].tap()

        // 2. 远程协助双栏工作台 + 收藏与最近连接面板
        app.buttons["tab.远程协助"].tap()
        XCTAssertTrue(app.textFields["assist.partnerID"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["收藏与最近连接"].exists)
        capture("ipad-02-assist-landscape-light", app: app)

        // 3. 我的主从设置中心：右侧同屏切换配置面板
        app.buttons["tab.我的"].tap()
        XCTAssertTrue(app.buttons["settings.quality.自动"].waitForExistence(timeout: 5))
        capture("ipad-03-profile-settings-landscape-light", app: app)
        app.buttons["profile.服务器设置"].tap()
        XCTAssertTrue(app.buttons["server.add"].waitForExistence(timeout: 3))
        app.buttons["profile.网络代理"].tap()
        XCTAssertTrue(app.buttons["proxy.save"].waitForExistence(timeout: 3))

        // 4. 远控会话舞台 + 右侧并排工具抽屉（不遮挡左侧舞台）
        app.buttons["tab.我的设备"].tap()
        app.buttons["detail.enterDesktop"].tap()
        let controlBtn = app.buttons["session.controlCenter"]
        XCTAssertTrue(controlBtn.waitForExistence(timeout: 5))
        controlBtn.tap()

        let termTab = app.buttons["inspector.tab.terminal"]
        XCTAssertTrue(termTab.waitForExistence(timeout: 3))
        // 右侧抽屉展开时，左侧舞台顶部退出按钮依然可点（非遮罩 Sheet）
        XCTAssertTrue(app.buttons["session.exit"].isHittable)
        capture("ipad-04-session-inspector-hub", app: app)

        termTab.tap()
        capture("ipad-05-session-inspector-terminal", app: app)
        app.buttons["inspector.close"].tap()
        app.buttons["session.exit"].tap()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
    }

    @MainActor func testIPadDarkAndForcedLandscapeLock() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "仅在 iPad 模拟器运行深色工作台与强制横屏验证")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .landscapeLeft }

        // 1. 深色模式双栏登录工作台
        let loginApp = XCUIApplication()
        loginApp.launchArguments = firstRunArguments + ["-AppleInterfaceStyle", "Dark"]
        loginApp.launch()
        XCTAssertTrue(loginApp.textFields["login.server.address"].waitForExistence(timeout: 5))
        capture("ipad-06a-login-server-setup-landscape-dark", app: loginApp)
        _ = continueWithLocalServer(loginApp)
        capture("ipad-06-login-landscape-dark", app: loginApp)
        loginApp.terminate()

        // 2. 深色模式主页 + 物理设备切至竖屏时界面依然强制维持三栏横屏
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingMockAuth", "-AppleInterfaceStyle", "Dark"]
        app.launch()
        XCTAssertTrue(app.buttons["detail.enterDesktop"].waitForExistence(timeout: 5))
        capture("ipad-07-devices-landscape-dark", app: app)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["tab.我的设备"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["device.mac-mini"].exists)
        XCTAssertTrue(app.buttons["detail.enterDesktop"].exists)
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertGreaterThan(windowFrame.width, windowFrame.height, "iPad 物理竖屏持握时应用窗口应强制维持横屏宽高比")
        capture("ipad-08-devices-forced-landscape", app: app)
    }

    @MainActor func testEditingCurrentServerPortsUpdatesImmediatelyWithoutDuplicates() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingMockAuth", "-auth.savedServers", "", "-auth.serverTarget", ""]
        app.launch()

        let profileTab = app.buttons["tab.我的"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 5))
        profileTab.tap()

        tapRow("profile.服务器设置", in: app)
        let editCurrent = app.buttons["server.editCurrent"]
        XCTAssertTrue(editCurrent.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["全部服务器（1）"].waitForExistence(timeout: 5))
        editCurrent.tap()

        let signalField = app.textFields["server.editor.signalPort"]
        XCTAssertTrue(signalField.waitForExistence(timeout: 5))
        replaceText(in: signalField, with: "31116")

        let relayField = app.textFields["server.editor.relayPort"]
        XCTAssertTrue(relayField.waitForExistence(timeout: 5))
        replaceText(in: relayField, with: "31117")

        app.buttons["server.editor.save"].tap()

        XCTAssertTrue(app.staticTexts["信令 :31116 · 中继 :31117"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["全部服务器（1）"].exists)
    }

    @MainActor private func replaceText(in field: XCUIElement, with text: String) {
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let current = (field.value as? String) ?? ""
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: max(current.count, 8))
        field.typeText(deletes + text)
    }
}
