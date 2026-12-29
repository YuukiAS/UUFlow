import CoreGraphics
import Testing
@testable import SnugCore

@MainActor
@Suite("首次选窗不等全局布局还原")
struct FirstPickTests {
    private func prepare(_ rig: Rig, pick: @escaping @MainActor (Rig) -> Void) async {
        var tapped = false
        rig.displays.onCreate = { [weak rig] in rig?.windows.setFrame(finder.key, phoneArea) }
        rig.set.onChange = { [weak rig] state in
            guard !tapped, let rig, let desk = state.desks[.phone], desk.surface != nil, desk.display == nil else { return }
            tapped = true
            #expect(!rig.journal.all.contains("restore"))
            pick(rig)
            #expect(rig.set.state.desks[.phone]?.work == nil)
            #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        }
        rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
        await rig.set.idle()
        #expect(tapped)
    }

    @Test(arguments: ["stable", "screen", "width", "external", "main"])
    func overlapOnlyStableStartup(change: String) async throws {
        let rig = try Rig()
        let start = rig.timeline.now
        rig.displays.others[1] = ScreenMode(ioModeID: 1, width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 120)
        rig.displays.duringStartup = { [weak rig] in
            guard let rig else { return }
            rig.timeline.advance(0.8)
            switch change {
            case "screen": rig.set.displaysChanged()
            case "width": rig.displays.widths[101] = 9999
            case "external": rig.displays.others[1]?.refreshRate = 60
            default: break
            }
        }
        var wish = rig.desk.wish
        wish.main = change == "main"
        rig.set.setWishes([wish])
        await rig.set.idle()
        let elapsed = rig.timeline.now - start
        if change == "stable" { #expect(abs(elapsed - 1) < 0.001) }
        else { #expect(elapsed >= 1.799) }
        if change == "external" {
            #expect(elapsed >= 2.799)
            #expect(rig.displays.others[1]?.refreshRate == 120)
        }
        #expect(rig.journal.all.contains("restore"))
    }

    @Test(arguments: [true, false])
    func waitForRetiringDisplay(early: Bool) async throws {
        let rig = try Rig()
        let other = ScreenWish(id: ScreenID("temporary"), spec: phoneSpec, fit: .standard, behavior: .computer)
        rig.set.setWishes([other])
        await rig.set.idle()
        rig.displays.staysOnline = true
        rig.journal.clear()
        if early {
            rig.displays.duringStartup = { [weak rig] in rig?.set.pull(finder, on: .phone) }
        }
        rig.set.setWishes([rig.desk.wish])
        await rig.set.idle()
        if !early { await rig.pull(finder) }
        #expect(!rig.journal.all.contains("focus 8"))
        #expect(rig.set.state.desks[.phone]?.pendingPick == .window(finder))
        rig.displays.goOffline(101)
        rig.set.settleDisplays()
        await rig.set.idle()
        let restore = try #require(rig.journal.all.firstIndex(of: "restore"))
        let focus = try #require(rig.journal.all.firstIndex(of: "focus 8"))
        #expect(restore < focus)
        #expect(rig.set.state.desks[.phone]?.pendingPick == nil)
    }

    @Test(arguments: [true, false])
    func returnRequiresCurrentIdentity(queued: Bool) async throws {
        let rig = try Rig()
        rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
        await rig.set.idle()
        await rig.pull(finder)
        rig.desk.showList()
        await rig.set.idle()
        rig.journal.clear()
        if queued {
            rig.set.returnToPlaced(on: .phone)
            rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: 99999)
        } else {
            rig.windows.beforeFocusReturn.withLock { $0 = { [weak rig] in rig?.set.mayOperate = { false } } }
            rig.set.pull(finder, on: .phone)
        }
        await rig.set.idle()
        if queued { #expect(!rig.journal.all.contains("focus 8")) }
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.work == nil)
    }

    @Test(arguments: [true, false])
    func revokeDuringMove(stop: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        let allowed = Locked(true)
        rig.set.mayOperate = { allowed.withLock { $0 } }
        if stop {
            rig.windows.setFrame(finder.key, CGRect(x: 2053, y: 1110, width: 1226, height: 816))
            rig.windows.requireStop(finder.key, in: FakeDisplays.main)
        } else { rig.windows.setMinSize(finder.key, width: 740) }
        rig.windows.onMove { _ in allowed.withLock { $0 = false } }
        await rig.pull(finder)
        #expect(rig.journal.all.filter { $0.hasPrefix("move 8 ") }.count <= 2)
        #expect(!rig.journal.all.contains { $0.hasPrefix("width ") || $0.hasPrefix("focus ") })
        #expect(rig.desk.state.placed == nil)
    }

    @Test(arguments: [1, 2])
    func originalSurvivesUnresponsiveApplication(attempts: Int) async throws {
        let rig = try Rig()
        rig.windows.unavailableForRestore.withLock { $0[finder.key] = attempts }
        await prepare(rig) { $0.set.pull(finder, on: .phone) }
        #expect(rig.journal.all.filter { $0.hasPrefix("restore") }.count == 2)
        #expect(rig.desk.state.placed?.window == finder)
        #expect(rig.record?.original == finderHome)
        await rig.set.shutdown()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
    }

    @Test func latestOnlyAfterRestore() async throws {
        let rig = try Rig()
        await prepare(rig) { rig in
            rig.set.pull(ghostty, on: .phone)
            rig.set.open(AppInfo(bundleID: "sample", name: "Sample", path: nil), on: .phone)
            rig.set.pull(finder, on: .phone)
        }
        let log = rig.journal.all
        #expect(log.filter { $0.hasPrefix("focus ") } == ["focus 8"])
        #expect(!log.contains(where: { $0.hasPrefix("open ") }))
        let restore = try #require(log.firstIndex(of: "restore"))
        let focus = try #require(log.firstIndex(of: "focus 8"))
        #expect(restore < focus)
        #expect(rig.desk.state.placed?.window == finder)
        await rig.set.shutdown()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
    }

    @Test(arguments: ["end", "handoff", "lost", "stream", "vanished", "withdrawn", "cancel", "permission"])
    func invalidatedBeforeReady(reason: String) async throws {
        let rig = try Rig()
        await prepare(rig) { rig in
            rig.set.pull(finder, on: .phone)
            #expect(rig.set.state.desks[.phone]?.pendingPick == .window(finder))
            switch reason {
            case "cancel": rig.set.cancelPick(on: .phone)
            case "permission": rig.set.mayOperate = { false }
            case "end": rig.set.endWorkspace()
            case "handoff": rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["B"])
            case "lost":
                rig.set.setSessionWishes([], owner: "one", controllers: [])
                rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
            case "stream": rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: 99999)
            case "vanished": rig.windows.vanish(finder.key)
            default: rig.set.setWishes([])
            }
        }
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        #expect(rig.set.state.desks[.phone]?.work == nil)
        #expect(rig.set.state.desks[.phone]?.pendingPick == nil)
    }

    @Test func noDestructiveActionsBeforeReady() async throws {
        let rig = try Rig()
        await prepare(rig) { rig in
            rig.set.close(finder, from: .phone)
        }
        #expect(!rig.journal.all.contains("close 8"))
        #expect(rig.windows.window(finder.key) != nil)
    }

    @Test func wrongScreenThenUnknownCannotPick() async throws {
        let rig = try Rig()
        await prepare(rig) { rig in
            rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: 99999)
            rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
            rig.set.pull(finder, on: .phone)
            #expect(rig.set.state.desks[.phone]?.pendingPick == nil)
        }
        rig.set.pull(finder, on: .phone)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("focus 8"))
        let display = try #require(rig.desk.state.display)
        rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: display)
        rig.set.pull(finder, on: .phone)
        await rig.set.idle()
        #expect(rig.journal.all.filter { $0 == "focus 8" }.count == 1)
    }

    @Test(arguments: ["stream", "streamBack", "permission", "lost"], [true, false])
    func invalidatedDuringLookup(reason: String, window: Bool) async throws {
        let rig = try Rig()
        let app = AppInfo(bundleID: "test.existing", name: "Example", path: nil)
        _ = rig.apps.run(app, pid: 42)
        var interrupted = false
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in
                guard let rig, !interrupted else { return }
                interrupted = true
                switch reason {
                case "stream", "streamBack":
                    rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: 99999)
                    if reason == "streamBack" {
                        rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"], streamedDisplay: rig.desk.state.display)
                    }
                case "permission": rig.set.mayOperate = { false }
                default:
                    rig.set.setSessionWishes([], owner: "one", controllers: [])
                    rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
                }
            }
        }
        await prepare(rig) { rig in
            if window { rig.set.pull(finder, on: .phone) }
            else { rig.set.open(app, on: .phone) }
        }
        #expect(interrupted)
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") || $0.hasPrefix("open ") || $0.hasPrefix("move ") }))
        #expect(rig.desk.state.work == nil)
    }
}
