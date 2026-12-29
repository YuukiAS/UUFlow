import AppKit
import SwiftUI
import SnugCore

/// 只在本进程的隐藏窗口内按下实际侧栏按钮。窗口搬移与恢复由 DeskSet 测试另验。
@MainActor
enum WorkspaceTrial {
    static func check() -> Bool {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.finishLaunching()
        guard LibraryView.otherDisplayLabel("") == "在其他屏幕",
              LibraryView.otherDisplayLabel(" \n　") == "在其他屏幕",
              LibraryView.otherDisplayLabel("书房") == "在「书房」" else {
            print("library: missing or incorrect display label")
            return false
        }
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
        let libraryResults = ["partial", "restore", "empty", "unread", "no-match", "no-windows",
                              "same-app", "partial-search", "partial-all", "initial", "initial-ready",
                              "reopen-idle", "reopen-window"].map(library)
        return results.allSatisfy { $0 } && libraryResults.allSatisfy { $0 } && header()
    }

    /// 电脑屏只模拟数据和操作回调。故意让另一个进程一直读不到窗口。
    private static func library(_ kind: String) -> Bool {
        let state = AppState()
        let id = RenderSamples.computerID
        state.config.screens = [ScreenConfig(id: id, orientation: .landscape, device: RenderSamples.air,
                                             name: "试用屏", serials: [1])]
        state.connection = .connected
        state.accessibilityTrusted = true
        state.streamedDisplay = 22
        var desk = Desk.State()
        desk.behavior = .computer
        desk.screen = .ready(22)
        let target = RenderSamples.windows[1]
        let app = AppInfo(bundleID: "com.apple.Safari", name: target.app, path: nil)
        let task = RunningApp(pid: target.key.pid, app: app, windows: kind == "no-windows" ? [] : [target])
        let other = RunningApp(pid: 90, app: kind == "same-app" ? app : AppInfo(bundleID: "test.partial", name: "其他", path: nil), windows: [])
        let partial = ["partial", "restore", "same-app", "partial-all", "partial-search"].contains(kind)
        if kind == "restore" { desk.brought = [target.key] }
        state.desks.desks[id] = desk
        let catalog = AppCatalog(sample: kind == "initial" || kind == "reopen-idle" ? [] : [task], installed: kind == "empty" || kind == "unread" ? [] : [InstalledApp(app, english: "Safari")],
                                 spots: kind == "restore" ? [target.key: .shown(22)] : [:],
                                 loaded: !kind.hasPrefix("initial"),
                                 appStatus: kind == "unread" ? .partial : .ready, missing: partial ? [other] : [])
        if kind.hasPrefix("reopen-") {
            catalog.wantLibrary(busy: false, spots: false)
            catalog.releaseLibrary()
            catalog.wantLibrary(busy: false, spots: false)
        }
        let model = LibraryModel()
        model.target = id
        model.source = partial && kind != "partial-all" || kind == "no-windows" ? .running : .all
        if kind == "no-match" || kind == "partial-search" { model.query = "unrelated" }
        var calls = [String]()
        let host = NSHostingView(rootView: LibraryView(state: state, catalog: catalog, model: model,
            place: { calls.append("place \($0.key)") }, putBack: { calls.append("restore \($0.key)") },
            open: { calls.append("open \($0.bundleID)") }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        let controls = buttons(in: host)
        let labels = controls.compactMap { $0.value(forKey: "accessibilityLabel") as? String }
        let safari = controls.first { ($0.value(forKey: "accessibilityLabel") as? String)?.contains("Safari") == true }
        let passed = switch kind {
        case "partial", "same-app": labels.contains(WorkspaceText.retry) && press("放到这块屏", in: host) && calls == ["place \(target.key)"]
        case "restore": labels.contains(WorkspaceText.retry) && press("还原", in: host) && calls == ["restore \(target.key)"]
        case "empty": press(WorkspaceText.refresh, in: host) && calls.isEmpty
        case "unread": press(WorkspaceText.retry, in: host) && !labels.contains(WorkspaceText.refresh)
        case "no-match", "partial-search": press("清除搜索", in: host) && model.query.isEmpty && calls.isEmpty
        case "partial-all": labels.contains(WorkspaceText.retry)
        case "initial", "initial-ready", "reopen-idle", "reopen-window":
            safari?.responds(to: NSSelectorFromString("isAccessibilityEnabled")) == true &&
                safari?.value(forKey: "accessibilityEnabled") as? Bool == (kind == "initial-ready")
        default: press("打开", in: host) && calls == ["open \(app.bundleID)"]
        }
        print("library", kind, passed, labels)
        return passed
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
            // 隐藏窗口的 NSOutlineRow 没有子节点。只访问已经布局的单元格，不为试验生成新行。
            if let table = item as? NSTableView {
                for index in 0..<table.numberOfRows {
                    if let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) { visit(cell) }
                }
                return
            }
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

    static func press(_ label: String, in host: NSView) -> Bool {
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
