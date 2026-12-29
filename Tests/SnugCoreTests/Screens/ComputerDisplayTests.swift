import Foundation
import Testing
@testable import SnugCore

@MainActor
struct ComputerDisplayTests {
    private let app = AppInfo(bundleID: "example.draft", name: "Draft", path: nil)
    private func config() -> AppConfig {
        var config = AppConfig()
        config.screens[0].device = DeviceChoice(model: "Desktop", screen: DeviceScreen(width: 720, height: 1280), kind: .computer)
        config.screens[0].orientation = .landscape
        config.bindController("A", to: .phone, mainDuringSession: true)
        config.bindController("B", to: .phone, mainDuringSession: true)
        config.bindController("Legion", to: nil)
        return config
    }

    private func send(_ rig: Rig, _ names: [String], _ config: AppConfig, owner: String = "adapter",
                      trusted: Bool = true, connected: Bool = true) {
        let plan = ScreenPlan.wishes(config: config, remote: true, controllers: names, trusted: trusted)
        if names.isEmpty { #expect(plan.isEmpty) }
        rig.set.setSessionWishes(plan, owner: owner, controllers: names,
                                 computerConfig: connected && trusted ? config : nil)
    }

    private func ready(_ config: AppConfig) async throws -> Rig {
        let rig = try Rig()
        rig.set.setRemote(true)
        send(rig, ["A"], config)
        await rig.set.idle()
        #expect(rig.arrangement.main == 101)
        rig.journal.clear()
        return rig
    }

    private func stream(_ rig: Rig, _ c: AppConfig, _ display: DisplayID?, unconfirmed: DisplayID? = nil) {
        let plan = ScreenPlan.wishes(config: c, remote: true, controllers: ["A"], trusted: true)
        rig.set.setSessionWishes(plan, owner: "adapter", controllers: ["A"], streamedDisplay: display,
                                 unconfirmedDisplay: unconfirmed, computerConfig: c)
    }

    @Test(arguments: ["rename", "main", "gap-rename", "gap-main"])
    func settingsCannotConfirmMissingStream(_ change: String) async throws {
        var c = config()
        let rig = try await ready(c)
        stream(rig, c, 101)
        stream(rig, c, 202)
        stream(rig, c, nil)
        #expect(!rig.set.state.matchesStream(101))
        if change.hasPrefix("gap-") { send(rig, [], c) }
        if change.hasSuffix("rename") { c.screens[0].name = "书桌" }
        else { c.bindController("A", to: .phone, mainDuringSession: false) }
        if change.hasPrefix("gap-") { send(rig, [], c) }
        stream(rig, c, nil)
        await rig.set.idle()
        #expect(rig.desk.state.display == 101)
        #expect(!rig.set.state.matchesStream(101))
        rig.journal.clear()
        await rig.pull(finder)
        #expect(rig.journal.all.isEmpty)
        stream(rig, c, 101)
        await rig.pull(finder)
        #expect(rig.set.state.desks[.phone]?.brought.contains(finder.key) == true)
    }

    @Test(arguments: ["blank", "back", "gap", "uncertain", "multiple"])
    func computerRejectsOldLibraryActions(_ scenario: String) async throws {
        let c = config(), rig = try await ready(c)
        stream(rig, c, 101)
        await rig.pull(finder)
        rig.journal.clear()
        let running = rig.apps.run(app, pid: 301)
        rig.set.putBack(finder.key, on: .phone)
        rig.desk.newWindow(running)
        rig.desk.pull(ghostty)
        if scenario == "gap" {
            rig.set.setSessionWishes([], owner: "adapter", controllers: [], unconfirmedDisplay: 202, computerConfig: c)
        } else if scenario == "multiple" {
            rig.set.setSessionWishes([], owner: "adapter", controllers: ["A", "B"], streamedDisplay: 202, computerConfig: c)
        } else if scenario == "uncertain" {
            stream(rig, c, nil, unconfirmed: 202)
        } else {
            stream(rig, c, 202)
        }
        stream(rig, c, nil)
        #expect(!rig.set.state.matchesStream(101))
        if scenario == "back" { stream(rig, c, 101) }
        else { rig.desk.pull(ghostty) }
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.desk.state.work == nil)
        #expect(rig.set.state.desks[.phone]?.brought.contains(finder.key) == true)
        stream(rig, c, 101)
        rig.set.putBack(finder.key, on: .phone)
        await rig.set.idle()
        #expect(rig.set.state.desks[.phone]?.brought.contains(finder.key) == false)
    }

    @Test(arguments: [true, false])
    func computerStreamSwitchDuringLookup(window: Bool) async throws {
        let c = config(), rig = try await ready(c)
        stream(rig, c, 101)
        var changed = false
        let switchBack: @MainActor @Sendable () -> Void = { [weak rig] in
            guard let rig, !changed else { return }
            changed = true
            stream(rig, c, 202)
            stream(rig, c, 101)
        }
        if window {
            rig.windows.beforeLook.withLock { $0 = switchBack }
            rig.desk.pull(finder)
        } else {
            rig.windows.beforeList.withLock { $0 = switchBack }
            rig.desk.newWindow(rig.apps.run(app, pid: 300))
        }
        await rig.set.idle()
        #expect(changed)
        #expect(rig.journal.all.isEmpty)
        #expect(rig.desk.state.work == nil)
    }

    private func addRemote(_ rig: Rig, id: DisplayID) {
        rig.displays.others[id] = ScreenMode(ioModeID: 1, width: 1280, height: 720, pixelWidth: 1280,
                                            pixelHeight: 720, refreshRate: 60)
        rig.displays.otherNames[id] = "示例远控 \(id)"
        rig.arrangement.origins_[id] = CGPoint(x: Int(id) * 2000, y: 0)
    }

    @Test(arguments: [false, true])
    func avoidThirdComputerDisplay(duringSnapshot: Bool) async throws {
        let rig = try Rig()
        rig.set.setRemote(true)
        addRemote(rig, id: 2)
        if duringSnapshot {
            rig.windows.beforeSnapshot.withLock { hook in
                hook = { [weak rig] in
                    guard let rig else { return }
                    rig.windows.beforeSnapshot.withLock { $0 = nil }
                    addRemote(rig, id: 3)
                }
            }
        } else { addRemote(rig, id: 3) }
        var c = config()
        c.bindController("A", to: .phone)
        for _ in 0..<3 {
            send(rig, ["A"], c)
            await rig.set.idle()
        }
        #expect(rig.desk.state.display == nil)
        #expect(!rig.journal.all.contains { $0.hasPrefix("create") || $0.hasPrefix("main ") })
        rig.displays.others[3] = nil
        rig.arrangement.origins_[3] = nil
        rig.set.displaysChanged()
        send(rig, ["A"], c)
        await rig.set.idle()
        #expect(rig.desk.state.display != nil)
        #expect(rig.journal.all.filter { $0.hasPrefix("create") }.count == 1)
        addRemote(rig, id: 3)
        rig.set.displaysChanged()
        send(rig, ["A"], c)
        await rig.set.idle()
        #expect(!rig.journal.all.contains { $0.hasPrefix("retire") })
    }

    @Test func missedDisplayNotificationDoesNotBlockNextSession() async throws {
        let rig = try Rig(), c = config()
        rig.set.setRemote(true)
        addRemote(rig, id: 2)
        addRemote(rig, id: 3)
        send(rig, ["A"], c)
        await rig.set.idle()
        #expect(rig.desk.state.display == nil)
        rig.set.endWorkspace()
        rig.set.setRemote(false)
        await rig.set.idle()
        rig.displays.others = [:]
        rig.arrangement.origins_ = [1: .zero]
        rig.set.setRemote(true)
        send(rig, ["A"], c)
        await rig.set.idle()
        #expect(rig.arrangement.main == 101)
    }

    @Test func remoteDisplayNeverMovesWithMain() async throws {
        let rig = try Rig()
        rig.set.setRemote(true)
        addRemote(rig, id: 2)
        send(rig, ["A"], config())
        await rig.set.idle()
        #expect(!rig.journal.all.contains { $0.hasPrefix("main ") })
        #expect(rig.arrangement.main == 1)
    }

    @Test func deferredMainSurvivesNameGapAndRequiresFreshOwner() async throws {
        let rig = try Rig(), c = config()
        rig.set.setRemote(true)
        addRemote(rig, id: 2)
        send(rig, ["A"], c)
        await rig.set.idle()
        rig.journal.clear()
        send(rig, [], c)
        await rig.set.idle()
        #expect(rig.set.state.suspended)
        rig.displays.others[2] = nil
        rig.arrangement.origins_[2] = nil
        rig.set.displaysChanged()
        await rig.set.idle()
        #expect(rig.arrangement.main == 1)
        send(rig, ["A"], c)
        await rig.set.idle()
        #expect(rig.arrangement.main == 101)
        #expect(!rig.journal.all.contains { $0.hasPrefix("retire") || $0 == "create" })
    }

    @Test(arguments: [true, false])
    func deferredPromotionPreservesCurrentDesktop(failure: Bool) async throws {
        let rig = try Rig(), c = config()
        rig.set.setRemote(true)
        addRemote(rig, id: 2)
        send(rig, ["A"], c)
        await rig.set.idle()
        rig.displays.others = [:]
        rig.arrangement.origins_ = [1: CGPoint(x: -1000, y: 0), 4: .zero]
        rig.arrangement.fails = failure
        rig.set.displaysChanged()
        send(rig, ["A"], c)
        await rig.set.idle()
        if failure {
            rig.arrangement.fails = false
            send(rig, [], c)
            await rig.set.idle()
            #expect(rig.set.state.suspended)
            #expect(rig.desk.state.display == 101)
            rig.set.displaysChanged()
            send(rig, ["A"], c)
            await rig.set.idle()
        }
        #expect(rig.arrangement.main == 101)
        send(rig, ["Legion"], c)
        await rig.set.idle()
        #expect(rig.arrangement.main == 4)
        #expect(rig.journal.all.filter { $0 == "create" }.count == 1)
    }

    @Test func reusedHomeIsNotACleanupTarget() async throws {
        let c = config(), rig = try await ready(c)
        rig.displays.mainOn = 101
        let bounds = try #require(rig.displays.bounds(101))
        let key = WindowKey(pid: 44, id: 77)
        rig.windows.add(key, frame: CGRect(origin: bounds.origin, size: CGSize(width: 400, height: 300)))
        addRemote(rig, id: 1)
        rig.displays.otherBounds[1] = CGRect(x: -1800, y: 0, width: 1600, height: 1000)
        send(rig, ["Legion"], c)
        await rig.set.idle()
        #expect(!rig.journal.all.contains { $0.hasPrefix("move 77 ") })
        #expect(rig.journal.all.contains("retire 101"))
    }

    @Test(arguments: ["added", "reused", "relocated"])
    func refuseStaleRestore(change: String) async throws {
        let c = config(), rig = try await ready(c)
        if change == "relocated" {
            rig.arrangement.origins_[1] = CGPoint(x: -2200, y: 100)
        } else {
            addRemote(rig, id: change == "added" ? 2 : 1)
        }
        send(rig, ["Legion"], c)
        await rig.set.idle()
        #expect(!rig.journal.all.contains { $0.hasPrefix("arrange") })
        #expect(rig.journal.all.contains("retire 101"))
    }

    @Test func twoBriefGapsPreserveTheMainDisplayWithoutActions() async throws {
        let config = config(), rig = try await ready(config)
        for gap in [0.583, 0.501] {
            send(rig, [], config)
            #expect(rig.set.state.suspended)
            rig.desk.pull(finder)
            rig.desk.open(app)
            rig.desk.close(ghostty)
            await rig.set.idle()
            rig.timeline.advance(gap)
            send(rig, ["A"], config)
            await rig.set.idle()
            #expect(!rig.set.state.suspended)
            #expect(rig.desk.state.display == 101)
            #expect(rig.arrangement.main == 101)
            #expect(rig.journal.all.isEmpty)
        }
        await rig.pull(finder)
        #expect(rig.journal.all.filter { $0.hasPrefix("focus") }.count == 1)
    }

    @Test func repeatedMissingSamplesCannotExtendGrace() async throws {
        let config = config(), rig = try await ready(config)
        for step in [0.0, 0.5, 0.5, 0.499] {
            rig.timeline.advance(step)
            send(rig, [], config)
            await rig.set.idle()
            #expect(rig.journal.all.isEmpty)
        }
        rig.timeline.advance(0.001)
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.desk.state.display == nil)
        #expect(rig.journal.all.first?.hasPrefix("arrange") == true)
        #expect(rig.journal.all.filter { $0.hasPrefix("retire ") }.count == 1)
    }

    @Test(arguments: ["owner", "conflict", "bypass", "disable", "untrusted", "disconnect", "end"])
    func explicitChangeDoesNotWait(reason: String) async throws {
        var config = config()
        let rig = try await ready(config)
        send(rig, [], config)
        #expect(rig.set.state.suspended)
        switch reason {
        case "owner": send(rig, [], config, owner: "other")
        case "conflict": send(rig, ["A", "B"], config)
        case "bypass": send(rig, ["Legion"], config)
        case "disable":
            config.screens[0].enabled = false
            send(rig, [], config)
        case "untrusted": send(rig, [], config, trusted: false)
        case "disconnect": send(rig, [], config, connected: false)
        default:
            rig.set.endWorkspace()
            rig.set.setWishes([])
        }
        await rig.set.idle()
        #expect(rig.desk.state.display == nil)
        #expect(rig.journal.all.contains("retire 101"))
        #expect(rig.arrangement.main == 1)
    }

    @Test(arguments: ["gap", "handoff"])
    func staleCommandsCannotRunAfterRecovery(reason: String) async throws {
        let config = config(), rig = try await ready(config)
        let running = rig.apps.run(app, pid: 300)
        await rig.pull(finder)
        rig.journal.clear()
        rig.desk.newWindow(running)
        rig.desk.pull(ghostty)
        rig.set.putBack(finder.key, on: .phone)
        rig.desk.close(safari)
        rig.desk.quit(running)
        if reason == "gap" { send(rig, [], config) }
        send(rig, [reason == "gap" ? "A" : "B"], config)
        await rig.set.idle()
        #expect(rig.desk.state.work == nil)
        #expect(rig.set.state.closing.isEmpty)
        #expect(rig.set.state.quitting.isEmpty)
        #expect(rig.journal.all.isEmpty)
    }

    @Test(arguments: [true, false])
    func staleDuringLookup(window: Bool) async throws {
        let config = config(), rig = try await ready(config)
        var interrupted = false
        let gap: @MainActor @Sendable () -> Void = { [weak rig] in
            guard let rig, !interrupted else { return }
            interrupted = true
            send(rig, [], config)
            send(rig, ["A"], config)
        }
        if window {
            rig.windows.beforeLook.withLock { $0 = gap }
            rig.desk.pull(finder)
        } else {
            rig.windows.beforeList.withLock { $0 = gap }
            rig.desk.newWindow(rig.apps.run(app, pid: 300))
        }
        await rig.set.idle()
        #expect(interrupted)
        #expect(rig.journal.all.isEmpty)
    }

    @Test func unrelatedSettingsCannotCauseRetirement() async throws {
        var config = config()
        let rig = try await ready(config)
        send(rig, [], config)
        config.gestures.toggle()
        config.screenshot.toggle()
        config.bindController("C", to: nil)
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.set.state.suspended)
        config.bindController("A", to: nil)
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.desk.state.display == nil)
    }

    @Test func staleCloseCannotExitFullScreen() async throws {
        let config = config(), rig = try await ready(config)
        rig.windows.beforeLook.withLock { hook in
            hook = { [weak rig] in
                guard let rig else { return }
                send(rig, [], config)
                send(rig, ["A"], config)
            }
        }
        rig.desk.close(safari)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.windows.window(safari.key)?.fullScreen == true)
    }

    @Test func lateReadAndStreamStopNeverRestoreControl() async throws {
        var session = RemoteSession()
        let config = config(), rig = try Rig()
        func sample(_ observation: RemoteObservation, at tick: Double, started: Double) {
            var update = observation
            update.controllerReadStart = started
            _ = session.update([reading(update)], now: Date(timeIntervalSince1970: tick), uptime: tick)
            send(rig, session.observedControllers, config, connected: session.isConnected)
            rig.set.setRemote(session.inEpisode)
        }
        sample(present("A"), at: 10, started: 9.9)
        await rig.set.idle()
        rig.journal.clear()
        sample(present(), at: 10.5, started: 10.3)
        rig.timeline.advance(0.5)
        sample(present("A"), at: 11, started: 10.4)
        #expect(session.tracked == nil)
        #expect(rig.set.state.suspended)
        rig.desk.pull(finder)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        rig.timeline.advance(0.5)
        sample(present("A"), at: 11.5, started: 11.1)
        #expect(!rig.set.state.suspended)
        sample(absent, at: 12, started: 11.6)
        #expect(rig.set.state.suspended)
        rig.timeline.advance(1.1)
        sample(absent, at: 13.1, started: 12.8)
        await rig.set.idle()
        #expect(!session.isConnected)
        #expect(rig.desk.state.display == nil)
    }

    @Test func recoveredBeforeRetireKeepsTheSameNonMainScreen() async throws {
        var config = config()
        config.bindController("A", to: .phone, mainDuringSession: false)
        let rig = try Rig()
        rig.set.setRemote(true)
        send(rig, ["A"], config)
        await rig.set.idle()
        await rig.pull(finder)
        let current = try #require(rig.windows.window(finder.key)?.frame)
        #expect(current != finderHome)
        rig.journal.clear()
        send(rig, [], config)
        rig.timeline.advance(1.501)
        rig.windows.beforeSnapshot.withLock { hook in
            hook = { [weak rig, config] in
                guard let rig else { return }
                rig.windows.beforeSnapshot.withLock { $0 = nil }
                send(rig, ["A"], config)
            }
        }
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.desk.state.display == 101)
        #expect(rig.journal.all == ["snapshot"])
        #expect(rig.set.state.retiring.isEmpty)
        #expect(rig.windows.window(finder.key)?.frame == current)
        rig.displays.onRetire = { [unowned rig] in rig.windows.setFrame(finder.key, ghosttyHome) }
        await rig.set.shutdown()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
        #expect(rig.journal.all.filter { $0.hasPrefix("retire") } == ["retire 101"])
    }

    @Test(arguments: [false, true])
    func stalePlanCannotCreateOrPromoteDuringStartup(alreadyCreating: Bool) async throws {
        let config = config(), rig = try Rig()
        rig.set.setRemote(true)
        let bypass: @MainActor @Sendable () -> Void = { [weak rig] in
            guard let rig else { return }
            rig.windows.beforeSnapshot.withLock { $0 = nil }
            send(rig, ["Legion"], config)
        }
        if alreadyCreating { rig.displays.duringStartup = bypass }
        else { rig.windows.beforeSnapshot.withLock { $0 = bypass } }
        send(rig, ["A"], config)
        await rig.set.idle()
        let actions = rig.journal.all
        #expect(actions.filter { $0 == "create" }.count == (alreadyCreating ? 1 : 0))
        #expect(actions.filter { $0 == "retire 101" }.count == (alreadyCreating ? 1 : 0))
        #expect(!actions.contains { $0.hasPrefix("main") || $0.hasPrefix("arrange") })
        #expect(rig.set.state.desks.isEmpty)
        if alreadyCreating {
            let born = try #require(rig.displays.createdAt[101])
            let gone = try #require(rig.displays.retiredAt[101])
            #expect(gone - born >= ScreenSpec.minimumLifetime)
        }
    }

    @Test func delayedRetryCanUseUpdatedPlan() async throws {
        let rig = try Rig()
        let screens = ScreenSet(displays: rig.displays, windows: rig.windows, arrangement: rig.arrangement,
                                timeline: rig.timeline, lane: SerialLane())
        var plan = ScreenPlan.wishes(config: config(), remote: true, controllers: ["A"], trusted: true)
        rig.displays.failuresLeft = 1
        _ = await screens.apply(plan)
        plan[0].main = false
        screens.isCurrent = { [plan] in $0 == plan }
        for task in screens.retries { await task.value }
        #expect(rig.journal.all.filter { $0 == "create" }.count == 1)
        _ = await screens.apply(plan)
        #expect(screens.display(.phone) == 101)
        #expect(rig.arrangement.main == 1)
    }

    @Test func cancelledCreationKeepsPendingOfflineRecovery() async throws {
        let rig = try Rig(), config = config()
        rig.displays.staysOnline = true
        rig.set.setRemote(true)
        send(rig, ["A"], config)
        await rig.set.idle()
        send(rig, ["Legion"], config)
        await rig.set.idle()
        rig.journal.clear()
        rig.windows.beforeSnapshot.withLock { hook in
            hook = { [weak rig] in
                guard let rig else { return }
                rig.windows.beforeSnapshot.withLock { $0 = nil }
                send(rig, ["Legion"], config)
            }
        }
        send(rig, ["A"], config)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("create"))
        rig.displays.goOffline(101)
        rig.set.settleDisplays()
        await rig.set.idle()
        #expect(rig.journal.all.filter { $0 == "restore" }.count == 1)
    }

    @Test func noDisplayOrTouchDoesNotUseGrace() async throws {
        let rig = try Rig()
        var config = AppConfig()
        config.bindController("A", to: .phone)
        rig.set.setRemote(true)
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        send(rig, ["A"], config)
        await rig.set.idle()
        send(rig, [], config)
        await rig.set.idle()
        #expect(rig.desk.state.display == nil)
        #expect(rig.set.state.suspended)
    }
}
