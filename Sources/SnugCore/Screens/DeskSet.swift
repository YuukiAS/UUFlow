// 多块屏的总管：要哪些屏（setWishes）、各块屏上的动作、App 级的动作，都排进同一条队（SerialLane），
// 屏的增删和窗口的挪动不会交错，也不会两块屏抢着挪同一个窗口。
// - 屏：先给要撤的屏清场（屏上放着的窗口按账放回），再交给 ScreenSet 做差量，最后给新屏建 Desk
// - 带屏号的意图转给那块屏的 Desk；窗口放在别的屏上时先从那块屏转过来（原位记录跟着窗口走，中间不还原一次）
// - App 级的动作在这里：打开、新建窗口时等新窗口出来再放；退出 App 前先把它在所有屏上的窗口放回原位；
//   退出 App、关窗口的请求发出之后不占着队等结果（Electron 类 App 退出要五六秒，「要存储吗」要等人回答），
//   另起一个盯着，期间别的动作照做；盯到对话框时再排进队把它放上发起的那块屏
// - 共用的账：字号簿、留下的账（DeskEnvironment）；启动时按各屏的还原账还原（recover），等窗口回来再还（checkReturns）
import CoreGraphics
import Foundation

@MainActor
public final class DeskSet {
    public struct State: Equatable, Sendable {
        /// 要的每块屏上的状态
        public var desks: [ScreenID: Desk.State] = [:]
        /// 已经请它退出、还在等它退完的 App（进程号）。每块屏的 App 资源库都显示
        public var quitting: Set<Int32> = []
        /// 已经请它关掉、还在等它关上的窗口
        public var closing: Set<WindowKey> = []
        /// 在手机上退出了的屏：这次远程不再加（见 dismissScreen）
        public var dismissed: Set<ScreenID> = []
        public fileprivate(set) var action: WindowAction?
        public var clearing = false
        public var suspended = false
        /// 遮挡只作废操作。清场才丢弃同一逻辑屏上的搜索草稿。
        public fileprivate(set) var pickerGeneration = 0
        /// 屏幕实际下线前，先从资源库撤下已不再需要的目标。
        public fileprivate(set) var retiring: Set<ScreenID> = []
        /// 暂时读不到屏号时，不能把已知的异屏状态改成可操作。
        public fileprivate(set) var reportedStream: DisplayID?
        fileprivate var needsStreamConfirmation = false

        package func showsLibrary(on id: ScreenID) -> Bool {
            guard let desk = desks[id], desk.listVisible else { return false }
            // 只在预览期间移开资源库，不改操作来源。取消、到期或保留后仍回到原列表。
            if let action, action.screen == id, case .preview = action.stage,
               let key = action.window?.key, key == desk.placed?.window.key { return false }
            return true
        }

        public func matchesStream(_ surface: DisplayID?) -> Bool {
            !needsStreamConfirmation && (reportedStream == nil || reportedStream == surface)
        }

        public init() {}
        package init(rendering action: WindowAction) { self.action = action }
    }

    /// 盯着的 App 退完了、窗口关上了
    public enum Gone: Equatable, Sendable {
        case app(Int32)
        case window(WindowKey)
    }

    /// 屏幕配置一变，过这么久再检查一次（等系统折腾完）
    static let recheckDelay: TimeInterval = 1.5
    /// 等新窗口出来时隔多久问一次（实测一次不到 1 毫秒）
    static let windowPoll: TimeInterval = 0.1
    /// 冷启动最多等多久出窗口（实测 ChatGPT 6.6 秒，更重的 App 更慢）；唤回、新建窗口实测都在 0.3 秒内，等 10 秒
    static let launchWait: TimeInterval = 30
    static let windowWait: TimeInterval = 10
    /// 最多等多久才算没动静：退出给强制退出（实测 Electron 类 App 退出要五六秒），关窗口提示无响应
    static let quitWait: TimeInterval = 10
    static let closeWait: TimeInterval = 5
    /// 给了强制退出以后再看这么久、隔 stalledPoll 看一次：它自己退了（大型 App 退出要十几秒），提示就撤掉
    static let stalledFollow: TimeInterval = 60
    static let stalledPoll: TimeInterval = 1

    public private(set) var state = State() {
        didSet { if state != oldValue { onChange?(state) } }
    }
    public var onChange: ((State) -> Void)?
    /// 确认 App 退完、窗口关上的那一刻，在撤掉「正在退出 / 正在关闭」之前：数据源据此马上去掉它，
    /// 不然要等下一轮刷新，卡片会以原样闪回一下
    public var onGone: ((Gone) -> Void)?
    /// 即将加屏、撤屏，或把被拨动的别的屏设回去：会话层据此暂缓断开判定（屏幕一变，远控的信号会抖一下，UU 实测）
    public var onTopologyChange: (() -> Void)? {
        get { screens.onTopologyChange }
        set { screens.onTopologyChange = newValue }
    }

    private let screens: ScreenSet
    private let env: DeskEnvironment
    private let lane = SerialLane()
    private var windows: any WindowControl { env.windows }
    private var apps: any AppControl { env.apps }
    private var timeline: any Timeline { env.timeline }
    /// 要的屏（扣掉在手机上退出了的），按屏幕列表的顺序
    private var wishes: [ScreenWish] = []
    private var desks: [ScreenID: Desk] = [:]
    private var recheckGeneration = 0
    private var workspaceGeneration = 0
    private struct Workspace: Equatable {
        let owner: String
        let controller: String
        let id: ScreenID
    }
    private var workspace: Workspace?
    private struct Computer: Equatable {
        let identity: Workspace
        let wish: ScreenWish
    }
    private var computer: Computer?
    private var missingSince: TimeInterval?
    private struct Suspension {
        var since: TimeInterval
        var confirmed = false
        var snapshot: Desk.Snapshot
    }
    private var suspended: Suspension?
    private var streamRevision = 0
    public var touchInterruptionAge: TimeInterval? {
        guard workspace != nil else { return nil }
        guard let suspended, !suspended.confirmed else { return 0 }
        return timeline.now - suspended.since
    }
    public var onSnapshot: (() -> Void)? {
        get { screens.onSnapshot }
        set { screens.onSnapshot = newValue }
    }
    public var onWorkspaceChange: (() -> Void)?
    /// 选择和真正执行之间可能隔着还原过程，执行时再向宿主确认权限。
    public var mayOperate: () -> Bool = { true }
    private var pendingRecheck: Task<Void, Never>?
    /// 盯着退出、关窗请求的结果
    private let watcher: RequestWatcher
    private var pendingAction: PendingAction?
    private var promptReturns: [UUID: (PendingAction, WindowPermit)] = [:]
    private var stalled: [Int32: WindowPermit] = [:]
    public var rememberSize: (String, ScreenID, TouchSize?) -> Bool = { _, _, _ in false }
    public var onWindowTool: ((WindowAction, WindowAction.Tool) -> Void)?
    public var mayRequestAction: (DisplayID) -> Bool = { _ in true }
    /// 在手机上退出、换了型号时马上排上的号（见 Desk.Ticket），轮到 reconcile 时开始、撤完换完收掉
    private var dismissTickets: [ScreenID: Desk.Ticket] = [:]
    private var reshapeTickets: [ScreenID: Desk.Ticket] = [:]

    public init(displays: any VirtualDisplays, windows: any WindowControl, apps: any AppControl, arrangement: any DisplayArrangement,
                timeline: any Timeline = SystemTimeline(), paths: SnugPaths, defaultZoom: Int = 2) {
        screens = ScreenSet(displays: displays, windows: windows, arrangement: arrangement, timeline: timeline, lane: lane)
        watcher = RequestWatcher(windows: windows, timeline: timeline)
        env = DeskEnvironment(windows: windows, apps: apps, timeline: timeline, screens: screens,
                              paths: paths, defaultZoom: defaultZoom)
        // 弱引用：ScreenSet 的重试排在计时上，可能比 DeskSet 活得久
        env.liveDesks = { [weak self] in self.map { Array($0.desks.values) } ?? [] }
        screens.placedWindows = { [weak self] in Set(self?.desks.values.flatMap(\.ownedKeys) ?? []) }
        screens.isCurrent = { [weak self] plan in self?.wishes == plan }
        screens.canClaim = { [weak self] in self?.state.suspended == false }
        screens.deferComputer = { [weak self] in
            guard let self, computer != nil else { return }
            resetComputer()
            setWishes([])
        }
        screens.onRestoreMiss = { [weak self] failed in
            guard let self else { return }
            for desk in desks.values where desk.state.preparing { desk.preserveHome(failed) }
        }
        screens.onSurface = { [weak self] id, display, fit in
            guard let desk = self?.desks[id], desk.wanted, !desk.invalidated else { return }
            desk.prepareSurface(display, fit: fit)
        }
        screens.onChange = { [weak self] in self?.syncScreens() }
    }

    /// 旧屏离线可能晚于新屏上线。此时仍可改选，直到原位恢复后才放行。
    private func syncScreens() {
        for (id, desk) in desks {
            let next = screens.states[id] ?? .off
            let preparing = desk.state.preparing
            if preparing && next.display != nil && screens.awaitingRetirement { continue }
            let surface = desk.state.surface
            desk.screenChanged(next)
            guard preparing, next.display != nil, desk.state.pendingPick != nil else { continue }
            let generation = workspaceGeneration
            lane.run {
                guard self.workspaceGeneration == generation, self.desks[id] === desk,
                      let pending = desk.state.pendingPick else { return }
                let original = desk.takePendingHome()
                desk.stage(nil)
                guard desk.state.display == surface, desk.state.listVisible else { return }
                await self.execute(pending, on: desk, original: original)
            }
        }
        scheduleResume()
    }

    // MARK: 要哪些屏

    /// 此刻要哪些屏（ScreenPlan 的结论）。变了才动：新的建出来，不要的先放回窗口再撤，型号变了的在线换比例。
    /// 不再要的屏不再算在手机上退出过：下次要时照常加
    public func setWishes(_ incoming: [ScreenWish], preservingDismissals: Bool = false) {
        // 临时旁路仍撤屏，但同一次远程里用户的退出意图不随 AX 空读消失。
        if !preservingDismissals { state.dismissed.formIntersection(Set(incoming.map(\.id))) }
        let next = incoming.filter { !state.dismissed.contains($0.id) }
        guard next != wishes else { return }
        if let pendingAction, next.first(where: { $0.id == pendingAction.screen }) != wishes.first(where: { $0.id == pendingAction.screen }) { clearAction() }
        let previous = wishes
        wishes = next
        let ids = Set(next.map(\.id))
        state.retiring = Set(desks.keys).subtracting(ids)
        for (id, desk) in desks where !ids.contains(id) { desk.wanted = false }
        for wish in next {
            if let desk = desks[wish.id] {
                desk.behavior = wish.behavior
                desk.wanted = true
                // 换了型号：闲着就马上盖上「正在调整」；别的动作在做时不冲掉它的状态，轮到换比例时再设
                if let old = previous.first(where: { $0.id == wish.id }), old.fit != wish.fit, desk.state.work == nil, desk.state.display != nil {
                    reshapeTickets[wish.id] = desk.begin(.reshaping)
                }
            } else {
                addDesk(for: wish)
            }
        }
        lane.run { await self.reconcile() }
    }

    /// 在手机上退出了某块屏：放回窗口、撤掉这块屏，直到不再要它之前都不再加（这次远程结束、关了开关）。
    /// 没接显示器的 Mac 上，Snug 的屏一出现系统就撤掉自己的默认屏，远控里没有别的屏可切，靠它回到原来的画面（issue #8）。
    /// 远程刚结束、屏还没撤完时点的不算：不然会挡掉下一次远程的屏
    public func dismissScreen(_ id: ScreenID) {
        guard let desk = desks[id], desk.wanted else { return }
        state.retiring.insert(id)
        state.dismissed.insert(id)
        wishes.removeAll { $0.id == id }
        desk.wanted = false
        Log.info("在手机上退出了屏（\(id)）：放回窗口、撤屏，这次远程不再加")
        dismissTickets[id] = desk.begin(.dismissing)
        lane.run { await self.reconcile() }
    }

    private func addDesk(for wish: ScreenWish) {
        let desk = Desk(id: wish.id, behavior: wish.behavior, env: env)
        desk.onChange = { [weak self, weak desk] in
            guard let self, let desk, desks[desk.id] === desk else { return }
            state.desks[desk.id] = desk.state
        }
        desks[wish.id] = desk
        desk.screenChanged(screens.states[wish.id] ?? .off)
        state.desks[wish.id] = desk.state
    }

    /// 在队里按此刻的 wishes 对一遍：要撤的屏先清场，再交给 ScreenSet 建撤、换比例，最后收掉不要的 Desk
    private func reconcile() async {
        let target = wishes
        let ids = Set(target.map(\.id))
        let mainBefore = screens.mainScreen
        // 设了主屏的那块要撤（或不再当主屏）：先设回原主屏，跟过去的窗口回去了，剩下的才清场
        await screens.releaseMain(keeping: target)
        let leaving = desks.values.filter { !ids.contains($0.id) && screens.display($0.id) != nil }
        // 在手机上退出的那块：「正在退出」一直显示到撤完（Desk 收掉，或又被要回来时在下面收号）
        var busy: [Desk] = []
        var beforeRetire: ((DisplayID) async -> Bool)?
        for desk in leaving {
            if let ticket = dismissTickets.removeValue(forKey: desk.id) {
                desk.start(ticket)
                busy.append(desk)
            }
            guard target == wishes else { break }
            // 电脑仍在线时，先等快照和最短在线期结束，再决定是否需要搬走这一屏的窗口。
            if target.isEmpty, leaving.count == 1, mainBefore == nil, screens.isRemote, !desk.behavior.touch {
                beforeRetire = { [self] display in
                    guard desk.state.display == display else { return false }
                    let hadWindows = !desk.state.brought.isEmpty || !desk.ownedKeys.isEmpty
                    await desk.vacate()
                    guard target == wishes else { return false }
                    let moved = await clear(desk.id)
                    return hadWindows || moved
                }
            } else {
                await desk.vacate()
                if target == wishes { _ = await clear(desk.id) }
            }
        }
        for wish in target where screens.display(wish.id) != nil && screens.fit(wish.id) != wish.fit {
            guard let desk = desks[wish.id] else { continue }
            if let ticket = reshapeTickets.removeValue(forKey: wish.id) { desk.start(ticket) } else { desk.start(.reshaping) }
            busy.append(desk)
        }
        // 排了号又用不着了：退出时屏已经不在、换比例前又改回了原来的型号
        for (id, ticket) in dismissTickets.merging(reshapeTickets, uniquingKeysWith: { first, _ in first }) { desks[id]?.cancel(ticket) }
        dismissTickets = [:]
        reshapeTickets = [:]
        let reshaped = await screens.apply(target, beforeRetire: beforeRetire)
        // 收 Desk 按「此刻」要不要判断，不按开头拷下的 target：撤屏途中（清场、等最短在线时间、等系统摆好）
        // setWishes 可能又把这块屏要了回来，它看 Desk 还在就不再建，这里删了，下一轮建出来的屏就没有 Desk
        let wanted = Set(wishes.map(\.id))
        for id in desks.keys where !wanted.contains(id) && screens.states[id] == nil {
            desks[id] = nil
            state.desks[id] = nil
            state.retiring.remove(id)
        }
        for (id, ok) in reshaped { await desks[id]?.reshaped(ok) }
        // 换了主屏（设、取消、换一块）：系统互换窗口时把留着的屏上的窗口换走了，挪回来
        if screens.mainScreen != mainBefore {
            for desk in orderedDesks where desk.wanted { await desk.reclaimSwapped() }
        }
        for desk in busy { desk.end() }
        if desks.isEmpty { forgetSession() }
    }

    /// 撤屏前清场（docs/how-it-works.md「Snug 的屏」）：Snug 放上去的已经按账放回，屏上剩下的（用户在这块屏上直接开的、
    /// 设主屏时跟过来的）挪到主屏，居中、大小不超过主屏。不挪的话，撤屏后它们停在所有屏的范围之外，系统不挪回来（实测）。
    /// 设回原主屏没成功时，主屏还是要撤的这块：挪到原来的主屏上，撤掉后系统把它摆回主屏，窗口跟着走
    private func clear(_ id: ScreenID) async -> Bool {
        guard let bounds = screens.bounds(id), var main = screens.mainArea() else { return false }
        if main.intersects(bounds), let home = screens.homeMainArea() { main = home }
        let stranded = await windows.windows(in: bounds)
        guard !stranded.isEmpty, desks[id]?.wanted == false else { return false }
        guard !main.intersects(bounds) else {
            Log.warn("撤屏（\(id)）前屏上还有 \(stranded.count) 个窗口，主屏就是这块、找不到原来的主屏，挪不走")
            return false
        }
        for (key, frame) in stranded.sorted(by: { ($0.key.pid, $0.key.id) < ($1.key.pid, $1.key.id) }) {
            guard desks[id]?.wanted == false else { return false }
            let target = main.centered(frame.size)
            if await windows.move(key, to: target) == nil { Log.warn("撤屏前挪不走 pid \(key.pid) 的窗口 \(key.id)（\(frame.short)）") }
        }
        Log.info("撤屏（\(id)）前把屏上剩下的 \(stranded.count) 个窗口挪到主屏")
        return true
    }

    // MARK: 屏上的意图

    /// 准备期只留最后一次选择。还原结束再与普通点选走同一条执行路径。
    private func pick(_ choice: Desk.Pick, on id: ScreenID) {
        guard let desk = desks[id], !desk.invalidated, desk.wanted, !state.suspended, !state.clearing,
              state.matchesStream(desk.state.surface), mayOperate() else { return }
        if case .window(let window) = choice {
            guard !state.quitting.contains(window.key.pid), !state.closing.contains(window.key) else { return }
            WorkspaceClock.mark("首次选择窗口")
        }
        if pendingAction?.screen == id { clearAction() }
        let generation = workspaceGeneration
        let surface = desk.state.surface
        if desk.state.preparing {
            desk.stage(choice)
            WorkspaceClock.mark("准备期间已选")
        } else {
            desk.stage(nil)
            let ticket = desk.begin(choice.work)
            let revision = streamRevision
            lane.run {
                guard self.workspaceGeneration == generation, self.desks[id] === desk,
                      surface == nil || desk.state.display == surface,
                      self.streamRevision == revision else { return desk.cancel(ticket) }
                await self.execute(choice, on: desk, ticket: ticket)
            }
        }
    }

    private func execute(_ choice: Desk.Pick, on desk: Desk, ticket: Desk.Ticket? = nil,
                         original: CGRect? = nil, newWindowIn: Int32? = nil) async {
        let generation = workspaceGeneration
        let revision = streamRevision
        let display = desk.state.display
        // 读窗口和应用列表会让出主线程。期间即使切走又切回，也不得继续旧请求。
        let valid = {
            guard self.workspaceGeneration == generation, desk.wanted, !desk.invalidated,
                  !self.state.suspended, !self.state.clearing, self.mayOperate() else { return false }
            if case .window(let window) = choice,
               self.state.quitting.contains(window.key.pid) || self.state.closing.contains(window.key) { return false }
            return self.streamRevision == revision && desk.state.display == display && self.state.matchesStream(display)
        }
        guard valid() else {
            if let ticket { desk.cancel(ticket) }
            return
        }
        WorkspaceClock.mark("开始执行选择")
        await desk.performPick(choice.work, ticket: ticket, original: original, whileValid: valid) {
            switch choice {
            case .window(let window):
                // 原应用的提示已经结束后，用户的新选择优先于上次未能归还的重试。
                let returns = self.promptReturns.values.map(\.0).filter { $0.screen == desk.id }
                if returns.contains(where: { $0.prompts.contains(window.key) }) {
                    guard await self.windows.askingWindow(of: window.key.pid) == nil, valid() else { return }
                    desk.takeOverPrompt(window.key)
                }
                await self.place(window, on: desk)
                guard valid(), desk.placedWindow == window.key, !desk.state.listVisible, desk.state.notice == nil else { return }
                for pending in returns {
                    pending.prompts.remove(window.key)
                    pending.userSelected = true
                }
            case .app(let app): await self.openWindow(of: app, newWindowIn: newWindowIn, on: desk)
            }
        }
    }

    public func cancelPick(on id: ScreenID) { desks[id]?.stage(nil) }

    public func pull(_ window: WindowInfo, on id: ScreenID) { pick(.window(window), on: id) }

    /// 跨屏的那一段在这里：窗口正放在别的屏上，转到手机、平板屏是原位记录跟着走（中间不还原一次）；
    /// 转到电脑屏先在原来那块屏上放回原位、缩回字号（电脑屏不调字号）。从电脑屏转走，原位记录同样跟着走。
    /// 这块屏上怎么放归 Desk.place
    private func place(_ window: WindowInfo, on desk: Desk, zoom: Bool = true) async {
        if let lender = desks.values.first(where: { $0 !== desk && $0.state.brought.contains(window.key) }),
           let record = lender.broughtRecord(of: window.key) {
            Log.info("\(window.label) 从电脑屏（\(lender.id)）转到屏（\(desk.id)），原位记录跟着走")
            return await desk.place(window, zoom: zoom, from: Desk.Handover(record: record, release: { lender.release(window.key) }))
        }
        guard let from = holder(of: window.key), from !== desk else { return await desk.place(window, zoom: zoom) }
        guard desk.readyDisplay(for: "把 \(window.label) 转过来") != nil else { return desk.setNotice(.screenNotReady) }
        guard desk.behavior.touch else {
            guard await from.returnWindow(window.key, restoringState: false) else { return desk.setNotice(.windowUnresponsive(app: window.app)) }
            await from.matchWidth()
            return await desk.place(window, zoom: zoom)
        }
        guard let record = from.record(for: window.key) else { return }
        Log.info("\(window.label) 从屏（\(from.id)）转到屏（\(desk.id)），原位记录跟着走")
        await desk.place(window, zoom: zoom, from: Desk.Handover(record: record, release: { from.handOver(window.key) }))
        // 还认着就是没接住（接手的屏写账之前哪一步没成），窗口原样留在这边
        if from.record(for: window.key) == nil { await from.transferred(window.key) }
    }

    /// 放着这个窗口的屏
    private func holder(of window: WindowKey) -> Desk? {
        desks.values.first { $0.record(for: window) != nil }
    }

    /// 打开 App，等它的新窗口出来放上这块屏：没在跑就启动，在跑但没窗口就唤回（点在跑且有窗口的 App 是 pull，见 AppList.action）
    public func open(_ app: AppInfo, on id: ScreenID) { pick(.app(app), on: id) }

    /// 给在跑的 App 新建一个窗口（菜单里的 ⌘N），放上这块屏：从出现起就是屏的宽度，终端不会因为尺寸剧变重排
    public func newWindow(_ app: RunningApp, on id: ScreenID) {
        guard desks[id]?.state.preparing != true else { return }
        guard !state.suspended, !state.clearing, !state.quitting.contains(app.pid) else { return Log.info("\(app.app.name) 正在退出，不新建窗口") }
        guard let desk = desks[id], !desk.invalidated else { return }
        let ticket = desk.begin(.opening(app.app))
        let generation = workspaceGeneration
        let revision = streamRevision
        lane.run {
            guard self.workspaceGeneration == generation, self.desks[id] === desk,
                  self.streamRevision == revision else { return desk.cancel(ticket) }
            await self.execute(.app(app.app), on: desk, ticket: ticket, newWindowIn: app.pid)
        }
    }

    /// 关掉这块屏上的提示（「稍后」）。没退出的那个就不再盯了
    public func dismissNotice(on id: ScreenID) {
        guard let desk = desks[id] else { return }
        if case .quitStalled(_, let pid) = desk.state.notice { watcher.unwatch(.quit(pid)) }
        desk.setNotice(nil)
    }

    /// 身份变化必须跨过清场这一步。即使同一拍又指定同一块屏也不能合并。
    public func endWorkspace() {
        resetComputer()
        if workspace != nil { clearWorkspace() }
        workspace = nil
        suspended = nil
        state.reportedStream = nil
        state.needsStreamConfirmation = false
        state.suspended = false
    }

    private func invalidateComputerActions() {
        // 触屏清场已经作废了旧动作，不能再递增代次使正在排队的清场无法收尾。
        guard !state.clearing else { return }
        workspaceGeneration += 1
        forgetSession()
        onWorkspaceChange?()
    }

    private func resetComputer() {
        guard computer != nil else { return }
        if missingSince == nil { invalidateComputerActions() }
        computer = nil
        missingSince = nil
        // 撤屏是异步的。名称暂时读空时若同屏先恢复，仍须等同屏实读或明确结束会话。
        state.reportedStream = nil
        state.suspended = false
    }

    /// 电脑屏的建屏与主屏策略不跟随串流焦点。切屏只撤销旧窗口操作。
    private func observeComputerStream(_ display: DisplayID?, uncertain: DisplayID?) {
        guard let computer, let observed = display ?? uncertain else { return }
        let target = desks[computer.identity.id]?.state.display
        if observed != target {
            if !state.needsStreamConfirmation {
                streamRevision += 1
                onWorkspaceChange?()
            }
            state.needsStreamConfirmation = true
        } else if display != nil {
            state.needsStreamConfirmation = false
        }
        if let display { state.reportedStream = display }
    }

    /// 只暂缓撤掉已就绪的电脑屏。第一次读空就作废旧操作，不能用上次的设备名继续路由。
    private func holdComputer(owner: String?, config: AppConfig?) -> Bool {
        guard let computer, computer.identity.owner == owner, let config,
              ScreenPlan.wishes(config: config, remote: true, controllers: [computer.identity.controller],
                                 trusted: true) == [computer.wish],
              !state.clearing, !screens.awaitingRetirement, screens.isRemote,
              wishes == [computer.wish], desks.count == 1, let desk = desks[computer.identity.id],
              desk.wanted, !desk.invalidated, !desk.behavior.touch, let display = desk.state.display,
              screens.display(desk.id) == display, screens.fit(desk.id) == computer.wish.fit,
              !computer.wish.main || screens.mainScreen == desk.id || screens.deferredMain == desk.id else { return false }
        let now = timeline.now
        if let missingSince { return now - missingSince < ConnectionTracker.disconnectDebounce }
        missingSince = now
        state.suspended = true
        invalidateComputerActions()
        Log.info("电脑控制端暂未识别，暂停窗口操作，等下一次实读")
        return true
    }

    /// computerConfig 仅在连接和权限都有效时传入。旧绑定只用来否决保留，不能触发任何新操作。
    public func setSessionWishes(_ incoming: [ScreenWish], owner: String?, controllers: [String],
                                 streamedDisplay: DisplayID? = nil, unconfirmedDisplay: DisplayID? = nil,
                                 computerConfig: AppConfig? = nil) {
        if let pendingAction, pendingAction.display != streamedDisplay { clearAction() }
        if controllers.count != 1, incoming.isEmpty {
            observeComputerStream(nil, uncertain: streamedDisplay ?? unconfirmedDisplay)
            if controllers.isEmpty, holdComputer(owner: owner, config: computerConfig) { return }
        }
        if let owner, controllers.count == 1, let name = controllers.first, computerConfig != nil,
           incoming.count == 1, let wish = incoming.first, !wish.behavior.touch {
            let next = Computer(identity: Workspace(owner: owner, controller: name, id: wish.id), wish: wish)
            if workspace != nil { endWorkspace() }
            // 改名、调整临时主屏都不是换机，不能借此把最后一次异屏回报抹掉。
            if computer?.identity != next.identity { resetComputer() }
            else if computer?.wish != wish, missingSince == nil { invalidateComputerActions() }
            if screens.display(wish.id) == nil, computer == nil, !screens.canStartComputer() {
                setWishes([])
                return
            }
            computer = next
            observeComputerStream(streamedDisplay, uncertain: unconfirmedDisplay)
            missingSince = nil
            state.suspended = false
            if wish.main, wishes == incoming, screens.revisitMain(wish.id) {
                lane.runCoalesced("revisitMain") {
                    guard self.computer == next, !self.state.suspended, self.wishes == incoming else { return }
                    await self.reconcile()
                }
            }
            setWishes(incoming)
            return
        }
        resetComputer()
        guard controllers.count == 1, let owner, let name = controllers.first else {
            state.suspended = workspace != nil
            // 控制端名称和推流屏号来自独立采样。空读不能覆盖刚收到或之前已知的异屏证据。
            if let workspace, let display = streamedDisplay ?? unconfirmedDisplay,
               display != desks[workspace.id]?.state.surface {
                // 旧号可能在撤屏后被重用。未确认的屏号不能写成下一块屏的归属。
                state.needsStreamConfirmation = true
            }
            if !state.clearing, let workspace, suspended?.confirmed != false, let desk = desks[workspace.id], !desk.invalidated {
                workspaceGeneration += 1
                forgetSession()
                desk.cancelAutomaticSelection()
                suspended = Suspension(since: timeline.now, snapshot: suspended?.snapshot ?? desk.snapshot)
                onWorkspaceChange?()
            }
            if let age = touchInterruptionAge, age > SessionEpisode.touchReconnectWindow { endWorkspace() }
            setWishes([], preservingDismissals: true)
            return
        }
        guard let wish = incoming.first, wish.behavior.touch else {
            endWorkspace()
            setWishes(incoming)
            return
        }
        let identity = Workspace(owner: owner, controller: name, id: wish.id)
        if workspace != nil && (workspace != identity || (touchInterruptionAge ?? 0) > SessionEpisode.touchReconnectWindow) {
            endWorkspace()
        }
        // 已按时确认身份。重建屏幕和窗口的耗时不再消耗重连期限。
        suspended?.confirmed = true
        if let streamedDisplay {
            if let desk = desks[identity.id], desk.state.surface != streamedDisplay {
                streamRevision += 1
                desk.stage(nil)
            }
            state.reportedStream = streamedDisplay
            state.needsStreamConfirmation = false
        }
        state.suspended = suspended != nil
        let first = workspace != identity || desks[identity.id] == nil
        workspace = identity
        setWishes(incoming)
        if first {
            let rule = computerConfig?.binding(for: name)
            desks[identity.id]?.preferredSize = rule?.screen == identity.id ? rule?.touchSize : nil
        }
        scheduleResume()
    }

    /// 重连确认时屏可能还未建好。重试成功后再取走快照，恢复完成前保持遮挡。
    private func scheduleResume() {
        guard suspended?.confirmed == true, let identity = workspace, let display = screens.display(identity.id),
              desks[identity.id]?.wanted == true else { return }
        // 已明确串流到别的屏幕时，空读不能推翻错屏证据，也不能无限延长期限。
        if !state.matchesStream(display) {
            suspended?.confirmed = false
            desks[identity.id]?.cancelAutomaticSelection()
            return
        }
        let generation = workspaceGeneration
        lane.runCoalesced("resume-\(generation)") {
            guard self.workspace == identity, self.workspaceGeneration == generation,
                  let saved = self.suspended, saved.confirmed, let desk = self.desks[identity.id],
                  desk.wanted, !desk.invalidated, let display = desk.state.display,
                  self.state.matchesStream(display) else { return }
            await desk.resume(saved.snapshot)
            if self.workspaceGeneration == generation, self.suspended?.confirmed == true, desk.wanted,
               desk.state.display == display, self.state.matchesStream(display) {
                self.suspended = nil
                self.state.suspended = false
            }
        }
    }

    public func clearWorkspace() {
        state.pickerGeneration += 1
        onWorkspaceChange?()
        env.leftBehind.forgetReturns()
        workspaceGeneration += 1
        let generation = workspaceGeneration
        let old = desks.values.filter { $0.behavior.touch }
        state.clearing = true
        state.dismissed.removeAll()
        forgetSession()
        for desk in old { desk.invalidated = true }
        lane.run {
            for desk in old { await desk.vacate() }
            guard generation == self.workspaceGeneration else { return }
            for desk in old { desk.invalidated = false }
            self.state.clearing = false
        }
    }

    public func foldNavigation(_ folded: Bool, on id: ScreenID) {
        guard let desk = desks[id], desk.behavior.touch, !state.clearing else { return }
        lane.run { await desk.navigation(folded: folded, desktop: desk.state.desktop) }
    }

    public func setDesktop(_ enabled: Bool, on id: ScreenID) {
        if pendingAction?.screen == id { clearAction() }
        guard let desk = desks[id], desk.behavior.touch, !state.clearing else { return }
        lane.run { await desk.navigation(folded: desk.state.folded, desktop: enabled) }
    }

    public func showList(on id: ScreenID) {
        if pendingAction?.screen == id {
            guard state.action?.stage != .waiting, state.action?.stage != .sending else { return }
            clearAction()
        }
        guard let desk = desks[id] else { return }
        desk.showListNow()
        lane.run { await desk.matchWidth() }
    }

    /// 列表左上角的返回键：回到屏上的窗口。换档要一会儿，期间和放窗口一样显示「正在打开」、列表点不了
    public func returnToPlaced(on id: ScreenID) {
        guard let desk = desks[id], let placed = desk.state.placed else { return }
        pick(.window(placed.window), on: id)
    }

    /// 把屏上的窗口放回原位
    public func putBack(on id: ScreenID) {
        guard let desk = desks[id], desk.state.placed != nil else { return }
        let ticket = desk.begin(.puttingBack)
        lane.run { await desk.perform(ticket) { await desk.putBackPlaced() } }
    }

    /// 电脑屏资源库里的「还原」：把 Snug 挪过来的这个窗口放回原处
    public func putBack(_ window: WindowKey, on id: ScreenID) {
        guard let valid = actionCheck(on: id), let desk = desks[id],
              desk.state.brought.contains(window) else { return }
        let ticket = desk.begin(.puttingBack)
        lane.run {
            guard valid(), desk.state.brought.contains(window) else { return desk.cancel(ticket) }
            await desk.perform(ticket) { await desk.putBackBrought(window) }
        }
    }

    /// 字大 / 字小一级，并记到这个 App 名下。到了上下限什么都不做（界面上那个按钮已经点不了）
    public func zoom(by delta: Int, on id: ScreenID) {
        guard let desk = desks[id], let placed = desk.state.placed, placed.zoomable,
              (placed.zoom + delta).clamped(to: ZoomBook.range) != placed.zoom else { return }
        let ticket = desk.begin(.zooming)
        lane.run { await desk.perform(ticket) { await desk.zoom(by: delta) } }
    }

    /// 设置里改了默认级数：以它为准，各 App 记住的级数一起清掉（不然改了看起来不起作用）
    public func setDefaultZoom(_ steps: Int) {
        env.defaultZoom = steps
        guard !env.zoomBook.remembered.isEmpty else { return }
        env.zoomBook.forgetAll()
        env.saveZoomBook()
    }

    // MARK: App 级的动作

    /// 在队列外记住身份。撤屏后立即重加、串流切走后又切回，也不能放行原来的点击。
    private func actionCheck(on id: ScreenID) -> (@MainActor () -> Bool)? {
        guard let desk = desks[id], let display = desk.state.display else { return nil }
        let generation = workspaceGeneration
        let revision = streamRevision
        let check: @MainActor () -> Bool = { [weak self, weak desk] in
            guard let self, let desk, self.desks[id] === desk, desk.wanted, !desk.invalidated,
                  desk.state.display == display, !self.state.suspended, !self.state.clearing,
                  self.workspaceGeneration == generation, self.mayOperate() else { return false }
            return self.streamRevision == revision && self.state.matchesStream(display)
        }
        return check() ? check : nil
    }

    /// 退出 App（同 ⌘Q）。屏上放着它的窗口就先还原（App 退出时会记住窗口位置，不先放回下次就是屏那么窄），
    /// 放不回去就不退。请它退出后另起一个盯着：退完了就好；弹出「要存储吗」就把那个窗口放上发起的那块屏，在手机上就能选；
    /// 等满了还没退、也没有对话框，提示可以强制退出
    func quit(_ app: RunningApp, from id: ScreenID, permit: WindowPermit? = nil) {
        guard let valid = actionCheck(on: id), !state.closing.contains(where: { $0.pid == app.pid }), AppList.canQuit(app.app) else { return }
        guard !state.suspended, !state.clearing, !state.quitting.contains(app.pid) else { return }
        desks[id]?.setNotice(nil)
        state.quitting.insert(app.pid)
        let generation = workspaceGeneration
        lane.run {
            var watching = false
            defer {
                if !watching && generation == self.workspaceGeneration { self.state.quitting.remove(app.pid) }
                if !watching { self.finish(permit) }
            }
            guard valid(), await self.readyToSend(permit) else { return }
            for desk in self.desks.values where desk.ownedKeys.contains(where: { $0.pid == app.pid }) {
                guard valid() else { return }
                let window = desk.state.recent.first { $0.key.pid == app.pid }
                let restored: Bool
                if let permit {
                    var ok = true
                    for key in desk.ownedKeys where key.pid == app.pid {
                        guard self.stillSending(permit), await self.prepareClose(key, on: desk, permit: permit) else {
                            ok = false
                            break
                        }
                    }
                    restored = ok
                } else { restored = await desk.returnWindows(of: app.pid) }
                guard restored else {
                    Log.warn("\(window?.label ?? app.app.name) 放不回去，先不退出 \(app.app.name)")
                    self.desks[id]?.setNotice(.windowUnresponsive(app: window?.app ?? app.app.name))
                    return
                }
                await desk.matchWidth()
            }
            guard valid(), await self.readyToSend(permit, afterRestore: true) else { return }
            Log.info("请 \(app.app.name) 退出")
            guard await self.apps.quit(pid: app.pid, permit: permit) else {
                guard valid(), self.stillSending(permit) else { return }
                self.desks[id]?.setNotice(.windowUnresponsive(app: app.app.name))
                return
            }
            guard valid() else { return }
            watching = true
            self.watchQuit(app, from: id, permit: permit)
        }
    }

    /// 强制退出（提示里的按钮）：未存储的内容会丢
    func forceQuit(pid: Int32, app: String, from id: ScreenID, permit: WindowPermit? = nil) {
        guard let valid = actionCheck(on: id) else { return }
        desks[id]?.setNotice(nil)
        watcher.unwatch(.quit(pid))
        stalled[pid] = nil
        Log.warn("强制退出 \(app)（pid \(pid)）")
        lane.run {
            var watching = false
            defer { if !watching { self.finish(permit) } }
            guard valid(), await self.readyToSend(permit), await self.windows.askingWindow(of: pid) == nil,
                  valid(), self.stillSending(permit) else { return }
            if let permit {
                for desk in self.orderedDesks {
                    for key in desk.ownedKeys where key.pid == pid {
                        guard valid(), await self.prepareClose(key, on: desk, permit: permit) else { return }
                    }
                }
                guard await self.readyToSend(permit, afterRestore: true),
                      await self.windows.askingWindow(of: pid) == nil, valid(), self.stillSending(permit) else { return }
            }
            guard await self.apps.forceQuit(pid: pid, permit: permit) else {
                self.desks[id]?.setNotice(.windowUnresponsive(app: app))
                return
            }
            if let permit, valid(), self.stillSending(permit) {
                watching = true
                self.state.quitting.insert(pid)
                self.watchQuit(permit.action.app, from: id, permit: permit)
            }
        }
    }

    /// 关掉一个窗口（同点它的红色关闭按钮）。放在屏上的先还原位置和字号（App 会记住关掉的窗口在哪、多大，
    /// 不先放回，下次开出来就是屏那么窄），但不恢复全屏：马上就要关了。全屏的先退出全屏，
    /// 不然按关闭按钮没反应（实测 11-14，不论在不在当前桌面空间）。之后另起一个盯着，同退出：
    /// 关掉了就好；问「要存储吗」或「还有进程在跑」就把它放上发起的那块屏；等满了还在、也没在问，提示无响应
    func close(_ window: WindowInfo, from id: ScreenID, permit: WindowPermit? = nil) {
        guard let valid = actionCheck(on: id), !state.quitting.contains(window.key.pid) else { return }
        guard !state.suspended, !state.clearing, !state.closing.contains(window.key), !watcher.isWatching(.close(window.key)) else { return }
        desks[id]?.setNotice(nil)
        state.closing.insert(window.key)
        let generation = workspaceGeneration
        lane.run {
            var watching = false
            defer {
                if !watching && generation == self.workspaceGeneration { self.state.closing.remove(window.key) }
                if !watching { self.finish(permit) }
            }
            guard valid(), await self.readyToSend(permit) else { return }
            if let desk = self.holder(of: window.key) {
                let restored: Bool
                if let permit { restored = await self.prepareClose(window.key, on: desk, permit: permit) }
                else { restored = await desk.returnWindow(window.key, restoringState: false) }
                guard restored else {
                    Log.warn("\(window.label) 放不回去，先不关")
                    self.desks[id]?.setNotice(.windowUnresponsive(app: window.app))
                    return
                }
                await desk.matchWidth()
            }
            if let look = await self.windows.look(window.key), look.fullScreen {
                guard valid(), await self.readyToSend(permit, afterRestore: true) else { return }
                var temporary: Desk?
                if let permit, self.holder(of: window.key) == nil {
                    guard let desk = self.desks[id], self.windows.launchDate(pid: window.key.pid) == permit.original.launch,
                          desk.rememberFullScreen(window, look: look) else {
                        self.desks[id]?.setNotice(.recordUnwritable)
                        return
                    }
                    temporary = desk
                    self.pendingAction?.prompts.insert(window.key)
                }
                await self.windows.setFullScreen(window.key, false)
                guard let current = await self.windows.look(window.key), !current.fullScreen,
                      temporary?.rememberWindowedFrame(window.key, frame: current.frame) != false else {
                    self.desks[id]?.setNotice(.windowUnresponsive(app: window.app))
                    return
                }
            }
            // 飞书、微信点关闭只是把窗口藏起来：在屏上的窗口按完关闭不在屏上了，也算关上
            let wasShown = await self.windows.isShown(window.key)
            guard valid(), await self.readyToSend(permit, afterRestore: true) else { return }
            guard await self.windows.close(window.key, permit: permit) else {
                guard valid(), self.stillSending(permit) else { return }
                let notice = await self.env.unreachable(window)
                Log.warn("关不了 \(window.label)（\(Desk.reason(notice, gone: "已经关了"))）")
                self.desks[id]?.setNotice(notice)
                return
            }
            Log.info("关闭 \(window.label)")
            guard valid() else { return }
            watching = true
            self.watchClose(window, hides: wasShown, from: id, permit: permit)
        }
    }

    /// 手机上点了屏上那个窗口自己的关闭按钮（手势翻译拦下来的）：和在 App 资源库里关一样，先放回原位、缩回字号再关。
    /// 直接让它关，App 会把屏上的大小和字号存下来，下次开出来还是那样（issue #14）
    func closePlaced(window id: UInt32) {
        guard let desk = desks.values.first(where: { $0.placedWindow?.id == id }), let placed = desk.state.placed else { return }
        Log.info("手机上点了 \(placed.window.label) 的关闭按钮：先放回原位再关")
        close(placed.window, from: desk.id)
    }

    /// 打开 App（newWindowIn 给了就是给这个进程新建窗口），等它此刻在屏上、之前不在屏上的标准窗口出来，放上这块屏。
    /// 认「之前不在屏上」而不认新编号：唤回时 App 常常重新显示原来那个窗口，编号不变
    private func openWindow(of app: AppInfo, newWindowIn running: Int32?, on desk: Desk) async {
        let started = timeline.now
        guard desk.readyDisplay(for: "打开 \(app.name)") != nil else { return desk.setNotice(.screenNotReady) }
        // 点之前就在跑的那个进程（没在跑是 nil）：等的是它此刻之后才露出来的窗口
        guard !desk.invalidated else { return }
        let runningPid = if let running { running } else { await apps.pid(of: app) }
        if let runningPid, state.quitting.contains(runningPid) { return Log.info("\(app.name) 正在退出，不打开") }
        var before: Set<WindowKey> = []
        if let runningPid { before = Set(await windows.shownWindows(of: runningPid).map(\.key)) }
        // 异步读取期间控制端可能换手。发出不可撤回的打开请求前再核对。
        guard desk.stillSelected, desk.wanted, !desk.invalidated, !state.suspended, !state.clearing, mayOperate() else { return }
        let pid: Int32
        if let running {
            guard await apps.newWindow(pid: running) else {
                Log.warn("\(app.name) 菜单里没有「新建窗口」（或没响应），没法新建窗口")
                return desk.setNotice(.noNewWindow(app: app.name))
            }
            pid = running
        } else {
            guard let opened = await apps.open(app) else {
                Log.warn("打不开 \(app.name)（\(app.path ?? app.bundleID)）")
                return desk.setNotice(.openFailed(app: app.name), retry: app)
            }
            pid = opened
        }
        let wait = runningPid == nil ? Self.launchWait : Self.windowWait
        switch await awaitWindow(of: pid, excluding: before, within: wait, for: desk) {
        case .appeared(let window):
            let how = running != nil ? "新建窗口" : runningPid == nil ? "启动" : "唤回"
            Log.info("\(app.name) \(how)后 \(String(format: "%.1f", timeline.now - started))s 出现 \(window.label)，放上屏（\(desk.id)）")
            desk.advance(to: .placing(window))
            await place(window, on: desk)
        case .appQuit:
            Log.warn("\(app.name) 打开后又退出了，没有窗口")
            desk.setNotice(.openFailed(app: app.name), retry: app)
        case .timedOut:
            Log.warn("\(app.name) 打开了，但 \(Int(wait))s 内没有可显示的窗口")
            desk.setNotice(.noWindow(app: app.name), retry: app)
        case .abandoned:
            Log.info("不要这块屏了，不再等 \(app.name) 的窗口")
        }
    }

    private enum Awaited {
        case appeared(WindowInfo)
        /// App 中途退了（启动就崩、自己退了）
        case appQuit
        case timedOut
        /// 不要这块屏了（远程结束、Snug 退出）：排在后面的撤屏不能干等
        case abandoned
    }

    private func awaitWindow(of pid: Int32, excluding known: Set<WindowKey>, within seconds: TimeInterval, for desk: Desk) async -> Awaited {
        let deadline = timeline.now + seconds
        while desk.wanted && !desk.invalidated && desk.stillSelected {
            if let window = await windows.shownWindows(of: pid).first(where: { !known.contains($0.key) }) {
                return desk.stillSelected ? .appeared(window) : .abandoned
            }
            guard await apps.isRunning(pid: pid) else { return .appQuit }
            guard timeline.now < deadline else { return .timedOut }
            await timeline.sleep(Self.windowPoll)
        }
        return .abandoned
    }

    /// 盯着请它退出的 App：退完了就好；在问就放上发起的那块屏等人答，答了取消就不再盯；
    /// 等满了还没退、也没在问，提示可以强制退出，之后再低频看一阵：它自己退了，提示就撤掉
    private func watchQuit(_ app: RunningApp, from id: ScreenID, permit: WindowPermit?) {
        let generation = workspaceGeneration
        let request = RequestWatcher.Request.quit(app.pid)
        let token = UUID()
        let valid = waitForResult(request, token: token, permit: permit, on: id)
        watcher.watch(request, token: token) {
            defer {
                self.finish(permit)
                if generation == self.workspaceGeneration && self.watcher.owns(request, token) {
                    self.state.quitting.remove(app.pid)
                }
            }
            let answer = await self.watcher.awaitAnswer(from: app.pid, within: Self.quitWait, done: { await !self.apps.isRunning(pid: app.pid) },
                                                        valid: valid, observing: self.observeWait(permit, valid: valid),
            ask: self.asking(on: id, permit: permit, valid: valid))
            guard !Task.isCancelled, valid() else { return }
            switch answer {
            case .done:
                Log.info("\(app.app.name) 已退出")
                await self.completed(permit, valid: valid)
                if valid() { self.onGone?(.app(app.pid)) }
            case .canceled: Log.info("\(app.app.name) 没退出（对话框里点了取消）")
            case .stalled:
                Log.warn("\(app.app.name) 请它退出 \(Int(Self.quitWait))s 后还在，也没有对话框")
                let stalled = Desk.Notice.quitStalled(app: app.app.name, pid: app.pid)
                self.stalled[app.pid] = permit
                self.finish(permit)
                self.desks[id]?.setNotice(stalled)
                self.state.quitting.remove(app.pid)
                let until = self.timeline.now + Self.stalledFollow
                while !Task.isCancelled, self.timeline.now < until, await self.apps.isRunning(pid: app.pid) {
                    await self.timeline.sleep(Self.stalledPoll)
                }
                guard !Task.isCancelled, await !self.apps.isRunning(pid: app.pid), self.watcher.owns(request, token),
                      generation == self.workspaceGeneration else { return }
                if let permit {
                    guard self.stalled[app.pid] === permit else { return }
                    await self.lane.run { await self.settleLateExit(permit) }.value
                    guard self.stalled[app.pid] == nil else { return }
                }
                Log.info("\(app.app.name) 后来自己退出了")
                self.onGone?(.app(app.pid))
                if self.desks[id]?.state.notice == stalled { self.desks[id]?.setNotice(nil) }
            }
        }
    }

    /// 迟退实际生效后，原文稿不应再按“外部消失”匹配同尺寸的新文稿。
    private func settleLateExit(_ permit: WindowPermit) async {
        let pid = permit.action.app.pid
        guard stalled[pid] === permit, await !apps.isRunning(pid: pid) else { return }
        if let launch = windows.launchDate(pid: pid), launch != permit.original.launch { return }
        for desk in orderedDesks {
            for key in desk.ownedKeys where permit.original.keys.contains(key) {
                guard await windows.closed(key, hides: false) == true, await windows.closed(key, hides: false) == true,
                      stalled[pid] === permit, desks[desk.id] === desk else { return }
                await desk.completedClose(key)
            }
        }
        if stalled[pid] === permit { stalled[pid] = nil }
    }

    /// 盯着请它关掉的窗口，同退出；等满了还在、也没在问，提示无响应。
    /// hides：按关闭前它在屏上，那么不在屏上了（飞书、微信关成了隐藏）也算关上
    private func watchClose(_ window: WindowInfo, hides: Bool, from id: ScreenID, permit: WindowPermit?) {
        let generation = workspaceGeneration
        let request = RequestWatcher.Request.close(window.key)
        let token = UUID()
        let valid = waitForResult(request, token: token, permit: permit, on: id)
        watcher.watch(request, token: token) {
            defer {
                self.finish(permit)
                if generation == self.workspaceGeneration && self.watcher.owns(request, token) {
                    self.state.closing.remove(window.key)
                }
            }
            let observe = self.observeWait(permit, valid: valid)
            var previouslyClosed = false
            let answer = await self.watcher.awaitAnswer(from: window.key.pid, within: Self.closeWait, done: {
                let closed = await self.windows.closed(window.key, hides: hides) == true
                defer { previouslyClosed = closed }
                return closed && (permit == nil || previouslyClosed)
            }, valid: valid, observing: { asking in
                // 关闭后系统自然转向下一个窗口。只在连续两轮都看不见原窗时承认结果。
                if asking != nil { previouslyClosed = false }
                if previouslyClosed { return valid() }
                return await observe(asking)
            }, ask: self.asking(on: id, permit: permit, valid: valid))
            guard !Task.isCancelled, valid() else { return }
            switch answer {
            case .done:
                Log.info("\(window.label) 已关闭")
                await self.completed(permit, valid: valid)
                if valid() { self.onGone?(.window(window.key)) }
            case .canceled: Log.info("\(window.label) 没关（对话框里点了取消）")
            case .stalled:
                Log.warn("\(window.label) 请它关掉 \(Int(Self.closeWait))s 后还在，也没有对话框")
                self.desks[id]?.setNotice(.windowUnresponsive(app: window.app))
            }
        }
    }

    private func completed(_ permit: WindowPermit?, valid: @escaping @MainActor () -> Bool) async {
        guard let permit, let pending = pendingAction, pending.permit === permit else { return }
        await lane.run {
            guard valid(), self.pendingAction === pending else { return }
            let items = pending.prepared
            pending.prepared = []
            if let desk = self.desks[pending.screen] {
                for key in pending.prompts { await desk.completedClose(key) }
                pending.prompts = []
                if pending.showedPrompt {
                    pending.showedPrompt = false
                    await desk.restorePromptSelection(anchor: pending.anchor, list: pending.list)
                }
            }
            for item in items where self.desks[item.desk.id] === item.desk {
                await item.desk.completedClose(item.key)
            }
            for desk in self.orderedDesks where items.contains(where: { $0.desk === desk }) {
                guard valid() else { return }
                await desk.matchWidth()
            }
        }.value
    }

    /// 回报只负责核实现状。原生应用接手后不模拟保存，也不再次请求关闭。
    private func waitForResult(_ request: RequestWatcher.Request, token: UUID, permit: WindowPermit?,
                               on id: ScreenID) -> @MainActor () -> Bool {
        let valid = actionCheck(on: id)
        if let permit, pendingAction?.permit === permit { state.action = permit.action.next(.waiting) }
        let waiting = state.action?.id
        return { [weak self] in
            guard let self, self.watcher.owns(request, token), valid?() == true else { return false }
            guard let permit else { return true }
            guard self.pendingAction?.permit === permit, self.state.action?.id == waiting,
                  self.pendingAction.map({ self.mayRequestAction($0.display) }) == true else { return false }
            if let launch = self.windows.launchDate(pid: permit.action.app.pid) { return launch == permit.original.launch }
            return true
        }
    }

    /// 原生提示接手后仍核对每一次观察。失焦只撤销本次跟踪，不能重发请求或回答提示。
    private func observeWait(_ permit: WindowPermit?, valid: @escaping @MainActor () -> Bool)
        -> (WindowKey?) async -> Bool {
        { [self] asking in
            guard let permit else { return true }
            guard let pending = pendingAction, pending.permit === permit, valid() else { return false }
            guard let anchor = pending.anchor else { return true }
            guard let focus = await windows.focusedWindow() else {
                invalidate(pending)
                return false
            }
            if focus != anchor && focus != asking {
                guard let bounds = screens.bounds(pending.screen), let rect = await windows.frames(of: focus.pid)[focus],
                      !bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else {
                    invalidate(pending)
                    return false
                }
            }
            return valid()
        }
    }

    /// 询问可能在排队期间已经消失。再次确认是原来的询问才允许放置。
    private func asking(on id: ScreenID, permit: WindowPermit?,
                        valid: @escaping @MainActor () -> Bool) -> (WindowInfo) async -> Bool {
        { [self] window in
            guard !Task.isCancelled, valid() else { return false }
            var placed = false
            await lane.run {
                guard valid(), let desk = self.desks[id] else { return }
                if let permit {
                    if permit.action.stage == .close, window.key != permit.action.window?.key {
                        // 同进程的其它文稿也可能挂着询问，只接受本次发送后新增的唯一模态框。
                        guard let target = permit.action.window?.key, let sent = permit.sentScope,
                              sent.keys == [target], await self.windows.isOnlyModalDialog(window.key, for: target) else {
                            if valid() { desk.setNotice(.windowUnresponsive(app: permit.action.app.app.name)) }
                            return
                        }
                    }
                    guard self.windows.launchDate(pid: window.key.pid) == permit.original.launch,
                          await self.windows.askingWindow(of: window.key.pid)?.key == window.key,
                          valid() else { return }
                }
                if let permit, self.pendingAction?.permit === permit {
                    self.pendingAction?.showedPrompt = true
                    if self.holder(of: window.key) == nil { self.pendingAction?.prompts.insert(window.key) }
                }
                await desk.performPick(.placing(window), ticket: nil, original: nil, whileValid: valid) {
                    if let permit, let owner = self.holder(of: window.key), owner !== desk {
                        guard self.pendingAction?.permit === permit,
                              self.pendingAction?.prepared.contains(where: { $0.desk === owner && $0.key == window.key }) == true
                        else { return }
                        placed = await desk.presentBorrowedPrompt(window)
                        return
                    }
                    await self.place(window, on: desk, zoom: false)
                    placed = desk.placedWindow == window.key
                }
                placed = valid() && placed
            }.value
            return placed
        }
    }

    // MARK: 定期和屏幕变化

    /// 屏幕配置变了（插拔外接屏、系统改模式、Snug 自己换档、撤掉的屏真下线了）：过一会儿检查各块屏还是不是该用的那一档、
    /// 窗口还铺不铺满；撤屏没办完的接着办
    public func displaysChanged() {
        screens.displaysChanged()
        settleDisplays()
        guard desks.values.contains(where: { screens.display($0.id) != nil }) else { return }
        recheckGeneration += 1
        let generation = recheckGeneration
        pendingRecheck = Task {
            await timeline.sleep(Self.recheckDelay)
            guard generation == recheckGeneration else { return }
            lane.run {
                for desk in self.orderedDesks {
                    if let pending = self.pendingAction, pending.involves(desk),
                       pending.showedPrompt || !pending.prepared.isEmpty { continue }
                    if self.promptReturns.values.contains(where: { $0.0.involves(desk) }) { continue }
                    await desk.recheck()
                }
            }
        }
    }

    /// 定期调用：各块屏上的窗口被关掉了，就回到 App 资源库（见 Desk.verify）
    public func verifyAction() {
        guard let pendingAction else { return }
        if case .preview(_, let until) = state.action?.stage, timeline.now >= until { return clearAction() }
        if !pendingAction.valid() || !mayRequestAction(pendingAction.display) { return clearAction() }
        lane.runCoalesced("windowAction") { await self.refreshAction(pendingAction) }
    }

    private func isHandlingAction(on desk: Desk) -> Bool {
        pendingAction?.involves(desk) == true || promptReturns.values.contains { $0.0.involves(desk) }
    }

    public func verifyPlacement() {
        verifyAction()
        guard !promptReturns.isEmpty || desks.values.contains(where: \.needsVerify) else { return }
        lane.runCoalesced("verify") {
            for permit in Array(self.stalled.values) { await self.settleLateExit(permit) }
            for id in Array(self.promptReturns.keys) { await self.returnPrepared(id) }
            for desk in self.orderedDesks where desk.needsVerify {
                if self.isHandlingAction(on: desk) { continue }
                await desk.verify()
            }
        }
    }

    /// 远程在不在进行（会话层的结论）。远程结束后，远程中撤屏留下的永久配置要重写（settleDisplays）
    public func setRemote(_ on: Bool) {
        guard screens.setRemote(on), !on else { return }
        // 远程结束：设为主屏的那块常驻不撤（ScreenPlan），这次远程的事不带到下一次
        env.leftBehind.forgetReturns()
        lane.run { self.endSession() }
        settleDisplays()
    }

    /// 远程结束后还留着的屏（常驻的主屏）：屏上的窗口原样留着，下次连上接着用（主人定：设了主屏，
    /// 屏上的东西就不该变；取消设为主屏、撤这块屏时才放回）。只收掉这次远程的提示
    private func endSession() {
        for desk in desks.values { desk.setNotice(nil) }
        forgetSession()
    }

    /// 这次远程的提示、没盯完的退出和关窗不带到下一次（App 照样在退，只是不再盯）
    private func forgetSession() {
        clearAction()
        stalled = [:]
        promptReturns = [:]
        watcher.unwatchAll()
        state.quitting = []
        state.closing = []
    }

    /// 定期调用、屏幕配置一变也调用：撤屏后屏真下线了，就放回窗口、设回别的屏；远程中撤过屏的，
    /// 远程结束、原屏在线且醒着时把撤屏前记下的模式写回永久配置。没事可做时什么都不做
    public func settleDisplays() {
        guard screens.owesSettling else { return }
        lane.runCoalesced("settle") {
            let pending = self.screens.awaitingRetirement
            await self.screens.settleDisplays()
            if pending && !self.screens.awaitingRetirement {
                if self.desks.values.contains(where: { $0.state.preparing }) { WorkspaceClock.mark("屏幕布局已恢复") }
                self.syncScreens()
            }
        }
    }

    /// 有辅助功能权限后调用：上次 Snug 没来得及放回去的窗口，按还原账一笔一笔放回去（触屏一块屏一笔，电脑屏挪过来的窗口一个一笔，
    /// 盘上同一种格式，见 SnugPaths.broughtRecord）。账在队里轮到时才读，不会拿旧的放两遍。
    /// 2.5 及以前的还原账先挪成那块手机屏的账
    public func recover() {
        lane.run {
            let records = PlacedRecords(paths: self.env.paths)
            records.migrateLegacy()
            let owned = Set(self.desks.values.flatMap { $0.ownedKeys + Array($0.state.brought) })
            for id in records.screens() {
                if let key = RestoreRecord<PlacedRecord>(url: self.env.paths.placedRecord(for: id)).pending()?.window,
                   owned.contains(key) { continue }
                await (self.desks[id] ?? Desk(id: id, behavior: .touchScreen, env: self.env)).putBackLeftover()
            }
        }
    }

    /// 定期调用（和 verifyPlacement 同一拍）：刚在 Snug 之外没了的窗口，它的 App 换没换个新窗口（换了就接着放上来）；
    /// 留下的账的窗口回来没有（带着屏上的大小回来就还账）。没账可查时什么都不做
    public func checkReturns() {
        guard desks.values.contains(where: \.watchesReplacement) || !env.leftBehind.isEmpty,
              desks.values.allSatisfy({ $0.state.work == nil }) else { return }
        lane.runCoalesced("returns") {
            for desk in self.orderedDesks { await desk.followReplacement() }
            await self.takeBackReturned()
        }
    }

    /// 留下的账的窗口回来了（同一个 App 的窗口带着 Snug 铺成的大小出现）：还在远程、它就开在一块空着的 Snug 屏上，
    /// 接着放着（手机上关掉又重开）；否则放回原位，字号随窗口回来的一起缩回。一次只还一笔，还不成（App 没响应）下一拍再试
    private func takeBackReturned() async {
        await env.leftBehind.repayAppWideZoom()
        // 各屏还放着的、还原账上还欠着的窗口（放回时 App 卡住）归那本账还，别被别的账认走。
        // 屏撤了账还在（远程结束时 App 卡着）：按 placed/ 下的账算，不只看还在的屏
        let owed = PlacedRecords(paths: env.paths).screens().compactMap { RestoreRecord<PlacedRecord>(url: env.paths.placedRecord(for: $0)).pending()?.window }
        let skip = Set(desks.values.flatMap(\.ownedKeys) + owed)
        guard let back = await env.leftBehind.nextReturn(skip: skip) else { return }
        let center = CGPoint(x: back.frame.midX, y: back.frame.midY)
        // 屏在不等于还在远程：常驻的主屏远程结束后还在，这时回来的窗口放回原位
        if screens.isRemote, !state.clearing, !state.suspended, let id = screens.screen(at: center),
           env.leftBehind.canResume(back.owed, on: id), let desk = desks[id], desk.awaitsReturn, desk.behavior.touch {
            // 还在远程、回到了一块空着的 Snug 屏上：接着放（Desk.place 认得出这笔账，原位、字号接着用）
            await desk.placeOnItsOwn(back.window)
            return
        }
        await env.leftBehind.repay(back.owed, window: back.window, to: screens.currentFrame(back.owed.record.original), observed: back.frame)
    }

    /// 退出前：放回窗口、撤掉所有屏，做完才返回
    public func shutdown() async {
        resetComputer()
        wishes = []
        state.retiring = Set(desks.keys)
        for desk in desks.values { desk.wanted = false }
        await lane.run { await self.reconcile() }.value
    }

    /// 等排着的动作都做完，包括还没到点的重试和盯着的退出、关窗（测试用：真实时钟下最长要等 30 秒的重试）
    func idle() async {
        var retries: Set<Task<Void, Never>>
        repeat {
            retries = Set(screens.retries)
            await pendingRecheck?.value
            for retry in retries { await retry.value }
            for watch in watcher.running { await watch.value }
            await lane.drain()
        } while Set(screens.retries) != retries || !watcher.running.isEmpty
    }

    /// 按屏幕列表的顺序
    private var orderedDesks: [Desk] {
        wishes.compactMap { desks[$0.id] } + desks.values.filter { desk in !wishes.contains { $0.id == desk.id } }
    }
}

extension DeskSet {
    /// 每个请求只绑定一块已确认的触屏。记录原窗口，即使列表里的操作目标在另一块屏上。
    private final class PendingAction {
        let screen: ScreenID
        let display: DisplayID
        let anchor: WindowKey?
        let list: Bool
        let valid: @MainActor () -> Bool
        var scope: ApplicationWindows?
        var permit: WindowPermit?
        var originalWidth: Int?
        var prepared: [(desk: Desk, key: WindowKey, zoom: Int)] = []
        var prompts: Set<WindowKey> = []
        var showedPrompt = false
        var userSelected = false
        var missingAnchor = false

        @MainActor func involves(_ desk: Desk) -> Bool {
            screen == desk.id || prepared.contains { $0.desk === desk }
        }

        init(_ screen: ScreenID, display: DisplayID, desk: Desk.State, valid: @escaping @MainActor () -> Bool) {
            self.screen = screen
            self.display = display
            self.anchor = desk.placed?.window.key
            self.list = desk.listVisible
            self.valid = valid
        }
    }

    public func beginAction(_ stage: WindowAction.Stage, on screen: ScreenID,
                            window: WindowInfo? = nil, app: RunningApp? = nil) {
        guard pendingAction == nil, let desk = desks[screen]?.state, let display = desk.display,
              desk.behavior.touch, !desk.desktop, desk.work == nil, mayRequestAction(display),
              let valid = actionCheck(on: screen) else { return }
        let target: RunningApp
        if let app { target = app }
        else if let window, let bundle = window.bundleID {
            target = RunningApp(pid: window.key.pid, app: AppInfo(bundleID: bundle, name: window.app, path: nil), windows: [window])
        } else { return }
        guard !state.quitting.contains(target.pid), !state.closing.contains(where: { $0.pid == target.pid }),
              window == nil || window?.key.pid == target.pid,
              desk.listVisible || (window != nil && desk.placed?.window.key == window?.key) else { return }
        switch stage {
        case .menu, .close: guard window != nil else { return }
        case .quit: guard AppList.canQuit(target.app) else { return }
        case .force:
            guard AppList.canQuit(target.app), desk.notice == .quitStalled(app: target.app.name, pid: target.pid),
                  stalled[target.pid]?.action.app == target else { return }
        default: return
        }
        guard let launch = windows.launchDate(pid: target.pid) else { return }
        let action = WindowAction(screen: screen, stage: stage, window: window, app: target)
        let pending = PendingAction(screen, display: display, desk: desk, valid: valid)
        pendingAction = pending
        state.action = action.next(.checking)
        lane.run {
            guard self.pendingAction === pending else { return }
            let scope = await self.windows.actionScope(pid: target.pid)
            guard self.pendingAction === pending else { return }
            guard let scope, scope.launch == launch, scope.bundle == target.app.bundleID,
                  stage != .force || self.stalled[target.pid]?.sentScope == scope,
                  await self.current(pending, action: action, scope: scope) else { return self.invalidate(pending) }
            if self.pendingAction === pending {
                pending.scope = scope
                self.state.action = WindowAction(screen: screen, stage: stage, window: window, app: target,
                                                 tabCount: window.flatMap { scope.tabCounts[$0.key] })
            }
        }
    }

    public func requestForceQuit(pid: Int32, on screen: ScreenID) {
        guard let prior = stalled[pid], prior.action.screen == screen else { return }
        beginAction(.force, on: screen, app: prior.action.app)
    }

    public func respond(to action: WindowAction, choosing next: WindowAction.Stage?) {
        guard let pending = pendingAction, state.action == action else { return }
        guard action.stage != .unavailable, action.stage != .sending else { return }
        guard let next else { return clearAction() }
        guard let scope = pending.scope else { return }
        if action.stage == .waitingForSave, next == .editing {
            guard action.canEditHere, !pending.list, let anchor = pending.anchor, anchor == action.window?.key,
                  pending.valid(), mayRequestAction(pending.display) else { return invalidate(pending) }
            // 解除遮挡前确认键盘焦点仍在这份文稿。其他屏的前台不接收本次保存。
            let checking = action.next(.checking)
            state.action = checking
            lane.run {
                guard self.pendingAction === pending, self.state.action == checking,
                      let permit = pending.permit,
                      let current = await self.windows.actionScope(pid: anchor.pid),
                      await self.current(pending, action: permit.action, scope: current, requireFocus: true),
                      self.state.action == checking else { return self.invalidate(pending) }
                self.state.action = action.next(.editing)
            }
            return
        }
        if action.stage == .sizes && next == .menu {
            state.action = action.next(.menu)
            return
        }
        if action.stage == .menu {
            guard next == .close || (next == .quit && AppList.canQuit(action.app.app)) else { return }
            state.action = action.next(next)
            return
        }
        guard next == .sending, [.close, .quit, .force].contains(action.stage),
              pending.valid(), mayRequestAction(pending.display),
              !state.quitting.contains(action.app.pid), !state.closing.contains(where: { $0.pid == action.app.pid })
        else { return invalidate(pending) }
        let permit = WindowPermit(action, scope, display: pending.display,
                                  anchor: pending.anchor, bounds: screens.bounds(pending.screen))
        pending.permit = permit
        let edited = permit.unsaved(in: scope)
        if !edited.isEmpty {
            // 整个应用退出时，有更改的可能是另一个屏幕上的文稿。
            let here = !pending.list && pending.anchor == action.window?.key
                && edited.count == 1 && edited.first == pending.anchor
            state.action = action.next(.waitingForSave, canEditHere: here)
            return
        }
        send(permit)
    }

    private func send(_ permit: WindowPermit) {
        let action = permit.action
        state.action = action.next(.sending)
        switch action.stage {
        case .quit: quit(action.app, from: action.screen, permit: permit)
        case .force: forceQuit(pid: action.app.pid, app: action.app.app.name, from: action.screen, permit: permit)
        case .close:
            if let window = action.window { close(window, from: action.screen, permit: permit) }
        default: break
        }
    }

    /// 跨屏焦点不覆盖原屏上的前台身份。读不到焦点、该屏改选或原窗口移走则撤销。
    private func current(_ pending: PendingAction, action: WindowAction, scope: ApplicationWindows,
                         afterRestore: Bool = false, requireFocus: Bool = false) async -> Bool {
        guard pendingAction === pending, pending.valid(), mayRequestAction(pending.display),
              let desk = desks[pending.screen], desk.state.work == nil, !desk.state.desktop,
              desk.state.listVisible == pending.list, desk.placedWindow == pending.anchor,
              WindowPermit(action, pending.scope ?? scope).matches(scope) else { return false }
        // 预览和编辑会揭开文稿。首尾任一次看到焦点离开，都不能再沿用原操作。
        let strict: Bool
        switch state.action?.stage {
        case .preview, .editing: strict = true
        default: strict = requireFocus
        }
        if let anchor = pending.anchor {
            guard let bounds = screens.bounds(pending.screen), let focus = await windows.focusedWindow(),
                  !strict || focus == anchor else { return false }
            let visible = await windows.windows(in: bounds)
            let moved = afterRestore && pending.prepared.contains { $0.key == anchor && $0.desk === desk }
            guard (moved || visible[anchor] != nil), bounds == screens.bounds(pending.screen) else { return false }
            if focus != anchor {
                guard let rect = await windows.frames(of: focus.pid)[focus],
                      !bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else { return false }
            }
        }
        if strict {
            guard let anchor = pending.anchor, await windows.focusedWindow() == anchor else { return false }
        }
        return pendingAction === pending && pending.valid() && mayRequestAction(pending.display)
            && desk.placedWindow == pending.anchor && desk.state.work == nil && desk.state.listVisible == pending.list
    }

    private func refreshAction(_ pending: PendingAction) async {
        guard pendingAction === pending, let action = state.action, action.stage != .sending,
              action.stage != .checking, action.stage != .waiting else { return }
        if action.stage == .unavailable {
            // 旧许可已经撤销。只确定工作区能否安全恢复，不再要求被撤销的作用范围重新出现。
            guard let desk = desks[pending.screen], pending.valid() else { return }
            if let anchor = pending.anchor {
                if await windows.closed(anchor, hides: false) == true {
                    guard state.action == action else { return }
                    guard pending.missingAnchor else { pending.missingAnchor = true; return }
                    await desk.completedClose(anchor)
                } else {
                    pending.missingAnchor = false
                    guard let focus = await windows.focusedWindow(), let bounds = screens.bounds(pending.screen) else { return }
                    if focus != anchor {
                        guard let frame = await windows.frames(of: focus.pid)[focus] else { return }
                        if bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                            if !desk.ownedKeys.contains(focus), await windows.askingWindow(of: action.app.pid)?.key != focus {
                                return
                            }
                        }
                    }
                }
            }
            if state.action == action && pending.valid() { clearAction() }
            return
        }
        let target = pending.permit?.action ?? action
        guard let scope = await windows.actionScope(pid: action.app.pid),
              await current(pending, action: target, scope: scope) else { return invalidate(pending) }
        guard state.action == action else { return }
        if action.stage == .waitingForSave || action.stage == .editing, let permit = pending.permit, permit.ready(scope) {
            send(permit)
        }
    }

    private func clearAction() {
        if let pendingAction {
            restoreSize(pendingAction)
            recoverPrepared(pendingAction)
        }
        pendingAction?.permit?.cancel()
        pendingAction = nil
        state.action = nil
    }

    private func invalidate(_ pending: PendingAction) {
        guard pendingAction === pending, let action = state.action, action.stage != .unavailable else { return }
        restoreSize(pending)
        recoverPrepared(pending)
        pending.permit?.cancel()
        pending.permit = nil
        state.action = action.next(.unavailable)
    }

    private func stillSending(_ permit: WindowPermit?) -> Bool {
        guard let permit else { return true }
        return pendingAction?.permit === permit && state.action?.stage == .sending
            && pendingAction.map { mayRequestAction($0.display) } == true
    }

    private func prepareClose(_ key: WindowKey, on desk: Desk, permit: WindowPermit) async -> Bool {
        guard let pending = pendingAction, stillSending(permit), permit.original.keys.contains(key),
              windows.launchDate(pid: key.pid) == permit.original.launch, let record = desk.record(for: key) else { return false }
        pending.prepared.append((desk, key, record.zoom))
        return await desk.prepareClose(key)
    }

    private func recoverPrepared(_ pending: PendingAction) {
        guard let permit = pending.permit, !pending.prepared.isEmpty || !pending.prompts.isEmpty || pending.showedPrompt else { return }
        // 先登记，再排队。即使队中已经有一次 verify，也不能把刚保存消失的窗口认成外部替换。
        let id = permit.action.id
        promptReturns[id] = (pending, permit)
        lane.run { await self.returnPrepared(id) }
    }

    /// 必须在同一轮串行任务中归还和销账。旧请求不会获得执行关闭或回答系统提示的权限。
    private func returnPrepared(_ id: UUID) async {
        guard let (pending, permit) = promptReturns[id] else { return }
        guard pending.valid() else { promptReturns[id] = nil; return }
        let authorized = {
            pending.valid() && self.mayRequestAction(pending.display) &&
                (self.pendingAction == nil || self.pendingAction === pending)
        }
        guard authorized(), let desk = desks[pending.screen] else { return }
        if pending.showedPrompt, await windows.askingWindow(of: permit.action.app.pid) != nil { return }
        guard authorized() else { return }
        let restore = pending.showedPrompt && !pending.userSelected && (desk.placedWindow == pending.anchor || desk.placedWindow.map { key in
            pending.prompts.contains(key) || pending.prepared.contains { $0.key == key }
        } == true)
        for key in pending.prompts where desk.ownedKeys.contains(key) {
            guard authorized() else { return }
            if await windows.closed(key, hides: false) == true, await windows.closed(key, hides: false) == true {
                guard authorized() else { return }
                await desk.completedClose(key)
            } else if windows.launchDate(pid: key.pid) == permit.original.launch, authorized(), await !desk.returnWindow(key) {
                desk.setNotice(.windowUnresponsive(app: permit.action.app.app.name))
                return
            }
            pending.prompts.remove(key)
        }
        if restore && authorized() {
            await desk.restorePromptSelection(anchor: pending.anchor, list: pending.list)
            pending.showedPrompt = false
        }
        for item in pending.prepared where self.desks[item.desk.id] === item.desk {
            guard authorized() else { return }
            if await windows.closed(item.key, hides: false) == true, await windows.closed(item.key, hides: false) == true {
                guard authorized() else { return }
                await item.desk.completedClose(item.key)
                continue
            }
            let valid = {
                authorized() && self.desks[item.desk.id] === item.desk &&
                    self.windows.launchDate(pid: item.key.pid) == permit.original.launch
            }
            guard valid() else { continue }
            guard await item.desk.resumeAfterClose(item.key, zoom: item.zoom, valid: valid) else {
                if valid() { item.desk.setNotice(.windowUnresponsive(app: permit.action.app.app.name)) }
                return
            }
            pending.prepared.removeAll { $0.key == item.key }
        }
        promptReturns[id] = nil
    }

    private func readyToSend(_ permit: WindowPermit?, afterRestore: Bool = false) async -> Bool {
        guard let permit else { return true }
        guard let pending = pendingAction, stillSending(permit) else { return false }
        guard let scope = await windows.actionScope(pid: permit.action.app.pid), permit.ready(scope),
              await current(pending, action: permit.action, scope: scope, afterRestore: afterRestore) else {
            invalidate(pending)
            return false
        }
        return stillSending(permit)
    }

    private func finish(_ permit: WindowPermit?) {
        if let permit, pendingAction?.permit === permit { clearAction() }
    }
}

extension DeskSet {
    public func tool(_ action: WindowAction, _ tool: WindowAction.Tool) {
        guard let pending = pendingAction, state.action == action else { return }
        switch (action.stage, tool) {
        case (.menu, .size):
            state.action = action.next(.sizes, currentWidth: screens.width(pending.screen))
            return
        case (.menu, .newWindow), (.menu, .siblings), (.menu, .screenshot), (.menu, .zoom),
             (.sizes, .trySize), (.sizes, .automatic), (.preview, .keep):
            break
        default: return
        }
        let checking = action.next(.adjusting)
        state.action = checking
        lane.run {
            guard self.pendingAction === pending, self.state.action == checking,
                  let desk = self.desks[pending.screen], let key = action.window?.key,
                  let scope = await self.windows.actionScope(pid: key.pid),
                  await self.current(pending, action: action, scope: scope, requireFocus: action.stage == .sizes || pending.originalWidth != nil),
                  self.state.action == checking else { return self.invalidate(pending) }
            switch tool {
            case .size: return
            case .trySize, .automatic:
                let size: TouchSize?
                if case .trySize(let choice) = tool { size = choice } else { size = nil }
                guard let fit = self.screens.fit(pending.screen), let before = self.screens.width(pending.screen),
                      let width = (size ?? .larger).width(in: fit) else {
                    self.state.action = action.next(.sizeFailed)
                    return
                }
                pending.originalWidth = before
                let ok = await desk.resizeCurrent(key, width: width, automatic: size == nil)
                guard self.pendingAction === pending, self.state.action == checking else { return }
                guard ok, pending.valid(), self.mayRequestAction(pending.display) else {
                    self.restoreSize(pending)
                    self.state.action = action.next(.sizeFailed)
                    return
                }
                // 调整时系统可能切走焦点或重建窗口。只有原目标仍有效才揭开列表或更新偏好。
                guard let refreshed = await self.windows.actionScope(pid: key.pid),
                      await self.current(pending, action: action, scope: refreshed, requireFocus: true),
                      self.state.action == checking else { return self.invalidate(pending) }
                if let size {
                    self.state.action = action.next(.preview(size, self.timeline.now + 12))
                } else {
                    self.keepSize(nil, pending: pending, remember: true, action: action)
                }
            case .keep(let remember):
                guard case .preview(let size, let until) = action.stage, self.timeline.now < until,
                      let fit = self.screens.fit(pending.screen),
                      self.screens.width(pending.screen) == size.width(in: fit) else { return self.clearAction() }
                self.keepSize(size, pending: pending, remember: remember, action: action)
            default:
                self.clearAction()
                self.onWindowTool?(action, tool)
            }
        }
    }

    private func keepSize(_ choice: TouchSize?, pending: PendingAction, remember: Bool, action: WindowAction) {
        if remember {
            guard let workspace, workspace.id == pending.screen,
                  rememberSize(workspace.controller, pending.screen, choice) else {
                restoreSize(pending)
                state.action = action.next(.sizeFailed)
                return
            }
        }
        pending.originalWidth = nil
        desks[pending.screen]?.acceptSize(choice)
        clearAction()
    }

    private func restoreSize(_ pending: PendingAction) {
        guard let width = pending.originalWidth, let desk = desks[pending.screen], let key = pending.anchor else { return }
        pending.originalWidth = nil
        desk.cancelPreview(key, width: width)
        lane.run {
            guard self.desks[pending.screen] === desk, desk.state.display == pending.display,
                  desk.placedWindow == key, desk.wanted, !desk.invalidated else { return }
            if await !desk.resizeCurrent(key, width: width) {
                Log.warn("触屏预览未能恢复原档位")
                desk.setNotice(.reshapeFailed)
            }
        }
    }
}
