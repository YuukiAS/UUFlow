// App 资源库的系统一侧：本机装了哪些 App、哪些在跑、App 的图标，启动与唤回、新建窗口、退出。
// 窗口归 WindowService；两边读出来的东西由 Snug 里的 AppCatalog 汇成界面唯一的数据源。
// 都是公开接口，不需要额外权限（实测 terminate 不弹授权）；新建窗口按的是菜单项，要辅助功能权限
import AppKit
import ApplicationServices
import SnugCore

public final class AppService: AppControl {
    /// 找 App 的目录（含一层子目录，比如「应用程序/实用工具」、Setapp）。不用 Spotlight：索引关了或没建好就会缺
    package static let directories = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
    /// 不在这些目录里、但人人都用的：访达
    static let extras = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]

    private let queue = DispatchQueue(label: "com.zephyr4123.snug.apps", qos: .userInitiated)

    public init() {}

    // MARK: 读

    /// 本机装着的 App：常规目录里有 bundle ID 的 .app，排除菜单栏、后台 App 和 Snug 自己。
    /// 一百个左右，读 Info.plist 不到 0.3 秒（实测），放在后台做
    public func installed() async -> [InstalledApp] {
        await scan().items
    }

    /// 部分目录不可读时仍返回已确认的应用。重试只读取失败的根目录。
    package func scan(retrying missing: [String]? = nil) async -> (items: [InstalledApp], failed: [String], unread: [String]) {
        await run {
            Self.read(roots: Self.directories.filter { missing?.contains($0) != false },
                      extras: Self.extras.filter { missing?.contains($0.path) != false })
        }
    }

    static func read(roots: [String], extras: [URL]) -> (items: [InstalledApp], failed: [String], unread: [String]) {
        let own = Bundle.main.bundleIdentifier
        var failed: [String] = []
        var unread: [String] = []
        // 目录枚举可能把 /var 展开为 /private/var。保留最初要求读取的根，不能靠返回路径反猜。
        var entries = extras.map { ($0, $0.path) }
        for root in roots {
            let result = Self.bundles(in: root)
            entries += result.urls.map { ($0, root) }
            if !result.unread.isEmpty {
                failed.append(root)
                unread += result.unread
            }
        }
        let items = entries.compactMap { url, root -> InstalledApp? in
            guard let info = Self.metadata(at: url) else {
                if !failed.contains(root) { failed.append(root) }
                unread.append(url.path)
                return nil
            }
            guard let id = info["CFBundleIdentifier"] as? String, !id.isEmpty, id != own else { return nil }
            guard !Self.flag(info["LSUIElement"]), !Self.flag(info["LSBackgroundOnly"]) else { return nil }
            let app = AppInfo(bundleID: id, name: Self.displayName(url), path: url.path)
            return InstalledApp(app, english: (info["CFBundleName"] as? String) ?? app.name)
        }
        return (items, failed, unread)
    }

    /// 在跑的普通 App（有 Dock 图标的），不含 Snug 自己；窗口由 WindowService 补上
    @MainActor
    public func running() -> [RunningApp] {
        Self.regular().compactMap { app in Self.info(for: app).map { RunningApp(pid: app.processIdentifier, app: $0, windows: []) } }
    }

    /// 普通 App（有 Dock 图标的），不含 Snug 自己。窗口快照也只拍这些。
    /// 刚退出的 App 还会在 runningApplications 里留一会儿（等主线程处理完通知），按 isTerminated 去掉
    @MainActor
    static func regular() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0 != NSRunningApplication.current
        }
    }

    /// 找不到 .app 时给系统的通用 App 图标
    @MainActor
    public static func icon(for app: AppInfo) -> NSImage {
        if let path = app.path ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)?.path {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }

    /// 名字和装着的一致：按 Snug 的本地化取显示名（中文界面下系统 App 是「备忘录」），没有路径时用进程报的名字
    static func info(for app: NSRunningApplication) -> AppInfo? {
        guard let id = app.bundleIdentifier else { return nil }
        let name = app.bundleURL.map(displayName) ?? app.localizedName ?? id
        return AppInfo(bundleID: id, name: name, path: app.bundleURL?.path)
    }

    // MARK: AppControl

    public func pid(of app: AppInfo) async -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier
    }

    public func pids(bundleID: String) async -> [Int32] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)
    }

    /// Bundle 的进程内缓存可能还指向被替换前的应用。
    private static func metadata(at url: URL) -> [String: Any]? {
        do {
            let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
            return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // 仅有 .app 后缀、没有应用清单的目录不是启动目标。
            return [:]
        } catch {
            Log.warn("无法核对应用标识，错误码 \((error as NSError).code)")
            return nil
        }
    }

    static func matches(_ app: AppInfo, at url: URL) -> Bool {
        guard !app.bundleID.isEmpty, let info = metadata(at: url),
              !flag(info["LSUIElement"]), !flag(info["LSBackgroundOnly"]) else { return false }
        return info["CFBundleIdentifier"] as? String == app.bundleID
    }

    public func open(_ app: AppInfo) async -> Int32? {
        guard let url = app.path.map(URL.init(fileURLWithPath:)) ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        else { return nil }
        guard Self.matches(app, at: url) else {
            Log.warn("应用身份已变化或无法确认，取消打开")
            return nil
        }
        do {
            let opened = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            guard opened.bundleIdentifier == app.bundleID, !opened.isTerminated else { return nil }
            return opened.processIdentifier
        } catch {
            Log.error("打开 \(url.path) 失败：\(error)")
            return nil
        }
    }

    public func newWindow(pid: Int32) async -> Bool {
        await run {
            let items = AX.menuCommands(pid: pid)
            guard let index = NewWindowMenu.pick(items.map(\.command)) else { return false }
            let command = items[index].command
            Log.info("新建窗口：按菜单项「\([command.parent, command.title].compactMap { $0 }.joined(separator: " › "))」（pid \(pid)）")
            return AX.press(items[index].element)
        }
    }

    public func quit(pid: Int32, permit: WindowPermit?) async -> Bool {
        guard let permit, permit.action.stage == .quit, permit.action.app.pid == pid,
              let app = NSRunningApplication(processIdentifier: pid), app.launchDate == permit.original.launch,
              WindowService.claim(permit, pid: pid), !app.isTerminated else { return false }
        guard app.terminate() else {
            Log.warn("退出请求没发出去（pid \(pid)）")
            return false
        }
        return true
    }

    public func forceQuit(pid: Int32, permit: WindowPermit?) async -> Bool {
        guard let permit, permit.action.stage == .force, permit.action.app.pid == pid,
              let app = NSRunningApplication(processIdentifier: pid), app.launchDate == permit.original.launch,
              WindowService.claim(permit, pid: pid), !app.isTerminated else { return false }
        guard app.forceTerminate() else {
            Log.warn("强制退出请求没发出去（pid \(pid)）")
            return false
        }
        return true
    }

    public func isRunning(pid: Int32) async -> Bool {
        NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
    }

    // MARK: 内部

    private static func bundles(in directory: String) -> (urls: [URL], unread: [String]) {
        let fm = FileManager.default
        var urls: [URL] = []
        var unread: [String] = []
        do {
            let root = URL(fileURLWithPath: directory)
            let top = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])
            for entry in top {
                let url = root.appendingPathComponent(entry.lastPathComponent)
                if url.pathExtension == "app" { urls.append(url); continue }
                do {
                    guard try entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { continue }
                    urls += try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                        .filter { $0.pathExtension == "app" }
                        .map { url.appendingPathComponent($0.lastPathComponent) }
                } catch {
                    unread.append(url.path)
                    Log.warn("应用子目录读取不完整，错误码 \((error as NSError).code)")
                }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile && directory == NSHomeDirectory() + "/Applications" {
            // 用户目录下不一定有 Applications。
            return ([], [])
        } catch {
            unread.append(directory)
            Log.warn("应用目录读取不完整，错误码 \((error as NSError).code)")
        }
        return (urls, unread)
    }

    /// 访达隐藏扩展名时（默认）displayName 已经去掉了 .app：只去结尾的 .app，名字本身带点的（zoom.us）不截
    private static func displayName(_ url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func flag(_ value: Any?) -> Bool {
        (value as? Bool) == true || (value as? String) == "1" || (value as? NSNumber)?.boolValue == true
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}
