# AGENTS.md

## 构建与验证

- 构建：`xcodebuild build -project RabbitControlIOS.xcodeproj -scheme RabbitControlIOS -destination "$(./scripts/simulator-destination.sh)"`
- 全部测试：`xcodebuild test`（同上参数），或 `just test`；iPad 专属 UI 测试需在 iPad 模拟器上运行（iPhone 上会跳过）。
- 结果查看：`xcrun xcresulttool get test-results summary --path <bundle>.xcresult`；截图附件导出：`xcrun xcresulttool export attachments --path <bundle>.xcresult --output-path <dir>`。
- CI 以 `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` 构建，本地提交前用同一参数跑一遍；新版 Swift 可能引入新警告（如 `#SendableMetatypes`），本地不报错不代表 CI 能过。
- 升级内核：改 `scripts/fetch-core-xcframework.sh` 的 `PINNED_CORE_TAG` / `PINNED_SHA`（取目标 Release 的 `platform-ios.json`），再 `just sync-core` 同步头文件；仓库不存放二进制归档，FFI 能力宏（`RC_HAS_*`）以随包头文件为准。
- `project.yml` 中的 `CADisableMinimumFrameDurationOnPhone` 不要删除：缺少它时 ProMotion iPhone 的视频渲染被限制在 60Hz，90 / 120fps 档位失效（`AppBundleTests` 有校验）。

## 模拟器注意事项

- UI 测试启动前先设 `XCUIDevice.shared.orientation = .portrait`，横屏状态会泄漏到后续用例，导致坐标错位甚至误触系统手势。
- iOS 26 模拟器上 `-AppleInterfaceStyle Dark` 启动参数不生效，深色检查用 `xcrun simctl ui <udid> appearance dark`。
- 横屏与 iPad 的 XCTest 截图会旋转、裁切；需要准确画面时让测试停留在目标页面，再用 `xcrun simctl io <udid> screenshot` 截取。
- 模拟器钥匙串里残留的本地应用锁会让非 mock 启动停在解锁页。
- 手动 `simctl launch` / `simctl io screenshot` 前先 `xcrun simctl bootstatus <udid> -b`：测试结束后模拟器可能已关机，直接执行会报 Shutdown 或卡住。

## TestFlight 发布

- `just testflight`：归档、上传，然后自动运行 `scripts/testflight-distribute.py`：等待苹果处理完成，确保外部测试组「RabbitControl 外部测试」与测试员存在，把新构建加入组内、以最近提交信息填写测试说明、提交 Beta 审核。首次外部测试需苹果审核（通常数小时到一天），之后同组新版本一般几分钟内自动通过。
- 凭证在 `~/.appstoreconnect/testflight-automation.env`（Admin 角色团队密钥 `78VKHD4WUZ`，私钥在同目录 `private_keys/`，只能下载一次，不要删除）；测试员邮箱在 `~/.appstoreconnect/testflight-testers.txt`，两者都不入库。新增测试员直接追加到该文件。
- Beta 审核联系信息（联系人、电话、邮箱）已填在 App Store Connect；缺失时提交审核会报 `Missing required information`。

## 界面约定

- 「我的」及其子页面共用 `Views/SettingsComponents.swift`（图标磁贴、设置行、状态胶囊、页头、品牌背景）与 `ProfileRoute`；新增设置入口时在 `ProfileRoute` 中补齐标题、图标、色调与无障碍标识。
- 远控会话页：顶部工具条 `Views/SessionToolbar.swift`（退出 / 键盘 / 触控与鼠标 / 画质菜单 / 连接质量 / 控制中心），控制中心根页 `SessionControlHub`（状态卡、快捷开关、远程工具、分类入口）与二级页 `Views/SessionControlPages.swift`；新增会话功能时在 `SessionControlRoute` 补齐路由与 `hub.route.*` 无障碍标识。悬浮控件统一使用 `Views/SessionChrome.swift` 的深色底板与按压样式，组合键与功能键定义在 `Core/RemoteKeys.swift`。
- 控制中心呈现形态由 `RCLayout.sessionControlPresentation` 决定：iPhone 竖屏底部面板、iPhone 横屏右侧抽屉、iPad 并排检查器（均复用 `SessionInspectorPanel` / `SessionControlHub`）。
- 会话触控状态机在 `Views/TouchInputView.swift`（`TouchInputUIView`，纯函数式 `handleTouches*` 可直接单测）：四指轻点保留给工具条显隐（`onToggleControls`，分屏布局下由 `MetalVideoView` 识别），三指拖拽在滑动或停留约 0.09 秒后才按下左键；外接键盘经 `hardwareKeyDown/Up` 按物理键位直通 Set-1 扫描码、本机连发，⌃⌥⌘C 留给本机。新增舞台手势时不要占用四指。
- 会话画面上的悬浮控件不要对含原生菜单（`Menu`）的整组视图施加 `.opacity`：叠在画面 UIKit 触控层上时整组都点不中，轻点会穿透成远端点击。透明度只作用于颜色（前景、底板用 `sessionChrome(opacity:)`），逐个按钮施加 `.opacity` 也会在淡出动画期间丢失轻点（`testFadedToolbarStillRespondsToTaps` 有回归）。
- 新增会话交互偏好：在 `InteractionPrefs` 持久化（`rc.` 前缀键），同时在「我的 › 设置」与控制中心二级页提供入口，并在 UI 测试启动参数中固定其取值。

## UI 测试补充

- 会话相关用例用启动参数固定交互偏好（`-rc.touchMode directTouch -rc.portraitLayout fullscreen -rc.toolbarAutoFade NO` 等），否则上一用例持久化的触控模式会切换到分屏布局。
- 长按工具条按钮弹出原生菜单后，等待约 2 秒再点选菜单项，菜单出现动画期间的点击会被系统忽略并误触下层按钮。
- 控制中心是惰性列表，屏幕外的分类行不在无障碍树中，点击前先 `swipeUp(velocity: .slow)` 滚动到可点击。
- mock 会话舞台挂载了真实触控层（未连接时不发送输入），舞台手势可直接验证，如 `app.windows.firstMatch.tap(withNumberOfTaps: 1, numberOfTouches: 4)`。
- 控制中心二级页的返回按钮要按 `identifier == 'BackButton' AND label == '控制中心'` 匹配，只按 identifier 会命中面板下层设备详情页的返回按钮。
