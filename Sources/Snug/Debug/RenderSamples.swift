// --render-* 用的样例状态。窗口标题和设备名都是通用的，不带任何个人信息
import SwiftUI
import SnugCore

@MainActor
struct RenderSample {
    let name: String
    var dark = false
    /// nil：按内容自适应
    var size: CGSize?
    /// 挂进窗口再画（有 List 的界面要，见 Renderer.snapshot）
    var inWindow = false
    var targetProbe: (pages: TouchPages, expected: Bool)?
    let view: () -> AnyView
}

@MainActor
enum RenderSamples {
    private static let stub = RenderStub()

    static func samples(for target: RenderTarget) -> [RenderSample] {
        switch target {
        case .settings: settings
        case .welcome: welcome
        case .about: about
        case .legacy: [RenderSample(name: "legacy") { AnyView(LegacyNoticeView(quitLegacy: {}, keepBoth: {})) }]
        case .menu: menu
        case .screens: screens
        case .library: library
        case .controller: controller
        }
    }

    // MARK: 样例的屏幕列表

    static let ipad = DeviceChoice(model: "Apple iPad（第 10 代）", screen: DeviceScreen(width: 1640, height: 2360, points: 820), kind: .tablet)
    static let air = DeviceChoice(model: "Apple MacBook Air 13 英寸（M4）", screen: DeviceScreen(width: 956, height: 1470, notch: 33), kind: .computer)
    static let tabletID = ScreenID("ipad")
    static let computerID = ScreenID("air")
    static let landscapeID = ScreenID("phone-landscape")
    static let tabletPortraitID = ScreenID("ipad-portrait")

    /// 每种屏各一块：原型上的手机竖屏（开）、iPad 横屏（开）、MacBook Air（关），再加横屏手机、竖屏 iPad 给屏上的面板用
    private static let allScreens = [
        ScreenConfig.legacyPhone(.standard, enabled: true),
        ScreenConfig(id: tabletID, orientation: .landscape, device: ipad, name: "UUFlow iPad", serials: [1]),
        ScreenConfig(id: computerID, orientation: .landscape, device: air, enabled: false, name: "UUFlow MacBook Air", serials: [2]),
        ScreenConfig(id: landscapeID, orientation: .landscape, device: .standard, enabled: false, name: "UUFlow iPhone 17 Pro Max 横屏", serials: [3]),
        ScreenConfig(id: tabletPortraitID, orientation: .portrait, device: ipad, enabled: false, name: "UUFlow iPad 竖屏", serials: [4]),
    ]

    /// 设置窗口用前三块（同原型）；trouble 那张用满 4 块，看「添加屏幕…」变灰
    private static func sampleConfig(count: Int = 3) -> AppConfig {
        var c = AppConfig()
        c.screens = Array(allScreens.prefix(min(count, ScreenConfig.limit)))
        return c
    }

    private static func sampleState() -> AppState {
        let s = AppState()
        s.accessibilityTrusted = true
        s.launchAtLogin = true
        s.devices = devices
        s.config = sampleConfig()
        return s
    }

    /// 手机控制端已绑定手机屏，远程中只建这一块；手机正在看它
    private static func connected(_ s: AppState) {
        s.connection = .connected
        s.remoteName = Remotes.all.first?.identity.displayName
        s.controllers = ["iPhone 17 Pro Max"]
        s.config.controllerBindings = [ControllerBinding(name: "iPhone 17 Pro Max", screen: .phone, keyboardMode: .off)]
        var desk = Desk.State()
        desk.screen = .ready(DisplayID(20))
        s.desks.desks[.phone] = desk
        s.streamedDisplay = 20
        s.keyboard.observe(active: true, names: s.controllers, bindings: s.config.controllerBindings)
    }

    // MARK: 设置

    private static func keyboardTrial(_ name: String, dark: Bool = false, linked: Bool = true,
                                      events: [TrialConnection.Event] = [], service: KeyboardService = .applied) -> RenderSample {
        RenderSample(name: "trial-" + name, dark: dark, size: CGSize(width: 540, height: 420)) {
            let state = AppState(simulatesKeyboard: true), demo = TrialConnection()
            demo.send(.connect, to: state)
            for event in events { demo.send(event, to: state) }
            state.keyboardLink = linked ? .automatic : .manual
            state.helperClosed = !demo.connected && !demo.held
            state.keyboardService = service
            state.policy.observe(link: state.keyboardLink, service: service,
                                 permission: linked ? .stop(since: 1) : .enable(from: "off", since: 0))
            return AnyView(KeyboardTrialView(state: state, intents: stub, demo: demo) { _ in })
        }
    }

    private static var settings: [RenderSample] {
        [
            keyboardTrial("start", linked: false, service: .disconnected),
            keyboardTrial("partial", dark: true, events: [.chord, .display]),
            keyboardTrial("mac", events: [.change]),
            keyboardTrial("wait", events: [.chord, .end], service: .releasing),
            keyboardTrial("late", dark: true, events: [.chord, .end], service: .releaseUnknown),
            keyboardTrial("released", events: [.chord, .end, .chord]),
            keyboardTrial("reconnected", dark: true, events: [.chord, .end, .chord, .connect]),
            keyboardTrial("stopped", linked: false, events: [.chord], service: .releaseUnknown),
            RenderSample(name: "settings-keyboard-editor") {
                let s = sampleState()
                connected(s)
                return AnyView(RuleEditor(rule: s.config.controllerBindings[0], state: s, intents: stub))
            },
            RenderSample(name: "settings-keyboard-large", dark: true) {
                let s = sampleState()
                connected(s)
                s.keyboardLink = .automatic
                s.policyFailed = true
                s.keyboardService = .unavailable
                s.policy.observe(link: s.keyboardLink, service: s.keyboardService, permission: s.keyboardLink == .manual ? .enable(from: "off", since: 0) : .stop(since: 1))
                return AnyView(ScreensPage(state: s, intents: stub, navigation: stub).environment(\.dynamicTypeSize, .accessibility2))
            },
            page("settings-keyboard-enroll") { $0.keyboardLink = .manual; $0.keyboardService = .disconnected },
            page("settings-keyboard-disabled", dark: true) { s in
                s.keyboardLink = .manual
                s.helperClosed = true
                s.keyboardService = .disconnected
            },
            page("settings-keyboard-idle") { s in
                s.keyboardLink = .automatic
                s.helperClosed = true
                s.keyboardService = .applied
            },
            page("settings-keyboard-release", dark: true) { s in
                s.keyboardLink = .automatic
                s.keyboardService = .releaseUnknown
            },
            page("settings-keyboard-releasing") { s in
                connected(s)
                s.keyboardLink = .automatic
                s.keyboardService = .releasing
            },
            page("settings-keyboard-stopping") { s in
                connected(s)
                s.keyboardLink = .manual
                s.keyboardService = .releaseUnknown
            },
            page("settings-keyboard-paused", dark: true) { s in
                connected(s)
                s.keyboard.suspend()
                s.keyboardLink = .automatic
                s.keyboardService = .releasing
            },
            page("settings-touch-desktop") { s in
                connected(s)
                s.desks.desks[.phone]?.desktop = true
            },
            page("settings-keyboard-legacy") { $0.keyboardLink = .legacy },
            page("settings-keyboard-wait", dark: true) { s in
                s.policy.observe(link: .manual, service: .disconnected, permission: .enable(from: "off", since: 0))
                _ = s.policy.begin(.enable(from: "off", since: 0))
                s.keyboardLink = .automatic
                s.keyboardService = .releasing
            },
            page("settings-keyboard-held") { s in
                connected(s)
                s.controllers = []
                s.streamedDisplay = 31
                s.desks = DeskSet.State()
                s.config.controllerBindings = [
                    ControllerBinding(name: "青岚笔记本", screen: computerID, keyboardMode: .windows),
                    ControllerBinding(name: "MacBook 南岸", screen: computerID, mainDuringSession: true, keyboardMode: .mac),
                    ControllerBinding(name: "岩台工作站", screen: nil, keyboardMode: .windows),
                    ControllerBinding(name: "晴空平板", screen: tabletID, keyboardMode: .off)
                ]
                s.keyboard.observe(active: true, names: ["青岚笔记本"], platform: .windows, bindings: [])
                s.keyboard.observe(active: true, names: [], bindings: [])
                s.keyboardLink = .manual
                s.keyboardService = .disconnected
            },
            page("settings-keyboard-platform") { s in
                connected(s)
                s.controllers = ["青岚笔记本"]
                s.config.controllerBindings = []
                s.desks = DeskSet.State()
                s.streamedDisplay = 31
                s.keyboard.observe(active: true, names: s.controllers, platform: .windows, bindings: [])
                s.keyboard.observe(active: true, names: s.controllers, bindings: [])
                s.keyboardService = .applied
                s.keyboardLink = .automatic
            },
            page("settings-keyboard-off", dark: true) { s in
                connected(s)
                s.keyboardLink = .automatic
                s.keyboard.select(.off)
                s.keyboardService = .applied
            },
            page("settings-keyboard-failure") { s in
                connected(s)
                s.controllers = ["MacBook 南岸 2026 远程设备长名称测试 Alpha Beta Gamma"]
                s.desks = DeskSet.State()
                s.streamedDisplay = 31
                s.config.bindController(s.controllers[0], to: computerID)
                s.keyboard.observe(active: true, names: s.controllers, platform: .mac, bindings: [])
                s.keyboardLink = .automatic
                s.policyFailed = true
                s.keyboardService = .unavailable
            },
            page("settings-keyboard-unknown", dark: true) { s in
                connected(s)
                s.desks = DeskSet.State()
                s.streamedDisplay = 31
                s.config.controllerBindings = []
                s.keyboard.observe(active: true, names: s.controllers, bindings: [])
            },
            page("settings-keyboard-permission") { s in
                connected(s)
                s.accessibilityTrusted = false
                s.desks = DeskSet.State()
                s.streamedDisplay = nil
                s.controllers = []
                s.keyboard.observe(active: true, names: [], bindings: s.config.controllerBindings)
            },
            page("settings-keyboard-gestures") { s in
                connected(s)
                s.gesturesFailed = true
            },
            page("settings-screens-idle") { _ in },
            page("settings-screens-remote") { s in connected(s) },
            page("settings-screens-remote-dark", dark: true) { s in
                connected(s)
                s.desks.desks[.phone]?.placed = Desk.Placed(window: windows[0], zoom: 2)
            },
            page("settings-screens-legacy") { s in s.config = AppConfig() },
            page("settings-screens-trouble") { s in
                s.config = sampleConfig(count: ScreenConfig.limit)
                s.accessibilityTrusted = false
                s.legacyAppRunning = true
                s.configSaveFailed = true
                s.loginItemIssue = .needsApproval
                s.config.screenshot = true
            },
            page("settings-touch", tab: .touch) { _ in },
            page("settings-touch-dark", dark: true, tab: .touch) { s in s.config.screenshot = true },
            page("settings-general", tab: .general) { _ in },
            page("settings-general-dark", dark: true, tab: .general) { s in s.screenRecordingTrusted = true },
            RenderSample(name: "settings-add-screen") {
                AnyView(AddScreenSheet(state: sampleState(), intents: stub, close: {}))
            },
            RenderSample(name: "settings-add-screen-dark", dark: true) {
                AnyView(AddScreenSheet(state: sampleState(), intents: stub, close: {}))
            },
            RenderSample(name: "settings-screen-detail") {
                AnyView(ScreenDetailSheet(id: tabletID, state: sampleState(), intents: stub, close: {}))
            },
            RenderSample(name: "settings-screen-detail-dark", dark: true) {
                AnyView(ScreenDetailSheet(id: .phone, state: sampleState(), intents: stub, close: {}))
            },
        ]
    }

    private static func page(_ name: String, dark: Bool = false, tab: SettingsWindowController.Tab = .screens,
                             _ configure: @escaping @MainActor (AppState) -> Void) -> RenderSample {
        RenderSample(name: name, dark: dark) {
            let s = sampleState()
            configure(s)
            s.policy.observe(link: s.keyboardLink, service: s.keyboardService, permission: s.keyboardLink == .manual ? .enable(from: "off", since: 0) : .stop(since: 1))
            return switch tab {
            case .screens: AnyView(ScreensPage(state: s, intents: stub, navigation: stub))
            case .touch: AnyView(TouchPage(state: s, intents: stub))
            case .general: AnyView(GeneralPage(state: s, intents: stub, navigation: stub))
            }
        }
    }

    // MARK: 菜单栏

    private static var menu: [RenderSample] {
        [
            menuSample("menu-status-remote") { connected($0) },
            menuSample("menu-status-remote-dark", dark: true) { connected($0) },
            menuSample("menu-status-idle") { _ in },
            menuSample("menu-status-reconnecting") { s in
                connected(s)
                s.controllers = []
                s.keyboard.observe(active: true, names: [], bindings: s.config.controllerBindings)
                s.connection = .reconnecting
                s.streamedDisplay = nil
                s.remoteName = Remotes.all.first?.identity.displayName
            },
            menuSample("menu-received") { s in
                s.connection = .connected
                s.remoteName = Remotes.all.first?.identity.displayName
                s.controllers = [KeyboardTrial.device]
                s.keyboardLink = .automatic
                s.keyboardService = .applied
                s.keyboard.observe(active: true, names: s.controllers, platform: .windows, bindings: [])
                s.controllerFeedback = ControllerReceiver.Copy.trial + " 2　" + ControllerReceiver.Copy.input + "　ABC"
            },
            menuSample("menu-unconfirmed", dark: true) { s in
                s.connection = .connected
                s.remoteName = Remotes.all.first?.identity.displayName
                s.controllers = [KeyboardTrial.device]
                s.keyboardLink = .automatic
                s.keyboardService = .applied
                s.keyboard.observe(active: true, names: s.controllers, platform: .mac, bindings: [])
                s.controllerFeedback = ControllerReceiver.Copy.trial + " 1　" + ControllerReceiver.Copy.pending
            },
            menuSample("menu-status-trouble") { s in s.accessibilityTrusted = false },
        ]
    }

    private static func menuSample(_ name: String, dark: Bool = false, configure: @escaping @MainActor (AppState) -> Void) -> RenderSample {
        RenderSample(name: name, dark: dark) {
            let s = sampleState()
            configure(s)
            return AnyView(MenuStatusView(state: s).padding(.vertical, 6))
        }
    }

    // MARK: 关于

    private static var about: [RenderSample] {
        [
            RenderSample(name: "about") { AnyView(AboutView()) },
            RenderSample(name: "about-dark", dark: true) { AnyView(AboutView()) },
        ]
    }

    // MARK: 欢迎页

    private static var welcome: [RenderSample] {
        [false, true].map { granted in
            RenderSample(name: granted ? "welcome-granted" : "welcome") {
                let s = AppState()
                s.accessibilityTrusted = granted
                return AnyView(WelcomeView(state: s, onDone: {}))
            }
        }
    }

    // MARK: 屏上的面板

    static let windows = [
        WindowInfo(key: WindowKey(pid: 1, id: 1), app: "Ghostty", bundleID: "com.mitchellh.ghostty", title: "~/projects/snug — zsh"),
        WindowInfo(key: WindowKey(pid: 2, id: 2), app: "Safari", bundleID: "com.apple.Safari", title: "Swift 文档 — Concurrency"),
        WindowInfo(key: WindowKey(pid: 3, id: 3), app: "备忘录", bundleID: "com.apple.Notes", title: "周末计划", minimized: true),
        WindowInfo(key: WindowKey(pid: 5, id: 5), app: "终端", bundleID: "com.apple.Terminal", title: "ssh build-server"),
        WindowInfo(key: WindowKey(pid: 1, id: 7), app: "Ghostty", bundleID: "com.mitchellh.ghostty", title: "~ — htop"),
    ]

    private static func app(_ bundleID: String, _ name: String) -> AppInfo { AppInfo(bundleID: bundleID, name: name, path: nil) }

    private static let installed: [InstalledApp] = [
        (app("com.apple.AppStore", "App Store"), "App Store"), (app("com.apple.calculator", "计算器"), "Calculator"),
        (app("com.apple.iCal", "日历"), "Calendar"), (app("com.apple.finder", "访达"), "Finder"),
        (app("com.mitchellh.ghostty", "Ghostty"), "Ghostty"), (app("com.apple.mail", "邮件"), "Mail"),
        (app("com.apple.Maps", "地图"), "Maps"), (app("com.apple.Music", "音乐"), "Music"),
        (app("com.apple.Notes", "备忘录"), "Notes"), (app("com.apple.Photos", "照片"), "Photos"),
        (app("com.apple.Preview", "预览"), "Preview"), (app("com.apple.reminders", "提醒事项"), "Reminders"),
        (app("com.apple.Safari", "Safari"), "Safari"), (app("com.apple.systempreferences", "系统设置"), "System Settings"),
        (app("com.apple.Terminal", "终端"), "Terminal"), (app("com.apple.TextEdit", "文本编辑"), "TextEdit"),
    ].map { InstalledApp($0.0, english: $0.1) }

    private static let running = [
        RunningApp(pid: 1, app: app("com.mitchellh.ghostty", "Ghostty"), windows: [windows[0], windows[4]]),
        RunningApp(pid: 2, app: app("com.apple.Safari", "Safari"), windows: [windows[1]]),
        RunningApp(pid: 3, app: app("com.apple.Notes", "备忘录"), windows: [windows[2]]),
        RunningApp(pid: 4, app: app("com.apple.finder", "访达"), windows: []),
        RunningApp(pid: 5, app: app("com.apple.Terminal", "终端"), windows: [windows[3]]),
    ]

    /// 样例机型库：几个品牌各几台（真的机型库在 Assets/device-models.json）
    private static let devices: DeviceCatalog = {
        let json = """
        {"phone": [
          {"name": "Apple", "models": [
            {"name": "iPhone 17 Pro Max", "year": 2025, "screen": [1320, 2868], "points": 440},
            {"name": "iPhone 17 Pro", "year": 2025, "screen": [1206, 2622], "points": 402},
            {"name": "iPhone 17", "year": 2025, "screen": [1206, 2622], "points": 402},
            {"name": "iPhone Air", "year": 2025, "screen": [1260, 2736], "points": 420}
          ]},
          {"name": "华为", "aliases": ["HUAWEI"], "models": [
            {"name": "Mate 70 Pro", "year": 2024, "screen": [1260, 2832]},
            {"name": "Pura 80 Ultra", "year": 2025, "screen": [1276, 2848]}
          ]},
          {"name": "小米", "aliases": ["Xiaomi"], "models": [
            {"name": "17 Pro Max", "year": 2025, "screen": [1200, 2608]},
            {"name": "15 Ultra", "year": 2025, "screen": [1440, 3200]}
          ]}
        ],
        "tablet": [
          {"name": "Apple", "models": [
            {"name": "iPad（第 10 代）", "year": 2022, "screen": [1640, 2360], "points": 820},
            {"name": "iPad Pro 11 英寸（M5）", "year": 2025, "screen": [1668, 2420], "points": 834}
          ]},
          {"name": "华为", "models": [{"name": "MatePad Pro 13.2 英寸", "year": 2025, "screen": [1920, 2880]}]}
        ],
        "computer": [
          {"name": "Apple", "models": [{"name": "MacBook Air 13 英寸（M4）", "year": 2025, "screen": [956, 1470], "notch": 33}]},
          {"name": "通用", "models": [{"name": "1920 × 1080", "year": 0, "screen": [1080, 1920]}]}
        ]}
        """
        return (try? DeviceCatalog(json: Data(json.utf8))) ?? .empty
    }()

    /// 每种屏：竖屏手机全套状态，横屏手机、平板横竖挑几种
    private static var screens: [RenderSample] {
        let placed = Desk.Placed(window: windows[0], zoom: 2)
        let portrait = [
            panel("phone-list") { _, _ in },
            panel("phone-placed") { s, _ in s.desks.desks[.phone]?.placed = placed },
            panel("phone-placed-dark", dark: true) { s, _ in s.desks.desks[.phone]?.placed = placed },
            panel("phone-opening") { s, _ in s.desks.desks[.phone]?.work = .opening(running[2].app) },
            panel("phone-placing") { s, _ in s.desks.desks[.phone]?.work = .placing(windows[1]) },
            panel("phone-quitting") { s, _ in s.desks.quitting = [2] },
            panel("phone-confirm-dismiss", confirming: .dismissScreen) { s, _ in s.desks.desks[.phone]?.placed = placed },
            panel("phone-main") { s, _ in s.config.mainScreen = .phone },
            panel("phone-confirm-cancel-main", confirming: .cancelMain) { s, _ in s.config.mainScreen = .phone },
            panel("phone-dismissing-dark", dark: true) { s, _ in s.desks.desks[.phone]?.work = .dismissing },
            panel("phone-closing-dark", dark: true) { s, _ in
                s.desks.desks[.phone]?.placed = placed
                s.desks.closing = [windows[4].key]
            },
            panel("phone-notice") { s, _ in
                s.desks.desks[.phone]?.placed = placed
                s.desks.desks[.phone]?.notice = .windowUnresponsive(app: windows[1].app)
            },
            panel("phone-quit-stalled-dark", dark: true) { s, _ in s.desks.desks[.phone]?.notice = .quitStalled(app: "文本编辑", pid: 9) },
            panel("phone-all", tab: .all) { _, _ in },
            panel("phone-all-dark", dark: true, tab: .all) { s, _ in s.desks.desks[.phone]?.placed = placed },
            panel("phone-search") { _, pages in pages.open(.search) },
            panel("phone-search-results") { _, pages in
                pages.open(.search)
                pages.query = "s"
            },
            panel("phone-search-none-dark", dark: true) { _, pages in
                pages.open(.search)
                pages.query = "xyz"
            },
            panel("phone-model") { _, pages in pages.open(.model) },
            panel("phone-model-custom-dark", dark: true) { s, pages in
                s.config.screens[0].device = DeviceChoice(model: nil, screen: DeviceScreen(width: 1080, height: 2400))
                pages.open(.model)
            },
            panel("phone-model-search") { _, pages in
                pages.open(.model)
                pages.query = "17 pro"
            },
            panel("phone-model-none-dark", dark: true) { _, pages in
                pages.open(.model)
                pages.query = "nokia"
            },
            panel("phone-reshaping") { s, _ in
                s.config.screens[0].device = DeviceChoice(devices.models[4])
                s.desks.desks[.phone]?.work = .reshaping
            },
            panel("phone-reshaped") { s, _ in s.desks.desks[.phone]?.notice = .reshaped },
            panel("phone-empty", running: []) { _, _ in },
            panel("phone-loading", running: [], loaded: false) { _, _ in },
        ]
        let others = [
            panel("phone-landscape", on: landscapeID) { _, _ in },
            panel("phone-landscape-placed-dark", on: landscapeID, dark: true) { s, _ in s.desks.desks[landscapeID]?.placed = placed },
            panel("phone-landscape-all", on: landscapeID, tab: .all) { _, _ in },
            panel("tablet-landscape", on: tabletID, tab: .all, selected: 3) { _, _ in },
            panel("tablet-landscape-placed", on: tabletID) { s, _ in s.desks.desks[tabletID]?.placed = placed },
            panel("tablet-landscape-dark", on: tabletID, dark: true) { _, _ in },
            panel("tablet-landscape-model", on: tabletID) { _, pages in pages.open(.model) },
            panel("tablet-portrait", on: tabletPortraitID) { s, _ in s.desks.desks[tabletPortraitID]?.placed = placed },
        ]
        return portrait + others + screenshot + workspaceSamples + windowActions
    }

    private static var windowActions: [RenderSample] {
        var samples = [RenderSample]()
        let app = AppInfo(bundleID: "com.googlecode.iterm2", name: "iTerm2", path: nil)
        let item = WindowInfo(key: WindowKey(pid: 10, id: 11), app: app.name, bundleID: app.bundleID, title: "Longleaf")
        let running = RunningApp(pid: 10, app: app, windows: [item])
        for (w, h) in [(667,320), (844,390), (915,412), (1180,820), (820,1180)] {
            let variants: [(String, WindowAction.Stage)] = [
                ("menu", .menu), ("close", .close), ("quit", .quit), ("pending", .unavailable), ("sizes", .sizes),
                ("ready", .menu), ("waiting", .waiting), ("unsaved", .waitingForSave), ("editing", .editing),
                ("other-edits", .waitingForSave), ("preview", .preview(.room, 0)), ("automatic", .sizes)
            ]
            for (label, stage) in variants {
                let size = CGSize(width: w, height: h)
                let id = w == 820 ? tabletPortraitID : w == 1180 ? tabletID : landscapeID
                let sample = RenderSample(name: "action-\(w)-\(label)", dark: w < 900, size: size) {
                    let state = sampleState()
                    state.config.screens = allScreens
                    state.config.screenshot = true
                    var desk = Desk.State()
                    desk.placed = Desk.Placed(window: item, zoom: 2)
                    desk.recent = [item, WindowInfo(key: WindowKey(pid: 10, id: 12), app: app.name,
                                                   bundleID: app.bundleID, title: "Mac mini"), windows[4]]
                    desk.screen = .ready(101)
                    state.accessibilityTrusted = true
                    state.streamedDisplay = 101
                    desk.listVisible = false
                    let fit = state.screen(id).map(ScreenPlan.fit(of:)) ?? .standard
                    let shown: WindowAction.Stage = label == "preview" ? .preview(.room, ProcessInfo.processInfo.systemUptime + 12) : stage
                    let action = WindowAction(screen: id, stage: shown, window: item, app: running, tabCount: 7,
                                              operation: label == "other-edits" ? .quit : .close,
                                              currentWidth: label == "automatic" ? fit.baseWidth + 40 : TouchSize.standard.width(in: fit),
                                              canEditHere: label == "unsaved")
                    let ready = label == "ready"
                    if !ready { state.desks = DeskSet.State(rendering: action) }
                    state.desks.desks[id] = desk
                    let catalog = AppCatalog(sample: [running], installed: installed, loaded: true)
                    let width = ScreenFit.railWidth(screen: size, folded: false, tablet: id != landscapeID)
                    return AnyView(ZStack {
                        HStack(spacing: 0) {
                            WorkspaceNavigation(screen: id, state: state, intents: stub, side: true, catalog: catalog)
                                .frame(width: width)
                            VStack(spacing: 0) {
                                WorkspaceHeader(screen: id, state: state, intents: stub).frame(height: 48)
                                Color(nsColor: .textBackgroundColor)
                            }
                        }
                        if !ready && stage != .waiting {
                            WindowActionView(action: action, state: state, intents: stub, hasHeader: true)
                                .frame(height: stage == .editing ? 48 : nil)
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                    }.frame(width: size.width, height: size.height))
                }
                samples.append(sample)
            }
        }
        return samples
    }

    private static var workspaceSamples: [RenderSample] {
        var cases = [RenderSample]()
        let fit = ScreenFit(device: DeviceScreen(width: 640, height: 1334, points: 320), kind: .phone, orientation: .landscape)
        for (name, width, confirm) in [("base", fit.baseWidth, false), ("wide", fit.widths.last ?? fit.baseWidth, true)] {
            let size = fit.size(width: width)
            cases.append(RenderSample(name: "mapped-667-" + name, dark: confirm, size: size) {
                let state = sampleState()
                state.config.screens = allScreens
                let catalog = AppCatalog(sample: running, installed: installed, loaded: false)
                return AnyView(TouchHomeView(screen: landscapeID, state: state, catalog: catalog, pages: TouchPages(),
                                             intents: stub, confirming: confirm ? .dismissScreen : nil)
                    .screenPanel(landscapeID, state: state).workspaceScale { fit }
                    .frame(width: size.width, height: size.height))
            })
        }
        for (width, height) in [(667,320), (844,390), (915,412), (1180,820), (820,1180)] {
            let id = width == 820 ? tabletPortraitID : min(width, height) > 600 ? tabletID : landscapeID
            let size = CGSize(width: width, height: height)
            for kind in ["recent", "partial", "failed", "retry", "empty"] {
                cases.append(RenderSample(name: "picker-\(width)-\(kind)", dark: kind == "failed" || width == 844, size: size) {
                    let state = sampleState()
                    state.config.screens = allScreens
                    state.connection = .connected
                    var desk = Desk.State()
                    state.streamedDisplay = 101
                    desk.screen = .ready(101)
                    desk.surface = 101
                    desk.recent = windows
                    desk.placed = Desk.Placed(window: windows[1], zoom: 2)
                    if kind == "failed" {
                        desk.notice = .openFailed(app: "Safari")
                        desk.retryApp = running[1].app
                    }
                    if kind == "retry", let target = installed.first?.app {
                        desk.notice = .openFailed(app: target.name)
                        desk.retryApp = target
                    }
                    state.desks.desks[id] = desk
                    let pages = TouchPages()
                    if kind != "recent" {
                        pages.open(.search)
                        pages.query = kind == "empty" ? "" : kind == "retry" ? desk.retryApp?.name ?? "" : "s"
                    }
                    let catalog = AppCatalog(sample: kind == "empty" || kind == "retry" ? [] : running, installed: kind == "empty" ? [] : installed,
                                             appStatus: kind == "partial" ? .partial : .ready)
                    return AnyView(TouchHomeView(screen: id, state: state, catalog: catalog, pages: pages, intents: stub)
                        .screenPanel(id, state: state).frame(width: size.width, height: size.height))
                })
            }
            for (pending, dark) in [(false, false), (true, false), (false, true), (true, true)] {
                let name = (pending ? "workspace-pending" : "workspace-preparing")
                    + (width == 667 ? "" : "-\(width)") + (dark ? "-dark" : "")
                let pages = TouchPages()
                cases.append(RenderSample(name: name, dark: dark, size: size, targetProbe: (pages, true)) {
                    let state = sampleState()
                    state.config.screens = allScreens
                    state.connection = .connected
                    state.streamedDisplay = 101
                    var desk = Desk.State()
                    desk.screen = .preparing
                    desk.surface = 101
                    desk.pendingPick = pending ? .window(windows[0]) : nil
                    state.desks.desks[id] = desk
                    let catalog = AppCatalog(sample: running, installed: installed, loaded: false)
                    return AnyView(TouchHomeView(screen: id, state: state, catalog: catalog, pages: pages,
                                                 intents: stub).screenPanel(id, state: state)
                        .frame(width: size.width, height: size.height))
                })
            }
        }
        for mismatch in [false, true] {
            let name = mismatch ? "workspace-wrong-screen" : "workspace-no-target"
            let pages = TouchPages()
            cases.append(RenderSample(name: name, size: CGSize(width: 667, height: 320), targetProbe: (pages, false)) {
                let state = sampleState()
                state.config.screens = allScreens
                state.connection = .connected
                state.streamedDisplay = mismatch ? 102 : 101
                var desk = Desk.State()
                desk.screen = .preparing
                desk.surface = 101
                state.desks.desks[landscapeID] = desk
                let catalog = AppCatalog(sample: mismatch ? running : [], installed: installed, loaded: false)
                return AnyView(TouchHomeView(screen: landscapeID, state: state, catalog: catalog, pages: pages,
                                             intents: stub).screenPanel(landscapeID, state: state)
                    .frame(width: 667, height: 320))
            })
        }
        for (w, h) in [(915,412), (844,390), (667,320), (1180,820), (820,1180)] {
            let size = CGSize(width: w, height: h)
            let id = w == 820 ? tabletPortraitID : min(w,h) > 600 ? tabletID : landscapeID
            for dark in [false,true] {
                let tag = "workspace-\(w)" + (dark ? "-dark" : "")
                cases.append(RenderSample(name: tag, dark: dark, size: size) {
                    let state = sampleState()
                    state.config.screens = allScreens
                    var desk = Desk.State()
                    desk.placed = Desk.Placed(window: windows[0], zoom: 2)
                    desk.recent = [windows[0], windows[1], windows[4]]
                    state.desks.desks[id] = desk
                    let catalog = AppCatalog(sample: running, installed: installed, loaded: w != 667)
                    return AnyView(TouchHomeView(screen: id, state: state, catalog: catalog, pages: TouchPages(),
                                                 intents: stub, selected: 1).screenPanel(id, state: state)
                        .frame(width: size.width, height: size.height))
                })
            }
            // 竖屏平板同样需要最近窗口和展开入口。
            for folded in [false,true] {
                let width = ScreenFit.railWidth(screen: size, folded: folded, tablet: id != landscapeID)
                cases.append(RenderSample(name: "rail-\(w)" + (folded ? "-compact" : ""),
                                          dark: folded || w == 844, size: CGSize(width: width, height: size.height)) {
                    let state = sampleState()
                    state.config.screens = allScreens
                    state.config.screenshot = true
                    var desk = Desk.State()
                    desk.placed = Desk.Placed(window: windows[0], zoom: 2)
                    desk.recent = [windows[0], windows[1], windows[4], windows[2]]
                    desk.folded = folded
                    state.desks.desks[id] = desk
                    state.accessibilityTrusted = true
                    let catalog = AppCatalog(sample: running, installed: installed, loaded: true)
                    return AnyView(WorkspaceNavigation(screen: id, state: state, intents: stub, side: true, catalog: catalog)
                        .frame(width: width, height: size.height))
                })
            }
        }
        return cases
    }

    // MARK: 截图

    private static var screenshot: [RenderSample] {
        let fit = ScreenFit.standard
        let base = fit.size(width: fit.baseWidth)
        let wide = fit.size(width: fit.widths[min(3, fit.widths.count - 1)])
        let crop = { (size: CGSize) in
            AnyView(CropView(image: sampleShot, pixelSize: sampleShotSize, onCancel: {}, onDone: { _ in })
                .frame(width: size.width, height: size.height))
        }
        return [
            RenderSample(name: "phone-screenshot-thumbnail") {
                AnyView(ScreenshotThumbnail(image: sampleShot, scale: 1) {}.padding(12))
            },
            RenderSample(name: "phone-screenshot-notice-dark", dark: true) {
                AnyView(ScreenshotNoticeView(notice: .needsPermission, scale: 1).padding(12))
            },
            RenderSample(name: "phone-screenshot-crop", size: base) { crop(base) },
            RenderSample(name: "phone-screenshot-crop-wide", size: wide) { crop(wide) },
        ]
    }

    private static let sampleShotSize = CGSize(width: 1080, height: 1794)

    /// 一张假的窗口截图：标题栏 + 几行字的灰条
    private static let sampleShot = NSImage(size: sampleShotSize, flipped: true) { rect in
        NSColor.white.setFill()
        rect.fill()
        NSColor(white: 0.92, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: rect.width, height: 112).fill()
        NSColor(white: 0.8, alpha: 1).setFill()
        for row in 0..<14 {
            let width = rect.width - 160 - CGFloat(row % 3) * 180
            NSBezierPath(roundedRect: NSRect(x: 80, y: 200 + CGFloat(row) * 110, width: width, height: 36), xRadius: 18, yRadius: 18).fill()
        }
        return true
    }

    private static func panel(_ name: String, on id: ScreenID = .phone, dark: Bool = false, tab: TouchHomeView.Tab = .running,
                              confirming: TouchHomeView.Confirm? = nil, selected: Int32? = nil, running list: [RunningApp] = running,
                              loaded: Bool = true, _ configure: @escaping @MainActor (AppState, TouchPages) -> Void) -> RenderSample {
        var config = allScreens.first { $0.id == id }!
        config.enabled = true
        let fit = ScreenPlan.fit(of: config)
        let size = fit.size(width: fit.baseWidth)
        return RenderSample(name: name, dark: dark, size: size) {
            let s = sampleState()
            // 只有这一块屏（建好、在看），型号页、换档跟着它走
            s.config.screens = [config]
            connected(s)
            let pages = TouchPages()
            configure(s, pages)
            let catalog = AppCatalog(sample: list, installed: installed, loaded: loaded)
            return AnyView(TouchHomeView(screen: id, state: s, catalog: catalog, pages: pages, intents: stub, tab: tab,
                                         confirming: confirming, selected: selected)
                .frame(width: size.width, height: size.height)
                .screenPanel(id, state: s))
        }
    }

    // MARK: 电脑屏的 App 资源库

    private static var library: [RenderSample] {
        // 普通桌面的资源库必须绑定已就绪的电脑屏，否则预览永远禁用且看不到还原入口。
        let samples = ["notice", "partial", "empty", "unread", "no-match", "title", "no-windows"]
        return (samples + ["running", "running-dark", "all", "all-dark"]).map { name in
            RenderSample(name: "library-" + name, dark: name.hasSuffix("-dark"),
                         size: CGSize(width: MacTokens.Size.LibraryWindow.width, height: MacTokens.Size.LibraryWindow.height),
                         inWindow: true) {
                let s = sampleState()
                s.config.screens[2].enabled = true
                s.connection = .connected
                s.streamedDisplay = 22
                var desk = Desk.State()
                desk.behavior = .computer
                desk.screen = .ready(22)
                desk.brought = [windows[4].key]
                if name == "notice" { desk.notice = .windowUnresponsive(app: "Safari") }
                s.desks.desks[computerID] = desk
                let model = LibraryModel()
                model.target = computerID
                if name.hasPrefix("all") || ["empty", "unread", "no-match"].contains(name) { model.source = .all }
                if name == "no-match" { model.query = "无匹配示例" }
                if name == "title" { model.query = "htop" }
                let main = CGMainDisplayID()
                let spots: [WindowKey: WindowSpot] = [windows[0].key: .shown(main), windows[1].key: .shown(main),
                                                      windows[3].key: .shown(main), windows[4].key: .shown(22)]
                let catalog = AppCatalog(sample: name == "no-windows" ? [running[3]] : running,
                                         installed: ["empty", "unread"].contains(name) ? [] : installed,
                                         spots: spots, appStatus: name == "unread" ? .partial : .ready,
                                         missing: name == "partial" ? [running[1]] : [])
                return AnyView(LibraryView(state: s, catalog: catalog, model: model, place: { _ in }, putBack: { _ in }, open: { _ in }))
            }
        }
    }
}
