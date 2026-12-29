// App 资源库的统一数据源：在跑的 App 和各自的窗口、本机装着的 App、App 图标，各块屏上的资源库和电脑屏的资源库窗口
// 都只从这里读，控制器决定「点一个 App 做什么」也看这里。系统读取在 SnugSystem（AppService、WindowService）。
// 谁露着资源库谁就要它（want），露着的有一个就每 1.5 秒刷新在跑的 App：每次从没人要到有人要，第一次按最近用过重排，
// 之后只增删、不换位置（见 AppList.keepingOrder）；装着的 App 每次有人要时读一次。都收起就停；
// 要它的都在放窗口时暂停（列表被盖住，刷了也看不见，还和搬窗口排同一条队）；
// 电脑屏的资源库窗口还要每个窗口在哪块屏（spots）：有它要时在同一轮里紧跟着列表读，一次拷全系统的窗口表；
// 一次远程结束就清空，下次从头读。退掉的 App、关掉的窗口，DeskSet 一确认就从这里去掉，不等下一轮
import AppKit
import Observation
import SnugCore
import SnugSystem

@MainActor
@Observable
final class AppCatalog {
    static let refreshInterval: TimeInterval = 1.5

    private(set) var running: [RunningApp]
    /// 字典序
    private(set) var installed: [InstalledApp]
    /// 第一次刷新完成前显示「正在读取」，不显示「没有」
    private(set) var progress = CatalogProgress()
    var loaded: Bool { progress.windows == .ready }
    @ObservationIgnored private var missingRoots: [String] = []
    @ObservationIgnored private var index = InstallationIndex(priority: AppService.directories)
    private var unread = Set<Int32>()
    /// 每个窗口在哪块屏、露没露着（电脑屏的资源库标在每个窗口后面）。只在有人要时跟着刷新读
    private(set) var spots: [WindowKey: WindowSpot]

    /// 不出现在资源库里的 App：各家远控自己（见 AppList.sorted）
    @ObservationIgnored private let excluded: Set<String>
    @ObservationIgnored private let apps: AppService?
    @ObservationIgnored private let windows: WindowService?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var scanning: Task<Void, Never>?
    /// 谁在要（屏号或资源库窗口）：在不在忙（忙着就不用为它刷）、要不要窗口在哪块屏
    @ObservationIgnored private var demand: [String: Demand] = [:]
    private var paused: Bool { demand.values.allSatisfy(\.busy) }
    /// 不忙的里面有要窗口在哪块屏的：没有就不拷全系统的窗口表
    private var locating: Bool { demand.values.contains { $0.spots && !$0.busy } }
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    /// forget/reset 过几次：刷新读到一半时有东西没了，读出来的那份可能还带着它，丢掉重读
    @ObservationIgnored private var forgotten = 0
    /// 第一次刷新按最近用过重排，之后只增删、不换位置；跨重启循环保留
    @ObservationIgnored private var reorder = true
    /// 重启的循环先发布一次窗口位置，不等整轮 AX 扫描
    @ObservationIgnored private var spotsFirst = false

    init(apps: AppService, windows: WindowService, excluding excluded: Set<String>) {
        self.excluded = excluded
        self.apps = apps
        self.windows = windows
        running = []
        installed = []
        spots = [:]
    }

    /// 渲染样例用：固定的内容，不刷新
    init(sample running: [RunningApp], installed: [InstalledApp], spots: [WindowKey: WindowSpot] = [:],
         loaded: Bool = true, appStatus: CatalogProgress.Stage = .ready, missing: [RunningApp] = []) {
        excluded = []
        apps = nil
        windows = nil
        self.running = running
        self.installed = AppList.sorted(installed, excluding: [])
        self.spots = spots
        progress.windows = loaded ? .ready : .reading
        progress.apps = appStatus
        if !missing.isEmpty {
            unread = Set(missing.map(\.pid))
            progress.windows = .partial
            progress.checked(missing: missing)
        }
    }

    /// 窗口有精确的进程身份。另一个同名进程的失败不应让这扇窗口也无法还原。
    func readable(_ task: RunningApp) -> Bool {
        task.complete && !unread.contains(task.pid) && progress.canOpen(task.app)
    }

    func canSelect(_ app: AppInfo) -> Bool {
        guard progress.canUseWindows(of: app) else { return false }
        if progress.windows != .reading { return true }
        guard let task = running(app) else { return false }
        return readable(task) && !task.windows.isEmpty
    }

    /// 露着资源库：busy 是这块屏正在放窗口、打开 App（列表被盖住）；spots 是还要每个窗口在哪块屏（电脑屏的资源库窗口）
    func want(_ owner: String, busy: Bool = false, spots: Bool = false) {
        let hadSpots = locating
        demand[owner] = Demand(busy: busy, spots: spots)
        // 新出现的窗口位置需求（切回「运行中」、从忙恢复）立刻开一轮，不等当前 1.5 秒的等待
        if locating, !hadSpots {
            restartRefreshing()
        } else {
            startRefreshing()
        }
    }

    private static let libraryOwner = "library"

    func wantLibrary(busy: Bool, spots: Bool) {
        want(Self.libraryOwner, busy: busy, spots: spots)
    }

    func releaseLibrary() {
        guard demand[Self.libraryOwner] != nil else { return }
        release(Self.libraryOwner)
        guard demand.isEmpty else { return }
        // 最小化后可能打开了新窗口。保留安装目录供搜索，窗口和位置须从本轮实读。
        running = []
        spots = [:]
        unread = []
        progress.windows = .reading
    }

    /// 收起了：都收起就停
    func release(_ owner: String) {
        guard demand.removeValue(forKey: owner) != nil, demand.isEmpty else { return }
        stopRefreshing()
    }

    func retryMissing() {
        guard !demand.isEmpty else { return }
        if !missingRoots.isEmpty, progress.apps == .partial, let apps { scan(apps, retry: missingRoots) }
        if !loaded { restartRefreshing() }
    }

    func reloadEmpty() {
        guard progress.apps == .ready, installed.isEmpty, let apps else { return }
        scan(apps)
    }

    func refreshAfterFailure(_ app: AppInfo) {
        guard !demand.isEmpty, let apps else { return }
        progress.recheck(app)
        unread.formUnion(apps.running().filter { $0.app.bundleID == app.bundleID }.map(\.pid))
        scan(apps)
        restartRefreshing()
    }

    private func scan(_ apps: AppService, retry: [String]? = nil) {
        scanning?.cancel()
        progress.apps = .reading
        scanning = Task { [weak self, excluded] in
            let result = await apps.scan(retrying: retry)
            guard let self, !Task.isCancelled else { return }
            index.update(result.items, roots: retry, failed: result.unread)
            let list = index.list(excluding: excluded)
            if list != installed { installed = list }
            missingRoots = result.failed
            progress.apps = result.failed.isEmpty ? .ready : .partial
            if progress.ready { WorkspaceClock.mark("目录完成") }
        }
    }

    private func startRefreshing() {
        guard let apps, let windows else { return }
        if scanning == nil { scan(apps) }
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                if !paused {
                    let before = forgotten
                    var located: [WindowKey: WindowSpot]?
                    if locating, spotsFirst || !loaded {
                        located = await windows.spots()
                        guard !Task.isCancelled, forgotten == before else { continue }
                        // 部分进程一直无响应时也要刷新位置，已放到电脑屏上的窗口仍能还原。
                        if let located, locating, located != spots { spots = located }
                        spotsFirst = false
                    }
                    let tasks = windows.recentFirst(apps.running().filter { !excluded.contains($0.app.bundleID) })
                    if !loaded {
                        running.removeAll { known in
                            !tasks.contains { $0.pid == known.pid && $0.app == known.app }
                        }
                        unread.formIntersection(tasks.map(\.pid))
                        let confirmed = running.filter { !unread.contains($0.pid) }
                        let todo = AppList.missing(tasks, confirmed: confirmed)
                        // 手动重试只补缺项。持续有慢应用时，独立刷新已确认窗口，避免旧列表冻结。
                        let updates = round > 0 && round.isMultiple(of: 3) ? confirmed : []
                        round += 1
                        for app in todo + updates {
                            guard !Task.isCancelled, before == forgotten, !paused else { break }
                            if let item = await windows.firstWindows(app) {
                                guard !Task.isCancelled, before == forgotten else { break }
                                if item.complete { unread.remove(item.pid) }
                                else {
                                    unread.insert(item.pid)
                                    progress.failedReading(app.app)
                                }
                                if !item.windows.isEmpty { WorkspaceClock.mark("首个窗口已确认") }
                                if let i = running.firstIndex(where: { $0.pid == item.pid }) {
                                    if running[i] != item { running[i] = item }
                                } else { running.append(item) }
                            } else if !Task.isCancelled && before == forgotten {
                                unread.insert(app.pid)
                                progress.failedReading(app.app)
                            }
                        }
                        guard !Task.isCancelled else { return }
                        let missing = AppList.missing(tasks, confirmed: running.filter { !unread.contains($0.pid) })
                        guard before == forgotten else { continue }
                        // 最后一项返回期间另一块屏可能开始搬窗。已核实的结果和选项解锁一起提交。
                        progress.checked(missing: missing)
                        if unread.isEmpty && missing.isEmpty {
                            progress.windows = .ready
                            reorder = false
                            if progress.ready { WorkspaceClock.mark("目录完成") }
                        } else if !paused {
                            progress.windows = .partial
                        }
                        try? await Task.sleep(for: .seconds(Self.refreshInterval))
                        continue
                    }
                    let fresh = await windows.withWindowRows(tasks) { [weak self] task in
                        guard let self, !Task.isCancelled, forgotten == before else { return }
                        unread.insert(task.pid)
                        progress.failedReading(task.app)
                    }
                    guard !Task.isCancelled else { return }
                    // 紧跟着列表读，两边对得上；重启轮前面预读过一遍，这里补上列表扫描期间的变化
                    if locating {
                        located = await windows.spots()
                        guard !Task.isCancelled else { return }
                    }
                    spotsFirst = false
                    guard forgotten == before else { continue }
                    let missing = AppList.missing(tasks, confirmed: fresh)
                    progress.checked(missing: missing)
                    let missingIDs = Set(missing.map(\.pid))
                    if unread != missingIDs { unread = missingIDs }
                    if !unread.isEmpty { progress.windows = .partial }
                    let next = AppList.refreshed(fresh, shown: running, reorder: reorder, excluding: excluded, unavailable: missing)
                    if next != running { running = next }
                    if let located, locating, located != spots { spots = located }
                    reorder = false
                }
                try? await Task.sleep(for: .seconds(Self.refreshInterval))
            }
        }
    }

    private func restartRefreshing() {
        spotsFirst = true
        refreshing?.cancel()
        refreshing = nil
        startRefreshing()
    }

    private func stopRefreshing() {
        reorder = true
        spotsFirst = false
        refreshing?.cancel()
        refreshing = nil
        scanning?.cancel()
        scanning = nil
    }

    /// 一次远程结束：清空，在途的刷新结果作废，下次露出时显示「正在读取」，不拿上次的旧列表。需求不在这里清：各块屏的面板撤掉时各自 release，
    /// 电脑屏的资源库窗口跟着它的屏关掉时 release（这一刻它可能还没关完，需求还在就接着刷新，等它 release 再停）
    func reset() {
        forgotten += 1
        reorder = true
        running = []
        spots = [:]
        installed = []
        missingRoots = []
        index = InstallationIndex(priority: AppService.directories)
        unread = []
        progress = CatalogProgress()
        stopRefreshing()
        if !demand.isEmpty { startRefreshing() }
    }

    /// 退完了的 App、关上了的窗口：马上去掉，顺序不动（见 DeskSet.onGone）
    func forget(_ gone: DeskSet.Gone) {
        forgotten += 1
        switch gone {
        case .app(let pid):
            running.removeAll { $0.pid == pid }
        case .window(let key):
            guard let index = running.firstIndex(where: { $0.pid == key.pid }) else { return }
            running[index].windows.removeAll { $0.key == key }
        }
    }

    /// 在跑的这个 App（搜索结果里写它开着几个窗口）
    func running(_ app: AppInfo) -> RunningApp? { AppList.process(for: app, running: running) }

    /// 窗口所属的在跑 App，这个窗口排第一个、用列表里最新的样子（终端的标题跟着命令变）。
    /// 列表还没刷到它（刚打开的 App，正在放窗口时列表暂停）就用窗口自己带的补上
    func app(of window: WindowInfo) -> RunningApp {
        let found = running.first { $0.pid == window.key.pid }
        let windows = found?.windows ?? []
        let latest = windows.first { $0.key == window.key } ?? window
        return RunningApp(pid: window.key.pid,
                          app: found?.app ?? AppInfo(bundleID: window.bundleID ?? "", name: window.app, path: nil),
                          windows: [latest] + windows.filter { $0.key != window.key })
    }

    func icon(for app: AppInfo) -> NSImage {
        if let cached = icons[app.bundleID] { return cached }
        let icon = AppService.icon(for: app)
        icons[app.bundleID] = icon
        return icon
    }

    /// 窗口所属 App 的图标
    func icon(for window: WindowInfo) -> NSImage { icon(for: app(of: window).app) }

    private struct Demand {
        var busy: Bool
        var spots: Bool
    }
}
