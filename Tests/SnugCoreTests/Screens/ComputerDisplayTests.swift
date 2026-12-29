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
