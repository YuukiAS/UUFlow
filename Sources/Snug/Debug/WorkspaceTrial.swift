import AppKit
import SwiftUI
import SnugCore

/// 只在本进程的隐藏窗口内按下实际侧栏按钮。窗口搬移与恢复由 DeskSet 测试另验。
@MainActor
enum WorkspaceTrial {
    static func check() -> Bool {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.finishLaunching()
        let doc = WindowInfo(key: WindowKey(pid: 1, id: 1), app: "文稿", bundleID: "test.doc", title: "草稿")
        let note = WindowInfo(key: WindowKey(pid: 1, id: 2), app: "文稿", bundleID: "test.doc", title: "草稿")
        let shell = WindowInfo(key: WindowKey(pid: 2, id: 3), app: "终端", bundleID: "test.term", title: "日志")
        let task = WindowInfo(key: WindowKey(pid: 2, id: 4), app: "终端", bundleID: "test.term", title: "构建")
        let web = WindowInfo(key: WindowKey(pid: 3, id: 5), app: "浏览器", bundleID: "test.web", title: "搜索")
        for pair in [[doc, note], [shell, task], [shell, web]] {
            guard exercise(pair) else { return false }
        }
        guard !unavailable([]), !unavailable([WorkspaceText.cancel, WorkspaceText.retry, WorkspaceText.retryOpen]) else {
            print("invalid negative control")
            return false
        }
        let results = ["sibling", "pull", "open", "other-missing", "target-missing"].map { picker($0) }
        return results.allSatisfy { $0 } && header()
    }

    private static func header() -> Bool {
        let state = AppState()
        let id = RenderSamples.tabletID
        state.config.screens = [ScreenConfig(id: id, orientation: .landscape, device: RenderSamples.ipad,
                                             name: "iPad", serials: [1])]
        var desk = Desk.State()
        desk.screen = .ready(101)
        desk.placed = Desk.Placed(window: RenderSamples.windows[0], zoom: 0)
        state.desks.desks[id] = desk
        state.accessibilityTrusted = true
        state.streamedDisplay = 101
        let host = NSHostingView(rootView: WorkspaceHeader(screen: id, state: state, intents: RenderStub()))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 48),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        guard let button = buttons(in: host).first(where: {
            $0.value(forKey: "accessibilityLabel") as? String == WindowActionText.menu
        }), button.responds(to: NSSelectorFromString("accessibilityFrame")),
              let frame = button.value(forKey: "accessibilityFrame") as? NSValue else { return false }
        let gap = window.frame.maxX - frame.rectValue.maxX
        print("tablet trailing gap", gap)
        return frame.rectValue.width > 0 && gap >= DeviceKind.tablet.topTrailingClear
    }

    private static func unavailable(_ labels: Set<String>) -> Bool {
        labels.isSuperset(of: [WorkspaceText.cancel, WorkspaceText.retry])
            && labels.isDisjoint(with: [WorkspaceText.returnWindow, WorkspaceText.retryOpen])
    }

    private static func picker(_ kind: String) -> Bool {
        let state = AppState()
        let intents = RenderStub()
        let pages = TouchPages()
        let id = RenderSamples.landscapeID
        let first = RenderSamples.windows[0], sibling = RenderSamples.windows[4]
        guard let bundle = first.bundleID else { return false }
        let app = AppInfo(bundleID: bundle, name: first.app, path: nil)
        let task = RunningApp(pid: first.key.pid, app: app, windows: [first, sibling])
        let missing = RunningApp(pid: 90, app: AppInfo(bundleID: "test.unavailable", name: "其他", path: nil), windows: [])
        let catalog = AppCatalog(sample: kind == "open" ? [] : [task],
                                 installed: [InstalledApp(app, english: first.app)],
                                 missing: kind == "other-missing" ? [missing] : kind == "target-missing" ? [task] : [])
        state.connection = .connected
        state.accessibilityTrusted = true
        state.streamedDisplay = 101
        var desk = Desk.State()
        desk.screen = .ready(101)
        desk.surface = 101
        if kind == "sibling" {
            desk.placed = Desk.Placed(window: first, zoom: 0)
            desk.recent = [first]
            desk.listVisible = false
        } else {
            desk.notice = .openFailed(app: first.app)
            desk.retryApp = app
            pages.open(.search)
            pages.query = first.app
        }
        state.desks.desks[id] = desk
        var calls = [AppList.Action]()
        intents.onPull = { calls.append(.pull($0)) }
        intents.onOpen = { calls.append(.open($0)) }
        let host = NSHostingView(rootView: TouchHomeView(screen: id, state: state, catalog: catalog,
                                                         pages: pages, intents: intents))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 844, height: 390),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        if kind == "sibling" {
            state.requestedApp = WindowAction(screen: id, stage: .menu, window: first, app: task)
            state.desks.desks[id]?.listVisible = true
        }
        let label = kind == "sibling" ? sibling.displayTitle : kind == "open" ? WorkspaceText.retryOpen : WorkspaceText.returnWindow
        let expected: AppList.Action = kind == "open" ? .open(app) : .pull(kind == "sibling" ? sibling : first)
        let passed = kind == "target-missing"
            ? calls.isEmpty && unavailable(Set(buttons(in: host).compactMap { $0.value(forKey: "accessibilityLabel") as? String }))
            : press(label, in: host) && calls == [expected]
        print("picker", kind, passed, calls.count)
        return passed
    }

    private static func buttons(in host: NSView) -> [NSObject] {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        // SwiftUI 的无障碍节点提供 AppKit 方法，但不一定声明整个协议。
        var controls: [NSObject] = []
        func visit(_ item: NSObject) {
            if item.responds(to: NSSelectorFromString("accessibilityRole")),
               item.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue,
               item.responds(to: NSSelectorFromString("accessibilityLabel")) {
                controls.append(item)
            }
            guard item.responds(to: NSSelectorFromString("accessibilityChildren")),
                  let children = item.value(forKey: "accessibilityChildren") as? [NSObject] else { return }
            for child in children { visit(child) }
        }
        visit(host)
        return controls
    }

    private static func press(_ label: String, in host: NSView) -> Bool {
        let controls = buttons(in: host)
        let matches = controls.filter { $0.value(forKey: "accessibilityLabel") as? String == label }
        guard matches.count == 1, let target = matches.first,
              (target as AnyObject).accessibilityPerformPress?() == true else {
            print("missing button", label, controls.compactMap { $0.value(forKey: "accessibilityLabel") })
            return false
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        return true
    }

    private static func exercise(_ pair: [WindowInfo]) -> Bool {
        let state = AppState()
        let intents = RenderStub()
        var desk = Desk.State()
        desk.placed = Desk.Placed(window: pair[0], zoom: 0)
        desk.recent = pair
        desk.listVisible = false
        state.desks.desks[.phone] = desk
        var selected: [WindowKey] = []
        var openings = 0
        intents.onPull = { window in
            selected.append(window.key)
            state.desks.desks[.phone]?.placed = Desk.Placed(window: window, zoom: 0)
        }
        intents.onList = { openings += 1 }
        intents.onFold = { state.desks.desks[.phone]?.folded = $0 }
        let host = NSHostingView(rootView: WorkspaceNavigation(screen: .phone, state: state, intents: intents, side: true))
        let size = CGSize(width: 667, height: 320)
        let width = ScreenFit.railWidth(screen: size, folded: false, tablet: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for step in 1...18 {
            let index = step % 2
            let target = pair[index]
            let suffix = pair[0].displayTitle == pair[1].displayTitle ? " \(index + 1)" : ""
            guard press(target.displayTitle + suffix + " " + target.app, in: host), selected.count == step,
                  selected.last == target.key, openings == 0 else {
                print("switch failed", step, selected.count, openings)
                return false
            }
        }
        guard press(WorkspaceText.collapse, in: host), state.panel(.phone).folded else { return false }
        window.setContentSize(CGSize(width: ScreenFit.railWidth(screen: size, folded: true, tablet: false), height: size.height))
        guard press(WorkspaceText.chooseWindow, in: host), openings == 1,
              press(WorkspaceText.expand, in: host), !state.panel(.phone).folded, selected.count == 18 else { return false }
        print("rail", pair.map(\.app), "switches", selected.count, "explicit picker", openings)
        return true
    }
}
