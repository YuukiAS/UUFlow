// 屏幕模块，单一数据源：此刻有哪几块 Snug 屏、各是什么状态、什么比例、在哪一档，只有它知道，也只有它能改。
// 不认手机、平板、电脑，不认横竖：只认身份和宽 × 高（ScreenWish 给的）。
// 屏幕组合的每次变化都收在这里：WindowServer 在拓扑变化上很脆弱，屏建好太快就释放会卡死，热插拔还没处理完又建屏会崩。
// 一批增删（apply）前后只记一次周围的样子、只善后一次：macOS 一换屏幕组合，就把别的窗口挪来挪去、
// 把别的屏拨回它给这组屏幕记的模式（issue #13），换完按换之前的样子放回，Snug 的屏来去，别的都照旧。
// 设为主屏（docs/how-it-works.md「设为主屏」）也是拓扑变化，同样收在这里：建好、善后之后设主屏，原主屏上的窗口跟着搬过去（V11）；
// 撤之前先设回（releaseMain，在 DeskSet 清场之前），窗口随之回到原主屏。改之前在内存里记下原来的排布；
// Snug 崩了，它的屏随进程消失，macOS 按剩下这组屏记的排布自己摆回（11-17 实测），用不着落盘的账。
// 动作由调用方排进同一条队（DeskSet 的 SerialLane），加屏失败的重试也排进这条队
import CoreGraphics
import Foundation

@MainActor
public final class ScreenSet {
    public enum State: Equatable, Sendable {
        case off
        case preparing
        case ready(DisplayID)
        /// 加屏失败（详情在日志里）。按 retryDelays 自动重试，用完就停在这里，直到不要了再要
        case failed

        public var display: DisplayID? {
            if case .ready(let id) = self { id } else { nil }
        }
    }

    /// 屏幕组合变了（或刚设回别的屏的模式）等这么久，系统挪完窗口再放回
    static let topologySettle: TimeInterval = 1
    /// 加屏失败后隔多久重试；这几次都不成就不再试，直到不要了再要
    static let retryDelays: [TimeInterval] = [5, 15, 30]

    /// 要的每块屏此刻的状态；不要的不在里面
    public private(set) var states: [ScreenID: State] = [:] {
        didSet { if states != oldValue { onChange?() } }
    }
    public var onChange: (() -> Void)?
    /// 原位只交给本次建屏期间选中的窗口，不跨会话或批次复用。
    var onRestoreMiss: (([WindowKey: CGRect]) -> Void)?
    var onSnapshot: (() -> Void)?
    private var topologyRevision = 0
    func displaysChanged() { topologyRevision += 1 }
    var onSurface: ((ScreenID, DisplayID, ScreenFit) -> Void)?
    /// 即将加屏、撤屏，或把被拨动的别的屏设回去：会话层据此暂缓断开判定（屏幕一变，远控的信号会抖一下，UU 实测）
    public var onTopologyChange: (() -> Void)?
    /// 放在 Snug 屏上的窗口：加屏、撤屏后放回别的窗口时跳过它们（由 DeskSet 给，ScreenSet 不认 Desk）
    var placedWindows: () -> Set<WindowKey> = { [] }
    /// 快照、等待最短在线时间及建屏都可能跨过新的设备观测。下一轮已排队，旧计划只收尾已发生的变化。
    var isCurrent: ([ScreenWish]) -> Bool = { _ in true }

    private let displays: any VirtualDisplays
    private let windows: any WindowControl
    private let arrangement: any DisplayArrangement
    private let timeline: any Timeline
    private let lane: SerialLane
    /// 设主屏之前各屏的原点（按 Snug 的屏出现前的主屏换算）。设回成功才清；摆不回去时留着，再设主屏时还用这份最早的
    private var savedOrigins: [DisplayID: CGPoint]?
    private var expectedOrigins: [DisplayID: CGPoint]?
    /// 双屏期间等显示器变化再检查，避免每次轮询都扫描屏幕。已有屏不会因此被撤掉。
    private var blocked: (revision: Int, until: TimeInterval)?
    func canStartComputer() -> Bool {
        if let blocked, blocked.revision == topologyRevision, timeline.now < blocked.until { return false }
        guard let count = arrangement.remoteDisplayCount() else { return false }
        guard count < 2 else {
            if blocked == nil { Log.info("远控已使用多屏，暂停新建电脑屏") }
            blocked = (topologyRevision, timeline.now + 2)
            return false
        }
        blocked = nil
        return true
    }
    var deferComputer: (() -> Void)?
    var canClaim: () -> Bool = { true }
    private(set) var deferredMain: ScreenID?
    private var deferredAt: (revision: Int, until: TimeInterval)?
    func revisitMain(_ id: ScreenID) -> Bool {
        guard deferredMain == id, let deferredAt else { return false }
        return deferredAt.revision != topologyRevision || timeline.now >= deferredAt.until
    }
    /// 此刻被设成主屏的那块 Snug 屏
    private(set) var mainScreen: ScreenID?
    /// Snug 的屏出现之前的主屏（建第一块屏前记下）：设主屏记账时按它算原来的排布
    private var homeMain: DisplayID?
    /// 设成主屏的那块屏，和设主屏后全局坐标整体平移了多少：主屏的原点总在 (0,0)，设主屏时别的屏连同窗口一起平移，
    /// 此刻的坐标加上它就是没设主屏时的坐标（见 homeFrame）。设回、或那块屏撤掉（系统随之摆回）时归零
    private var claimed: (display: DisplayID, shift: CGVector)?
    /// 要的屏，按屏幕列表的顺序（建屏按这个顺序，UU 也按建屏顺序列出）
    private var wishes: [ScreenWish] = []
    // 结束通知可能先于排队的撤屏执行，保留每块屏的建屏来源。
    private var live: [ScreenID: (display: DisplayID, bornAt: TimeInterval, remote: Bool)] = [:]
    private var failures: [ScreenID: Int] = [:]
    private var pendingRetries: [ScreenID: Task<Void, Never>] = [:]
    /// 撤掉了、还没真正下线的屏：下线那一刻 macOS 才挪窗口、拨别的屏。显示器睡着（Mac 锁屏）时释放的虚拟屏
    /// 要等唤醒才下线（实测，可能是几小时后），等它们都真下线了再按撤屏前的样子放回（settleDisplays）
    private var retiring: Retiring?
    var awaitingRetirement: Bool { retiring != nil }
    /// 远程在不在进行（会话层的结论，含断开后等重连的那段）：这期间别的屏可能处在远程用的临时模式
    private var remote = false
    /// 远程中撤屏前，别的屏原本是什么模式。系统可能在撤屏后短暂换档，甚至让原屏暂时离线；
    /// 远程结束后只能把这里记下的原模式写回永久配置，不能拿结束时碰巧读到的临时模式当新基线。
    /// 同一块屏一轮远程只认最早一份，后续拓扑抖动不能覆盖用户原来的设置。
    /// nil 表示这轮远程还没撤过屏；空字典表示第一次撤屏时没有可安全记录的物理屏，后续抖动也不能改记临时屏。
    private struct PendingMode {
        let original: OtherDisplay
        let allowRenumber: Bool
        var attempts = 0

        init(_ original: OtherDisplay, among displays: [OtherDisplay]) {
            self.original = original
            allowRenumber = displays.filter { $0.matches(original) }.count == 1
        }

        func match(in current: [OtherDisplay]) -> OtherDisplay? {
            let candidates = current.filter { $0.matches(original) }
            if let same = candidates.first(where: { $0.id == original.id }) { return same }
            return allowRenumber && candidates.count == 1 ? candidates.first : nil
        }
    }

    private var persistOwed: [DisplayID: PendingMode]?
    /// 没有远程、也没有 Snug 屏时，物理屏最后一次稳定的样子。远控可能在 Snug 认出连接前先改物理屏模式；
    /// 会话屏临时接管主屏时，以这份空闲基线恢复，不能把连入后的临时模式当作用户设置。
    private var idleDisplays: [DisplayID: OtherDisplay] = [:]
    /// 队列工作会让出主线程。屏幕下线与恢复结束之间，空闲采样仍可能读到临时值。
    private var changingDisplays = false

    init(displays: any VirtualDisplays, windows: any WindowControl, arrangement: any DisplayArrangement, timeline: any Timeline,
         lane: SerialLane) {
        self.displays = displays
        self.windows = windows
        self.arrangement = arrangement
        self.timeline = timeline
        self.lane = lane
    }

    // MARK: 差量

    /// 对照现状做差量（在队里调用）：新的建出来，没了的撤掉，比例变了的在线换（同一身份），其余不碰。
    /// 交回这次换了比例的屏和换成了没有。设回主屏由调用方在清场前做（releaseMain）
    func apply(_ wishes: [ScreenWish], beforeRetire: ((DisplayID) async -> Bool)? = nil) async -> [ScreenID: Bool] {
        guard isCurrent(wishes) else { return [:] }
        let wanted = Set(wishes.map(\.id))
        for id in pendingRetries.keys where !wanted.contains(id) { cancelRetry(id) }
        self.wishes = wishes
        await reconcile(beforeRetire: beforeRetire)
        var reshaped: [ScreenID: Bool] = [:]
        for wish in wishes {
            guard isCurrent(wishes) else { break }
            guard let display = live[wish.id]?.display, let now = displays.fit(display), now != wish.fit else { continue }
            reshaped[wish.id] = await reshape(display, to: wish.fit)
        }
        await claimMain()
        return reshaped
    }

    /// 撤掉不要的、建出要了还没有的；失败的按 retryDelays 排队重试。
    /// 失败的那块只在轮到它的重试（retrying）时再建：别的设置改了也走这里，当场再建会把重试次数提前耗掉，用完了还每次都建
    private func reconcile(retrying: ScreenID? = nil, beforeRetire: ((DisplayID) async -> Bool)? = nil) async {
        guard isCurrent(wishes) else {
            // 等待期已经走完。把机会留给下一轮同屏的新计划，不能让过期任务耗掉它。
            if let retrying, states[retrying] == .failed { states[retrying] = .preparing }
            return
        }
        let wanted = Set(wishes.map(\.id))
        let retire = live.keys.filter { !wanted.contains($0) }.sorted { $0.rawValue < $1.rawValue }
        let create = wishes.filter { live[$0.id] == nil && (states[$0.id] != .failed || $0.id == retrying) }
        for id in states.keys where !wanted.contains(id) && live[id] == nil { states[id] = nil }
        guard !retire.isEmpty || !create.isEmpty else { return }
        for wish in create { states[wish.id] = .preparing }

        let singleTouch = retrying == nil && retiring == nil && live.isEmpty && create.count == 1
            && create[0].behavior.touch && !create[0].main
        let change = create.isEmpty ? "撤屏" : retire.isEmpty ? "加屏" : "加撤屏"
        if live.isEmpty, !create.isEmpty { homeMain = arrangement.origins().first { $0.value == .zero }?.key }
        let touch = create.contains { $0.behavior.touch }
        if touch { WorkspaceClock.mark("开始记录窗口位置") }
        changingDisplays = true
        defer { changingDisplays = false }
        let startedRemote = remote
        var before = await surroundings(before: change)
        if touch {
            WorkspaceClock.mark("窗口位置已记录")
            onSnapshot?()
        }
        guard isCurrent(wishes) else { return }
        onTopologyChange?()

        var offline = true
        var gone: [DisplayID] = []
        var retiredRemote = false
        for id in retire {
            guard let (display, bornAt, wasRemote) = live[id] else { continue }
            let age = timeline.now - bornAt
            if age < ScreenSpec.minimumLifetime { await timeline.sleep(ScreenSpec.minimumLifetime - age) }
            guard isCurrent(wishes) else { break }
            if let beforeRetire {
                let moved = await beforeRetire(display)
                guard isCurrent(wishes) else { break }
                if moved { before.windows = await windows.snapshot() }
                guard isCurrent(wishes) else { break }
            }
            // 原本就在这块屏上的窗口交给系统安置：那块屏已经没了，放回原处只会落到屏幕外
            if let bounds = displays.bounds(display) {
                before.windows = before.windows.filter { !bounds.contains(CGPoint(x: $0.value.midX, y: $0.value.midY)) }
            }
            if await !displays.retire(display) { offline = false }
            // 设回没摆成的那块主屏撤掉了：系统按剩下这组屏记的排布摆回，坐标回到没设主屏时的样子
            if claimed?.display == display { forgetArrangement() }
            if deferredMain == id { deferredMain = nil }
            live[id] = nil
            states[id] = nil
            retiredRemote = retiredRemote || wasRemote
            gone.append(display)
            Log.info("已撤掉屏 #\(display)（\(id)）")
        }

        var created: [ScreenID: DisplayID] = [:]
        var overlap: TimeInterval = 0
        for wish in create {
            guard isCurrent(wishes) else { break }
            if remote, !wish.behavior.touch, !canStartComputer() {
                states[wish.id] = nil
                deferComputer?()
                break
            }
            do {
                var stableSince: (time: TimeInterval, revision: Int)?
                let (display, adjusted) = try await displays.create(wish.spec, wish.fit) { surface in
                    guard wish.behavior.touch else { return }
                    if singleTouch, displays.width(surface) == wish.fit.baseWidth {
                        stableSince = (timeline.now, topologyRevision)
                    }
                    WorkspaceClock.mark("虚拟屏上线")
                    onSurface?(wish.id, surface, wish.fit)
                }
                // 单触屏上线后模式核对和系统挪窗同时发生。任何变屏信号、换档或外屏变化都重新足等。
                if let stableSince, !adjusted, stableSince.revision == topologyRevision,
                   displays.width(display) == wish.fit.baseWidth, displays.otherDisplays() == before.others {
                    overlap = min(0.8, max(0, timeline.now - stableSince.time))
                }
                if wish.behavior.touch { WorkspaceClock.mark("虚拟屏出现") }
                live[wish.id] = (display, timeline.now, startedRemote || remote)
                created[wish.id] = display
                failures[wish.id] = nil
                Log.info("「\(wish.spec.name)」#\(display) 已建好（\(displays.width(display).map { "\($0) 宽" } ?? "不是 2 倍")）")
            } catch {
                states[wish.id] = .failed
                Log.error("加「\(wish.spec.name)」失败：\(error)")
                scheduleRetry(wish.id)
            }
        }

        // 建屏失败不改变旧屏的恢复范围和持久化资格。
        if gone.isEmpty, created.isEmpty, retiring != nil || !isCurrent(wishes) { return }
        if let old = retiring, !created.isEmpty {
            retiring = nil
            Log.warn("撤掉的屏 \(old.displays.map { "#\($0)" }.joined(separator: "、")) 还没下线就又要加屏，不再等：它们下线时被挪动的窗口、被拨动的屏不会按撤屏前的样子放回")
        }

        // 远程结束后撤屏（UU 已经还原），撤屏前的样子就是用户自己的设置：系统套用旧模式时也写进了永久配置，
        // 只设回本次登录，磁盘上那组屏幕记的还是旧模式（实测），所以连永久配置一起写回。
        // 加屏、远程中撤屏，之前可能是远程用的临时模式：只设回本次登录，远程结束后再写永久配置
        // 远程期间取得的模式可能只是推流临时值，优先取该屏已核对的空闲值。
        if startedRemote || retiredRemote, !gone.isEmpty { _ = useIdleModes(in: &before) }
        if !gone.isEmpty, remote, persistOwed == nil {
            persistOwed = Dictionary(uniqueKeysWithValues: before.others.filter(\.allowsModeRestore).map {
                ($0.id, PendingMode($0, among: before.others))
            })
        }
        // 远程软件可能在 Snug 认出控制端之前，先把物理主屏拨到推流用的临时模式。会话屏要接管主屏时，
        // 模式按连入前持续记录的空闲基线恢复；窗口位置仍按这次加屏前的真实位置善后。
        let addingMain = isCurrent(wishes) && create.contains { $0.main && created[$0.id] != nil }
            && arrangement.remoteDisplayCount() == 0
        let restoreModes = addingMain ? useIdleModes(in: &before)
            : Set(before.others.filter(\.allowsModeRestore).map(\.id))
        let batch = Retiring(displays: gone, before: before, permanently: !gone.isEmpty && created.isEmpty && !remote,
                             restoreModes: restoreModes)
        let pending = retiring.map { $0.joined(batch) } ?? batch
        retiring = nil
        if offline, !pending.displays.contains(where: displays.isOnline) {
            await settle(pending.before, after: change, permanently: pending.permanently,
                         restoreModes: pending.restoreModes, overlap: overlap)
        } else {
            retiring = pending
            Log.info("撤掉的屏还没下线（显示器睡着时要等唤醒），下线后再放回窗口、设回别的屏")
        }
        if touch && !created.isEmpty && retiring == nil { WorkspaceClock.mark("屏幕布局已恢复") }
        for (id, display) in created { states[id] = .ready(display) }
    }

    /// 加屏失败后过一会儿再试：手机上没有任何入口能重来，不重试就要等这次远程结束
    private func scheduleRetry(_ id: ScreenID) {
        pendingRetries[id]?.cancel()
        pendingRetries[id] = nil
        let count = failures[id] ?? 0
        guard count < Self.retryDelays.count else {
            Log.error("加屏（\(id)）连续失败 \(count + 1) 次，这次远程不再重试")
            return
        }
        let delay = Self.retryDelays[count]
        failures[id] = count + 1
        Log.info("\(Int(delay)) 秒后重试加屏（\(id)，第 \(count + 1) 次重试）")
        pendingRetries[id] = Task {
            await timeline.sleep(delay)
            guard !Task.isCancelled else { return }
            await lane.run {
                await self.reconcile(retrying: id)
                await self.claimMain()
            }.value
        }
    }

    private func cancelRetry(_ id: ScreenID) {
        pendingRetries.removeValue(forKey: id)?.cancel()
        failures[id] = nil
    }

    /// 还没到点的重试（测试等它们做完）
    var retries: [Task<Void, Never>] { Array(pendingRetries.values) }

    /// 换比例：屏在线换成新档位（屏不掉线、编号不变，远控里选中的屏不丢）。换不成屏还是原来的档位，下次建屏按新的建
    private func reshape(_ display: DisplayID, to fit: ScreenFit) async -> Bool {
        guard await displays.reshape(display, to: fit) else {
            Log.warn("屏 #\(display) 没能换成新比例（\(fit)），下次加屏时按新的建")
            return false
        }
        return true
    }

    // MARK: 善后

    /// Snug 的屏以外的一切：窗口在哪、别的屏是什么模式。macOS 一换屏幕组合就会动它们：把窗口挪来挪去，
    /// 把别的屏拨回它给新的这组屏幕记的模式（远程期间主屏被临时改成 30Hz，撤屏时又被拨回 30Hz，issue #13）
    private struct Surroundings {
        var windows: [WindowKey: CGRect]
        var others: [OtherDisplay]
        /// 当时在的 Snug 屏在哪：系统挪屏让地方时不分是不是 Snug 的，留着的那几块上的窗口也要跟着平移
        var snug: [DisplayID: CGRect]
    }

    private struct Retiring {
        var displays: [DisplayID]
        var before: Surroundings
        var permanently: Bool
        var restoreModes: Set<DisplayID>

        /// 上一批还没下线又撤了一批：一起等，都下线了按第一批之前的样子放回（屏没下线前系统不挪窗口，显示器睡着时也没人动）；
        /// 后一批撤掉的屏上的窗口不在后一份里，交给系统
        func joined(_ later: Retiring) -> Retiring {
            var before = before
            before.windows = before.windows.filter { later.before.windows[$0.key] != nil }
            return Retiring(displays: displays + later.displays, before: before,
                            permanently: permanently && later.permanently,
                            restoreModes: restoreModes.intersection(later.restoreModes))
        }
    }

    /// 记下来，别的屏的模式也写进日志：出了问题能分清是换屏幕组合时被拨动的，还是之前就是这样
    private func surroundings(before change: String) async -> Surroundings {
        let others = displays.otherDisplays()
        Log.info("\(change)前别的屏：\(others.isEmpty ? "没有" : others.map { "\($0.name) \($0.mode)" }.joined(separator: "、"))")
        let snug = Dictionary(uniqueKeysWithValues: live.values.compactMap { v in displays.bounds(v.display).map { (v.display, $0) } })
        return Surroundings(windows: await windows.snapshot(), others: others, snug: snug)
    }

    /// 把加屏前读到的远控临时模式换成最后一次空闲基线；位置仍保留加屏前的真实值，供窗口善后。
    /// 只恢复逐一核对过的屏。新接入的屏保留坐标，不借用别的屏的恢复资格。
    private func useIdleModes(in before: inout Surroundings) -> Set<DisplayID> {
        var matched = Set<DisplayID>()
        before.others = before.others.map { current in
            guard current.allowsModeRestore else { return current }
            let identity = PendingMode(current, among: before.others)
            guard let idle = identity.match(in: Array(idleDisplays.values)) else { return current }
            matched.insert(current.id)
            var restored = current
            restored.mode = idle.mode
            return restored
        }
        return matched
    }

    /// 屏幕组合换完（新屏上线、旧屏下线）后放回：先设回被拨动的屏（模式连分辨率一起变时会再挪窗口），
    /// 等系统挪完，再放回被挪动的窗口。这期间拔掉、新接上的屏不碰
    private func settle(_ before: Surroundings, after change: String, permanently: Bool,
                        restoreModes: Set<DisplayID>, overlap: TimeInterval = 0) async {
        let revision = topologyRevision
        await timeline.sleep(Self.topologySettle - overlap)
        if overlap > 0 && revision != topologyRevision { await timeline.sleep(Self.topologySettle) }
        let now = displays.otherDisplays()
        let drifted: [(OtherDisplay, OtherDisplay)] = before.others.compactMap { was in
            guard restoreModes.contains(was.id),
                  let current = PendingMode(was, among: before.others).match(in: now),
                  !current.mode.isSame(as: was.mode) else { return nil }
            return (was, current)
        }
        if !drifted.isEmpty {
            let detail = drifted.map { was, now in "\(was.name) \(was.mode) → \(now.mode)" }.joined(separator: "、")
            Log.info("\(change)时 macOS 把别的屏拨成了它给这组屏幕记的模式（\(detail)），设回\(change)前的样子")
            onTopologyChange?()
            for (was, current) in drifted {
                let applied = await displays.setMode(current, was.mode, permanently: permanently)
                if !applied, permanently, persistOwed?[was.id] == nil {
                    var pending = PendingMode(was, among: before.others)
                    pending.attempts = 1
                    if persistOwed == nil { persistOwed = [:] }
                    persistOwed?[was.id] = pending
                }
            }
            await timeline.sleep(Self.topologySettle)
        }
        var was = Dictionary(before.others.map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
        let after = displays.otherDisplays()
        var at: [DisplayID: CGRect] = [:]
        for old in before.others {
            if old.allowsModeRestore {
                at[old.id] = PendingMode(old, among: before.others).match(in: after)?.bounds
            } else {
                at[old.id] = after.first { $0.id == old.id && $0.hardware == old.hardware && $0.name == old.name }?.bounds
            }
        }
        for (display, bounds) in before.snug {
            was[display] = bounds
            at[display] = displays.bounds(display)
        }
        WorkspaceClock.mark("开始还原其他窗口")
        let lost = before.others.filter { at[$0.id] == nil }
        let restorable = before.windows.filter { _, frame in
            !lost.contains { $0.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        }
        let targets = Self.following(restorable, from: was, to: at)
        let failed = await windows.restore(targets, except: placedWindows())
        if !failed.isEmpty {
            let retry = targets.filter { failed.contains($0.key) }
            let missing = await windows.restore(retry, except: placedWindows())
            if !missing.isEmpty { onRestoreMiss?(retry.filter { missing.contains($0.key) }) }
        }
        WorkspaceClock.mark("其他窗口已核对")
    }

    /// 窗口该在的位置：所在的屏被 macOS 挪了（Snug 的屏多了，它会把外接屏挪开让地方，撤屏后再挪回来），
    /// 屏上的窗口是跟着屏走的，记下的位置也按屏挪过的距离平移，不然放回去反倒把它们推偏
    static func following(_ windows: [WindowKey: CGRect], from before: [DisplayID: CGRect], to now: [DisplayID: CGRect]) -> [WindowKey: CGRect] {
        let moved: [(was: CGRect, by: CGVector)] = before.compactMap { id, was in
            guard let now = now[id], now.origin != was.origin else { return nil }
            return (was, CGVector(dx: now.minX - was.minX, dy: now.minY - was.minY))
        }
        guard !moved.isEmpty else { return windows }
        return windows.mapValues { frame in
            guard let shift = moved.first(where: { $0.was.contains(CGPoint(x: frame.midX, y: frame.midY)) })?.by else { return frame }
            return frame.offsetBy(dx: shift.dx, dy: shift.dy)
        }
    }

    /// 远程在不在进行（会话层的结论）。远程结束后，远程中撤屏留下的永久配置要重写（settleDisplays）
    func setRemote(_ on: Bool) -> Bool {
        if !on, live.isEmpty, !changingDisplays, !owesSettling {
            let current = displays.otherDisplays().filter(\.allowsModeRestore)
            if !current.isEmpty {
                idleDisplays = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
        }
        guard on != remote else { return false }
        remote = on
        if !on { blocked = nil }
        if !on, persistOwed?.isEmpty == true { persistOwed = nil }
        return true
    }

    var isRemote: Bool { remote }

    /// 有没有善后要做：撤掉的屏还没下线，或远程中撤过屏、永久配置要重写
    var owesSettling: Bool { retiring != nil || persistOwed.map { !$0.isEmpty } == true }

    /// 撤掉的屏真下线了，就放回窗口、设回别的屏；远程中撤过屏的，远程结束后把撤屏前记下的原模式写回永久配置
    func settleDisplays() async {
        changingDisplays = true
        defer { changingDisplays = false }
        if let r = retiring {
            guard !r.displays.contains(where: displays.isOnline) else { return }
            retiring = nil
            Log.info("撤掉的屏 \(r.displays.map { "#\($0)" }.joined(separator: "、")) 下线了")
            await settle(r.before, after: "撤屏", permanently: r.permanently,
                         restoreModes: r.restoreModes)
        }
        guard var owed = persistOwed, !owed.isEmpty, !remote, live.keys.allSatisfy(isResident) else { return }
        for (id, pending) in owed.sorted(by: { $0.key < $1.key }) {
            guard !remote else { break }
            guard let current = pending.match(in: displays.otherDisplays()), !current.asleep else { continue }
            Log.info("远程结束后恢复原屏模式：\(current.name) \(pending.original.mode)")
            if await displays.setMode(current, pending.original.mode, permanently: true) {
                owed[id] = nil
            } else if pending.attempts == 0 {
                owed[id]?.attempts = 1
            } else {
                Log.warn("原屏模式两次未能核实，停止自动写入")
                owed[id] = nil
            }
        }
        persistOwed = owed.isEmpty ? nil : owed
    }

    // MARK: 主屏

    /// 常驻、不随远程建撤的屏：设为主屏的那块（ScreenPlan）
    private func isResident(_ id: ScreenID) -> Bool {
        wishes.contains { $0.id == id && $0.main }
    }

    /// 设主屏的那块要撤、或不再要它当主屏：先设回原来的主屏（在 DeskSet 清场之前调，跟过去的窗口随之回到原主屏，
    /// 剩下的才要清场）
    func releaseMain(keeping wishes: [ScreenWish]) async {
        guard let id = mainScreen, !wishes.contains(where: { $0.id == id && $0.main }) else { return }
        mainScreen = nil
        await restoreArrangement(because: "「\(id)」不再当主屏")
    }

    /// 要设为主屏的那块建好了、还不是主屏：记下各屏的原点，再设。原主屏上的窗口跟着主屏搬过去（V11），不放回
    private func claimMain() async {
        guard isCurrent(wishes), mainScreen == nil, let wish = wishes.first(where: \.main), let display = live[wish.id]?.display else { return }
        guard canClaim() else { return }
        guard arrangement.remoteDisplayCount() == 0 else {
            if deferredMain != wish.id { Log.info("远控屏在线或屏幕列表暂不可读，保留当前主屏") }
            deferredMain = wish.id
            deferredAt = (topologyRevision, timeline.now + 2)
            return
        }
        // 一般错误只在显示器再变动后重试。已就绪的屏仍可承受短暂的名称空读。
        deferredMain = wish.id
        deferredAt = (topologyRevision, .infinity)
        if savedOrigins != nil, !sameArrangement { forgetArrangement() }
        var before = arrangement.origins()
        guard let shift = before[display] else { return }
        if let current = before.first(where: { $0.value == .zero })?.key,
           !live.values.contains(where: { $0.display == current }) {
            homeMain = current
        }
        let expected = before.mapValues { CGPoint(x: $0.x - shift.x, y: $0.y - shift.y) }
        // 系统按这组屏幕记的排布已经把某块 Snug 屏设成了主屏（上次设了主屏没设回就退出了，同一次登录里再建这几块屏，11-17 实测）：
        // 按 Snug 的屏出现前的主屏换算原来的排布，不然不再当主屏时摆回的还是这个样子
        if let home = homeMain, let shift = before[home], shift != .zero {
            before = before.mapValues { CGPoint(x: $0.x - shift.x, y: $0.y - shift.y) }
        }
        // 上次没摆回去的那份留着：最早的那份才是用户自己的排布
        let fresh = savedOrigins == nil
        if fresh { savedOrigins = before }
        onTopologyChange?()
        guard await arrangement.makeMain(display) else {
            Log.error("「\(wish.spec.name)」#\(display) 设成主屏失败")
            if fresh { savedOrigins = nil }
            return
        }
        deferredMain = nil
        expectedOrigins = expected
        mainScreen = wish.id
        let origin = before[display] ?? .zero
        claimed = (display, CGVector(dx: origin.x, dy: origin.y))
        Log.info("「\(wish.spec.name)」#\(display) 设成主屏（原来的原点：\(Self.describe(savedOrigins ?? before))）")
        await timeline.sleep(Self.topologySettle)
    }

    private var sameArrangement: Bool {
        arrangement.remoteDisplayCount() == 0 && arrangement.origins() == expectedOrigins && arrangement.matchesClaim
    }

    private func forgetArrangement() {
        claimed = nil
        savedOrigins = nil
        expectedOrigins = nil
        homeMain = nil
    }

    private func restoreArrangement(because reason: String) async {
        guard let saved = savedOrigins else { return }
        guard sameArrangement else {
            forgetArrangement()
            Log.warn("屏幕或排布已变化，跳过原点写入")
            return
        }
        onTopologyChange?()
        if await arrangement.restore(saved) {
            Log.info("\(reason)，排布摆回设主屏之前（\(Self.describe(saved))）")
            savedOrigins = nil
            expectedOrigins = nil
            claimed = nil
        } else {
            // 只有同一组屏上的临时失败才可重试，不能把旧原点交给新硬件。
            if !sameArrangement { forgetArrangement() }
            Log.error("\(reason)，排布没能摆回去（\(Self.describe(saved))），屏撤掉时系统会按这组屏幕记的排布摆回")
        }
        await timeline.sleep(Self.topologySettle)
    }

    private static func describe(_ origins: [DisplayID: CGPoint]) -> String {
        origins.sorted { $0.key < $1.key }.map { "#\($0.key) (\(Int($0.value.x)),\(Int($0.value.y)))" }.joined(separator: "、")
    }

    // MARK: 查询、换档

    /// 就绪的屏
    public func display(_ id: ScreenID) -> DisplayID? { states[id]?.display }

    /// 屏上此刻的比例：选档只能在屏上登记的档位里选。换比例还没轮到、或者没换成时，它和要的不一样
    func fit(_ id: ScreenID) -> ScreenFit? {
        guard let wish = wishes.first(where: { $0.id == id }) else { return nil }
        return display(id).flatMap(displays.fit) ?? wish.fit
    }

    /// 此刻是哪一档；不是 2 倍、或屏不在返回 nil
    func width(_ id: ScreenID) -> Int? { display(id).flatMap(displays.width) }

    func setWidth(_ id: ScreenID, _ width: Int) async {
        guard let display = display(id), displays.width(display) != width else { return }
        await displays.setWidth(display, width)
    }

    func bounds(_ id: ScreenID) -> CGRect? { display(id).flatMap(displays.bounds) }

    func windowArea(_ id: ScreenID, withHomeBar: Bool) -> CGRect? {
        display(id).flatMap { displays.windowArea($0, withHomeBar: withHomeBar) }
    }

    func mainArea() -> CGRect? { displays.mainArea() }

    /// 窗口原位按没设主屏时的坐标记：设回、撤屏后放回都准；Snug 崩溃后系统已经摆回，账也照样对得上。
    /// 设了主屏时 macOS 在原主屏和新主屏之间整体互换窗口（V11、11-18 真机实测）：设主屏时原主屏上的窗口搬到新主屏同一处，
    /// 还原排布时新主屏上的窗口搬回原主屏，原主屏上的反倒被换到 Snug 的屏上。所以新主屏上的窗口，没设主屏时就在原主屏同一处；
    /// 别的屏上的窗口跟着自己的屏整体平移
    func homeFrame(_ frame: CGRect) -> CGRect {
        guard let claimed else { return frame }
        if let main = claimedBounds, main.contains(CGPoint(x: frame.midX, y: frame.midY)) {
            return frame.offsetBy(dx: -main.minX, dy: -main.minY)
        }
        return frame.offsetBy(dx: claimed.shift.dx, dy: claimed.shift.dy)
    }

    /// 按原位账放回时，换成此刻的坐标（homeFrame 反过来）：原位在原主屏上的放到新主屏同一处，还原排布时系统把它带回原主屏
    func currentFrame(_ home: CGRect) -> CGRect {
        guard let claimed else { return home }
        if let main = claimedBounds, let size = homeMainSize,
           CGRect(origin: .zero, size: size).contains(CGPoint(x: home.midX, y: home.midY)) {
            return home.offsetBy(dx: main.minX, dy: main.minY)
        }
        return home.offsetBy(dx: -claimed.shift.dx, dy: -claimed.shift.dy)
    }

    /// 设了主屏时，这个点在不在设成主屏的那块屏上：在上面的窗口还原排布时会被系统搬回原主屏，原位不按落在 Snug 屏上处理
    func onClaimedScreen(_ point: CGPoint) -> Bool {
        claimedBounds?.contains(point) == true
    }

    /// 设成主屏的那块屏此刻的范围（真机上原点就是 0,0）
    private var claimedBounds: CGRect? { claimed.flatMap { displays.bounds($0.display) } }

    /// 原来那块主屏的大小：它在没设主屏时的坐标里原点是 0,0（找不到就按别的屏整体平移算）
    private var homeMainSize: CGSize? {
        guard let home = homeMain else { return nil }
        return displays.otherDisplays().first(where: { $0.id == home })?.bounds.size
    }

    /// 原来那块主屏此刻的范围：设了主屏时，此刻的主屏是 Snug 的屏，原位不能落在它上面
    func homeMainArea() -> CGRect? {
        guard claimed != nil, let home = homeMain, let bounds = displays.otherDisplays().first(where: { $0.id == home })?.bounds else {
            return mainArea()
        }
        return bounds
    }

    /// 这个点落在哪块 Snug 屏上（就绪的）
    func screen(at point: CGPoint) -> ScreenID? {
        states.keys.first { bounds($0)?.contains(point) == true }
    }
}

