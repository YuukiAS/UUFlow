// 搬窗口、调字号：辅助功能接口 + 按 pid 投递的按键。
// 辅助功能的调用会阻塞（App 卡住时每次最多等 1 秒），全部放在自己的串行队列上做，主线程不等。
// 搬窗口时按「进程号 + 系统窗口编号」现找，不留辅助功能对象（App 重建窗口后旧对象会失效）；
// 只有列表留着别的空间里找出来的对象，因为找一遍太贵（见 remoteWindows(pid:now:)）。
// 不管窗口在哪块屏、哪个桌面空间、是否全屏或最小化都找得到（见 AX.allWindows）；
// 窗口在不在问窗口服务器（exists），不经过 App：App 卡住时辅助功能读不到，不能当成窗口关了
import AppKit
import ApplicationServices
import SnugCore

public final class WindowService: WindowControl {
    /// 每次重试之间等的时间、最多试几次：跨屏改大小时 App 会按它以为的那块屏夹紧尺寸，刚加的屏 App 也可能还没认到
    static let retryDelay: TimeInterval = 0.25
    /// kVK_ANSI_Equal、kVK_ANSI_Minus（不为两个常量引入 Carbon：它的 WindowKey 会和我们的重名）
    static let equalKey: CGKeyCode = 0x18
    static let minusKey: CGKeyCode = 0x1B
    /// 别的桌面空间里的窗口隔这么久才整个重新试一遍（见 remoteWindows(pid:now:)）
    static let remoteRescanInterval: TimeInterval = 10

    private let queue = DispatchQueue(label: "com.zephyr4123.snug.windows", qos: .userInitiated)
    /// 每个 App 用远程令牌试出来的窗口对象和试的时刻（单调时钟）。只在 queue 上读写
    private let remote = Locked<[pid_t: (windows: [AXUIElement], scannedAt: TimeInterval)]>([:])

    public init() {}

    // MARK: WindowControl

    // 窗口服务器知道每个窗口（别的桌面空间、最小化、藏起来的也在），不用等 App 响应，也不要权限

    public func exists(_ window: WindowKey) async -> Bool { Self.serverInfo(window) != nil }

    public func closed(_ window: WindowKey, hides: Bool) async -> Bool? {
        guard let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow], window.id) as? [[String: Any]]
        else { return nil }
        guard let row = rows.first else { return true }
        guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { return nil }
        guard pid == window.pid else { return true }
        if !hides { return false }
        if let shown = row[kCGWindowIsOnscreen as String] as? Bool { return !shown }
        guard let visible = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              !visible.isEmpty else { return nil }
        return !visible.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window.id }
    }

    public func focusedWindow() async -> WindowKey? {
        guard let pid = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier }) else { return nil }
        return await run {
            let app = AX.application(pid)
            guard let element = AX.attribute(app, kAXFocusedWindowAttribute),
                  CFGetTypeID(element) == AXUIElementGetTypeID(),
                  let id = AX.windowID(element as! AXUIElement), AX.flag(app, kAXFrontmostAttribute) else { return nil }
            return WindowKey(pid: pid, id: id)
        }
    }

    public func isShown(_ window: WindowKey) async -> Bool {
        (Self.serverInfo(window)?[kCGWindowIsOnscreen as String] as? Bool) == true
    }

    public func look(_ window: WindowKey) async -> WindowLook? {
        await run {
            guard let element = AX.element(for: window), let frame = AX.frame(element) else { return nil }
            return WindowLook(frame: frame, fullScreen: AX.flag(element, AX.fullScreen), minimized: AX.flag(element, kAXMinimizedAttribute))
        }
    }

    public func move(_ window: WindowKey, to frame: CGRect) async -> CGRect? {
        await run {
            guard let element = AX.element(for: window) else { return nil }
            return Self.move(element, to: frame)
        }
    }

    public func setFullScreen(_ window: WindowKey, _ on: Bool) async {
        await run {
            guard let element = AX.element(for: window) else { return }
            // 正在进出全屏的窗口不理这次设置：App 已有全屏窗口时新开的窗口出生就在进全屏，
            // 这时退出会被忽略（实测），没变过去就隔一拍再设，动画一走完就生效
            Self.wait(seconds: 5) {
                if AX.flag(element, AX.fullScreen) == on { return true }
                AX.set(element, AX.fullScreen, on as CFBoolean)
                return false
            }
            // 等全屏动画走完，不然紧接着的挪动会被动画盖掉
            Thread.sleep(forTimeInterval: 1.2)
        }
    }

    public func setMinimized(_ window: WindowKey, _ on: Bool) async {
        await run {
            guard let element = AX.element(for: window) else { return }
            Self.setMinimized(element, on)
        }
    }

    public func focus(_ window: WindowKey) async -> Bool {
        let raised = await run {
            guard let element = AX.element(for: window) else { return false }
            if AX.flag(element, kAXMinimizedAttribute) { Self.setMinimized(element, false) }
            AX.raise(element)
            return true
        }
        guard raised else { return false }
        let active = await MainActor.run { NSRunningApplication(processIdentifier: window.pid)?.activate() == true }
        guard active else { return false }
        return await run {
            guard let element = AX.element(for: window) else { return false }
            let app = AX.application(window.pid)
            func aligned() -> Bool {
                guard let focused = AX.attribute(app, kAXFocusedWindowAttribute) else { return false }
                return CFEqual(focused, element) && AX.flag(app, kAXFrontmostAttribute)
            }
            Self.wait(seconds: 0.4, until: aligned)
            return aligned()
        }
    }

    public func zoom(_ window: WindowKey, steps: Int) async -> Bool {
        await run {
            guard steps != 0 else { return true }
            guard let element = AX.element(for: window) else { return false }
            // 按键投给 App，App 交给它的当前窗口：先把这个窗口设成当前窗口
            AX.raise(element)
            // 同一进程可能同时接管两个终端，主窗口尚未对齐时不能盲发字号键。
            Self.wait(seconds: 0.4) { AX.flag(element, kAXMainAttribute) }
            guard AX.flag(element, kAXMainAttribute) else {
                Log.warn("未确认目标窗口，跳过字号调整")
                return false
            }
            let key = steps > 0 ? Self.equalKey : Self.minusKey
            for _ in 0..<abs(steps) {
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { continue }
                    event.flags = .maskCommand
                    event.postToPid(window.pid)
                }
                Thread.sleep(forTimeInterval: 0.08)
            }
            return true
        }
    }

    public func snapshot() async -> [WindowKey: CGRect] {
        let pids = await MainActor.run { AppService.regular().map(\.processIdentifier) }
        return await run {
            var frames: [WindowKey: CGRect] = [:]
            for pid in pids {
                for element in AX.respondingWindows(pid: pid) ?? [] where AX.isStandard(element) && !AX.flag(element, kAXMinimizedAttribute) {
                    guard let id = AX.windowID(element), let frame = AX.frame(element) else { continue }
                    frames[WindowKey(pid: pid, id: id)] = frame
                }
            }
            return frames
        }
    }

    public func restore(_ snapshot: [WindowKey: CGRect], except: Set<WindowKey>) async -> Set<WindowKey> {
        await run {
            var moved = 0, unmatched = 0
            var lookup = WindowRestore.Lookup<AXUIElement>()
            var unresolved = Set<WindowKey>()
            var replaced = Set<WindowKey>()
            let unreadable = WindowRestore.run(snapshot, except: except, find: { key in
                let element = lookup.find(key, visible: AX.respondingWindows, number: AX.windowID,
                                          otherSpaces: { AX.remoteWindows(pid: $0) })
                if element == nil, lookup.unavailable.contains(key.pid) { unresolved.insert(key) }
                return element.map { (key, $0) }
            }, frame: { pair in
                guard let current = AX.windowID(pair.1) else { return nil }
                guard current == pair.0.id else { replaced.insert(pair.0); return nil }
                return AX.frame(pair.1)
            }, apply: { pair, target in
                guard AX.windowID(pair.1) == pair.0.id else { return }
                Self.applyFrame(pair.1, to: target)
            }, wait: {
                Thread.sleep(forTimeInterval: Self.retryDelay)
            }, finish: { key, result in
                moved += 1
                if let saved = snapshot[key], result?.matches(saved) != true { unmatched += 1 }
            })
            if !lookup.unavailable.isEmpty {
                Log.warn("布局还原：\(lookup.unavailable.count) 个应用未返回窗口列表，跳过本轮")
            }
            if moved > 0 { Log.info("布局还原：尝试 \(moved) 个窗口，未对上 \(unmatched) 个") }
            return unresolved.union(unreadable.subtracting(replaced))
        }
    }

    public func shownWindows(of pid: Int32) async -> [WindowInfo] {
        let shown = Set(Self.onScreen().filter { $0.pid == pid }.map(\.id))
        guard !shown.isEmpty, let app = Self.app(pid) else { return [] }
        return await run {
            (AX.respondingWindows(pid: pid) ?? []).compactMap { element in
                guard AX.isStandard(element), let id = AX.windowID(element), shown.contains(id) else { return nil }
                return Self.info(element, key: WindowKey(pid: pid, id: id), of: app)
            }
        }
    }

    public func askingWindow(of pid: Int32) async -> WindowInfo? {
        guard let app = Self.app(pid) else { return nil }
        return await run {
            for element in AX.respondingWindows(pid: pid) ?? [] where AX.isAsking(element) {
                if let id = AX.windowID(element) { return Self.info(element, key: WindowKey(pid: pid, id: id), of: app) }
            }
            return nil
        }
    }

    public func isOnlyModalDialog(_ window: WindowKey, for document: WindowKey) async -> Bool {
        await run {
            guard window.pid == document.pid, let all = AX.respondingWindows(pid: document.pid) else { return false }
            let documents = all.filter(AX.isStandard)
            guard documents.count == 1, let only = documents.first, AX.windowID(only) == document.id else { return false }
            let prompts = all.filter(AX.isAsking)
            guard prompts.count == 1, let prompt = prompts.first, AX.windowID(prompt) == window.id,
                  AX.flag(prompt, kAXModalAttribute), let role = AX.string(prompt, kAXSubroleAttribute) else { return false }
            return role == kAXDialogSubrole || role == kAXSystemDialogSubrole
        }
    }

    public func launchDate(pid: Int32) -> Date? {
        NSRunningApplication(processIdentifier: pid)?.launchDate
    }

    public func actionScope(pid: Int32) async -> ApplicationWindows? {
        await run { Self.readScope(pid) }
    }

    static func readScope(_ pid: Int32) -> ApplicationWindows? {
        guard let app = NSRunningApplication(processIdentifier: pid), let launch = app.launchDate,
              let bundle = app.bundleIdentifier, let all = AX.respondingWindows(pid: pid) else { return nil }
        // AX 只列当前桌面空间。另从窗口服务器取得全部空间的普通窗口，整退前集合必须相同。
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        var keys = Set<WindowKey>()
        var edited = [WindowKey: Bool]()
        var counts = [WindowKey: Int]()
        for info in list where (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
            && (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
            keys.insert(WindowKey(pid: pid, id: id))
        }
        for element in all {
            guard let role = AX.string(element, kAXSubroleAttribute) else { return nil }
            if role == kAXDialogSubrole || role == kAXSystemDialogSubrole { return nil }
            guard role == kAXStandardWindowSubrole else { continue }
            guard let id = AX.windowID(element), let children = AX.attribute(element, kAXChildrenAttribute) as? [AXUIElement]
            else { return nil }
            for child in children {
                guard let childRole = AX.string(child, kAXRoleAttribute), childRole != kAXSheetRole else { return nil }
            }
            let key = WindowKey(pid: pid, id: id)
            keys.insert(key)
            if let flags = AX.attributes(element, [kAXEditedAttribute, kAXTabsAttribute]) {
                edited[key] = flags[0] as? Bool
                if let tabs = flags[1] as? [AXUIElement], !tabs.isEmpty { counts[key] = tabs.count }
            }
        }
        guard !app.isTerminated else { return nil }
        return ApplicationWindows(launch: launch, bundle: bundle, keys: keys, edited: edited, tabCounts: counts)
    }

    /// 完整枚举窗口可能等待 AX，必须在它结束后才读最终前台。
    static func claim(_ permit: WindowPermit, pid: pid_t) -> Bool {
        guard let scope = readScope(pid), let display = permit.display, CGDisplayIsOnline(display) != 0 else { return false }
        var focus: WindowKey?
        var frame: CGRect?
        if permit.anchor != nil {
            let system = AXUIElementCreateSystemWide()
            guard let app = AX.attribute(system, kAXFocusedApplicationAttribute),
                  CFGetTypeID(app) == AXUIElementGetTypeID() else { return false }
            let front = app as! AXUIElement
            AXUIElementSetMessagingTimeout(front, 0.1)
            var owner: pid_t = 0
            guard AXUIElementGetPid(front, &owner) == .success,
                  let value = AX.attribute(front, kAXFocusedWindowAttribute), CFGetTypeID(value) == AXUIElementGetTypeID(),
                  let id = AX.windowID(value as! AXUIElement) else { return false }
            focus = WindowKey(pid: owner, id: id)
            if focus != permit.anchor { frame = AX.frame(value as! AXUIElement) }
            guard AX.flag(front, kAXFrontmostAttribute) else { return false }
        }
        return permit.claim(scope, focus: focus, frame: frame, screen: CGDisplayBounds(display))
    }

    public func close(_ window: WindowKey, permit: WindowPermit?) async -> Bool {
        await run {
            guard let element = AX.element(for: window),
                  let button = AX.attribute(element, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID()
            else { return false }
            guard let permit, permit.action.stage == .close, permit.action.window?.key == window,
                  Self.claim(permit, pid: window.pid) else { return false }
            return AX.press(button as! AXUIElement)
        }
    }

    public func frames(of pid: Int32) async -> [WindowKey: CGRect] {
        Self.onScreenFrames().filter { $0.key.pid == pid }
    }

    public func windows(in area: CGRect) async -> [WindowKey: CGRect] {
        let me = ProcessInfo.processInfo.processIdentifier
        return Self.onScreenFrames().filter { $0.key.pid != me && area.contains(CGPoint(x: $0.value.midX, y: $0.value.midY)) }
    }

    /// 屏上普通窗口（第 0 层）此刻的位置，问窗口服务器
    private static func onScreenFrames() -> [WindowKey: CGRect] {
        levelZeroWindows([.optionOnScreenOnly, .excludeDesktopElements]).mapValues(\.frame)
    }

    private static func levelZeroWindows(_ options: CGWindowListOption) -> [WindowKey: (frame: CGRect, shown: Bool)] {
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        var windows: [WindowKey: (frame: CGRect, shown: Bool)] = [:]
        for info in list ?? [] where (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            windows[WindowKey(pid: pid, id: id)] = (frame, (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
        }
        return windows
    }

    public func closeButton(_ window: WindowKey) async -> CGRect? {
        await run {
            guard let element = AX.element(for: window),
                  let button = AX.attribute(element, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID()
            else { return nil }
            return AX.frame(button as! AXUIElement)
        }
    }

    // MARK: App 资源库（AppCatalog 读）

    /// 每个普通窗口在哪块屏、露没露着（见 WindowSpot），连不在当前桌面的（别的桌面、全屏空间、最小化）一起。
    /// 电脑屏的资源库要分清「在这块屏、露着」和「在这块屏的全屏空间里，被资源库所在的桌面盖住」。
    /// 问窗口服务器，不经过 App；全系统的窗口表一次拷全，不按进程分开读
    public func spots() async -> [WindowKey: WindowSpot] {
        let displays = Self.onlineDisplays()
        return Self.levelZeroWindows([.optionAll, .excludeDesktopElements]).mapValues {
            WindowSpot(frame: $0.frame, shown: $0.shown, displays: displays)
        }
    }

    /// 给在跑的 App 补上窗口：不管在哪块屏、哪个桌面空间，全屏、最小化的也算。App 和窗口都按最近用过排
    /// 首轮逐个返回。无响应的进程下轮补读，不清除其他应用的空间缓存。
    public func recentFirst(_ apps: [RunningApp]) -> [RunningApp] {
        let order = Self.onScreen().map(\.pid)
        return apps.sorted { (order.firstIndex(of: $0.pid) ?? .max) < (order.firstIndex(of: $1.pid) ?? .max) }
    }

    public func firstWindows(_ app: RunningApp) async -> RunningApp? {
        guard let filled = await readWindows(app) else { return nil }
        return AppList.ordered([filled], frontToBack: Self.frontToBack()).first
    }

    private func readWindows(_ app: RunningApp) async -> RunningApp? {
        await run {
            guard var elements = AX.respondingWindows(pid: app.pid) else { return nil }
            var ids = Set(elements.compactMap(AX.windowID))
            let other = self.remoteWindows(pid: app.pid, now: ProcessInfo.processInfo.systemUptime)
            for element in other.windows {
                if let id = AX.windowID(element), ids.insert(id).inserted { elements.append(element) }
            }
            var filled = app
            filled.complete = other.complete
            filled.windows = elements.filter(AX.isStandard).compactMap { element in
                AX.windowID(element).map { Self.info(element, key: WindowKey(pid: app.pid, id: $0), of: app.app) }
            }
            return !filled.complete && filled.windows.isEmpty ? nil : filled
        }
    }

    public func withWindows(_ apps: [RunningApp], unavailable: @MainActor @Sendable (AppInfo) -> Void = { _ in }) async -> [RunningApp] {
        await withWindowRows(apps) { unavailable($0.app) }
    }

    package func withWindowRows(_ apps: [RunningApp], unavailable: @MainActor @Sendable (RunningApp) -> Void) async -> [RunningApp] {
        let running = Set(apps.map(\.pid))
        remote.withLock { $0 = $0.filter { running.contains($0.key) } }
        let filled = await Self.collect(apps, read: { await self.readWindows($0) }, unavailable: unavailable)
        return AppList.ordered(filled, frontToBack: Self.frontToBack())
    }

    @MainActor static func collect(_ apps: [RunningApp], read: (RunningApp) async -> RunningApp?,
                                   unavailable: @MainActor (RunningApp) -> Void) async -> [RunningApp] {
        // 一次只占用一个应用的辅助功能队列，用户刚点的窗口不用等整批扫描。
        var filled: [RunningApp] = []
        for app in apps {
            if Task.isCancelled { return [] }
            let item = await read(app)
            if Task.isCancelled { return [] }
            if item?.complete != true { unavailable(app) }
            if let item { filled.append(item) }
        }
        return filled
    }

    // MARK: 内部

    /// 别的桌面空间里的窗口：试一遍是一千次跨进程调用（实测十个 App 约 240ms），列表每 1.5 秒刷一次时不能每次都试。
    /// 试出来的对象记下来接着用（关掉的窗口读不到属性，自然掉出列表）。过了 remoteRescanInterval 先照旧用，
    /// 排在这次列表后面再整个试一遍，找出这期间新开、又去了别的空间的窗口：列表一露出来就要快，不等这一遍
    /// 试到一半 App 卡住时结果不全：不记、不覆盖旧的，不然它在别的空间里的窗口要从列表里消失一阵
    private func remoteWindows(pid: pid_t, now: TimeInterval) -> (windows: [AXUIElement], complete: Bool) {
        guard let cached = remote.withLock({ $0[pid] }) else {
            let scan = AX.remoteWindows(pid: pid)
            if scan.complete { remote.withLock { $0[pid] = (scan.windows, now) } }
            return scan
        }
        if now - cached.scannedAt >= Self.remoteRescanInterval {
            remote.withLock { $0[pid]?.scannedAt = now }
            queue.async { [remote] in
                let scan = AX.remoteWindows(pid: pid)
                remote.withLock {
                    guard $0[pid]?.scannedAt == now else { return }
                    if scan.complete { $0[pid]?.windows = scan.windows }
                    else { $0[pid] = nil } // 下一轮重读，不能把旧缓存一直当作完整目录。
                }
            }
        }
        return (cached.windows, true)
    }

    /// 窗口服务器里这个窗口的信息；没有、或编号已经归了别的进程返回 nil
    private static func serverInfo(_ window: WindowKey) -> [String: Any]? {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], window.id) as? [[String: Any]])?.first,
              (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == window.pid else { return nil }
        return info
    }

    /// 等到条件成立，最多等 seconds 秒。App 卡住时每次读都要等满超时，所以按截止时间算，不按次数
    private static func wait(seconds: TimeInterval, until done: () -> Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !done(), ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.25) }
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// 设好后等它真的变过去，再等动画走完
    private static func setMinimized(_ element: AXUIElement, _ on: Bool) {
        AX.set(element, kAXMinimizedAttribute, on as CFBoolean)
        wait(seconds: 3) { AX.flag(element, kAXMinimizedAttribute) == on }
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// 跨屏前后的可用尺寸不同，先后各设置一次。
    private static func applyFrame(_ element: AXUIElement, to target: CGRect) {
        AX.setSize(element, target.size)
        AX.setPosition(element, target.origin)
        AX.setSize(element, target.size)
    }

    private static func move(_ element: AXUIElement, to target: CGRect) -> CGRect? {
        var got: CGRect?
        for _ in 0..<WindowRestore.maxTries {
            applyFrame(element, to: target)
            Thread.sleep(forTimeInterval: retryDelay)
            let previous = got
            got = AX.frame(element)
            guard let now = got, !WindowRestore.settled(now, after: previous, target: target) else { break }
        }
        return got
    }

    /// 进程号对应的 App（名字和资源库里的一致）
    private static func app(_ pid: Int32) -> AppInfo? {
        NSRunningApplication(processIdentifier: pid).flatMap(AppService.info)
    }

    private static func info(_ element: AXUIElement, key: WindowKey, of app: AppInfo) -> WindowInfo {
        WindowInfo(key: key, app: app.name, bundleID: app.bundleID,
                   title: WindowInfo.visibleTitle(AX.string(element, kAXTitleAttribute) ?? ""),
                   minimized: AX.flag(element, kAXMinimizedAttribute))
    }

    /// 窗口服务器里此刻在屏上的窗口（进程号、编号）：被最小化、隐藏、关成了隐藏的都不在
    private static func onScreen() -> [(pid: Int32, id: UInt32)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return (list ?? []).compactMap { info in
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
            return (pid, id)
        }
    }

    /// 屏上窗口从前到后的编号
    private static func frontToBack() -> [UInt32] { onScreen().map(\.id) }

    /// 各块在线屏的范围（全局坐标，左上原点，和窗口服务器报的窗口位置同一个坐标系），按系统列出的顺序
    private static func onlineDisplays() -> [(id: DisplayID, bounds: CGRect)] {
        guard let ids = Screens.online() else {
            // 读不到屏，资源库里的窗口全标成「不在当前桌面」：记下来，不然看着像位置没同步
            Log.warn("资源库认不出窗口在哪块屏")
            return []
        }
        return ids.map { ($0, CGDisplayBounds($0)) }
    }
}
