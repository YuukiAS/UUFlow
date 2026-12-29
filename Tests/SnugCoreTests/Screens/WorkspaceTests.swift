import CoreGraphics
import Foundation
import Testing
@testable import SnugCore

@MainActor
@Suite("工作区按窗口保留原位")
struct WorkspaceTests {
    let service = WindowInfo(key: WindowKey(pid: 10, id: 17), app: "Ghostty", bundleID: ghostty.bundleID, title: "Service")

    @Test func recycledScreenDoesNotGrantResume() async throws {
        let rig = try Rig()
        func send(_ names: [String], known: DisplayID? = nil, stale: DisplayID? = nil) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names,
                                     streamedDisplay: known, unconfirmedDisplay: stale)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(finder)
        let first = try #require(rig.set.state.desks[.phone]?.display)
        await send([], known: 99999)
        await send([], stale: first)
        rig.displays.nextID = first - 1
        await send(["A"])
        #expect(rig.set.state.desks[.phone]?.display == first)
        #expect(rig.set.state.suspended)
        await send(["A"], known: first)
        #expect(!rig.set.state.suspended)
    }

    @Test func staleNameStillCarriesWrongStream() async throws {
        let rig = try Rig()
        var session = RemoteSession()
        func send(_ time: Double, read: Double, fresh: Bool = true, display: DisplayID? = nil) async {
            var observation = present("A")
            observation.controllerReadStart = read
            observation.controllersFresh = fresh
            observation.streamedDisplay = display
            _ = session.update([reading(observation)], now: at(time), uptime: time)
            let names = session.observedControllers
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: session.owner?.logName,
                                     controllers: names, streamedDisplay: session.tracked?.observation.streamedDisplay,
                                     unconfirmedDisplay: session.unconfirmedDisplay)
            await rig.set.idle()
        }
        await send(100, read: 100)
        await rig.pull(finder)
        await send(100.5, read: 100.5, fresh: false)
        await send(101, read: 100.2, display: 99999)
        #expect(session.observedControllers.isEmpty && session.tracked == nil)
        rig.journal.clear()
        await send(101.5, read: 101.1)
        #expect(rig.set.state.suspended)
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        let current = try #require(rig.set.state.desks[.phone]?.display)
        await send(102, read: 102, display: current)
        #expect(!rig.set.state.suspended)
    }

    @Test func externalFocusFollowsOnlyManagedWindowsOnThisDisplay() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        await rig.pull(ghostty)
        rig.journal.clear()
        rig.windows.front.withLock { $0 = finder.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == finder)
        rig.windows.setFrame(ghostty.key, ghosttyHome)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == finder)
        #expect(!rig.desk.state.listVisible)
        #expect(rig.journal.all.isEmpty)
    }

    @Test func closingFrontFallsBackToRemainingManagedWindow() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        await rig.pull(ghostty)
        rig.windows.vanish(ghostty.key)
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == finder)
        #expect(!rig.desk.state.listVisible)
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
        await rig.set.shutdown()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
    }

    @Test func manualCycleOfTwoEditorsTwoTerminalsAndBrowser() async throws {
        let rig = try Rig()
        let editor = (1...2).map { i in
            WindowInfo(key: WindowKey(pid: 32, id: UInt32(100 + i)), app: "文本编辑",
                       bundleID: "com.apple.TextEdit", title: "窗口 \(i)")
        }
        let windows = editor + [ghostty, service, safari]
        for window in editor + [service] {
            rig.windows.add(window.key, frame: finderHome, info: window)
        }
        await rig.ready()
        for window in windows { await rig.pull(window) }
        let zoom = windows.map { rig.windows.window($0.key)?.zoom }
        let initial = rig.set.state.desks[.phone]?.recent
        rig.journal.clear()
        for _ in 0..<3 {
            for window in windows + windows.reversed() {
                rig.windows.front.withLock { $0 = window.key }
                rig.set.verifyPlacement()
                await rig.set.idle()
                #expect(rig.desk.state.placed?.window == window)
                #expect(!rig.desk.state.listVisible)
                #expect(rig.set.state.desks[.phone]?.recent == initial)
            }
        }
        #expect(zoom == windows.map { rig.windows.window($0.key)?.zoom })
        #expect(rig.journal.all.isEmpty)
        await rig.set.shutdown()
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
        #expect(rig.windows.window(safari.key)?.fullScreen == true)
        for w in editor + [service] { #expect(rig.windows.window(w.key)?.frame == finderHome) }
    }

    @Test func switchingOutsideTheRailNeverOpensHomeOverAnotherWindow() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.add(service.key, frame: phoneArea, info: service)
        for _ in 0..<3 {
            rig.windows.hide(ghostty.key)
            for _ in 0..<2 {
                rig.timeline.advance(2)
                rig.set.verifyPlacement()
                await rig.set.idle()
                #expect(!rig.desk.state.listVisible)
            }
            rig.windows.unhide(ghostty.key)
            rig.set.verifyPlacement()
            await rig.set.idle()
        }
        rig.desk.showList()
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.placed?.window == ghostty)
    }

    @Test func oneInvisibleFrameCannotOpenHome() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        rig.windows.hide(finder.key)
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(!rig.desk.state.listVisible)
        rig.windows.unhide(finder.key)
        rig.timeline.advance(2)
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(!rig.desk.state.listVisible)
    }

    @Test func closingPreviousWindowKeepsManuallySelectedApplication() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.setFrame(finder.key, phoneArea)
        rig.windows.vanish(ghostty.key)
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed == nil)
        #expect(!rig.desk.state.listVisible)
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
        rig.desk.showList()
        #expect(rig.desk.state.listVisible)
    }

    @Test func foldingDoesNotFocusMinimizedPreviousWindow() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.setFrame(finder.key, phoneArea)
        await rig.windows.setMinimized(ghostty.key, true)
        rig.journal.clear()
        rig.set.foldNavigation(true, on: .phone)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.windows.window(ghostty.key)?.minimized == true)
        #expect(!rig.desk.state.listVisible)
    }

    @Test func explicitHomeSurvivesExternalCloseAndReplacement() async throws {
        let rig = try Rig()
        rig.set.setRemote(true)
        await rig.ready()
        await rig.pull(ghostty)
        rig.desk.showList()
        await rig.set.idle()
        rig.windows.vanish(ghostty.key)
        rig.set.verifyPlacement()
        await rig.set.idle()
        rig.windows.add(service.key, frame: phoneArea, info: service)
        await rig.checkReturns()
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.placed == nil)
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
    }

    @Test func emptyObservationKeepsApplication() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.transientMiss.withLock { $0 = ghostty.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == ghostty)
        #expect(!rig.desk.state.listVisible)
    }

    @Test func resumeOneMiss() async throws {
        for key in [finder.key, ghostty.key] {
            let rig = try Rig()
            func send(_ names: [String]) async {
                rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
                await rig.set.idle()
            }
            await send(["A"])
            await rig.pull(finder)
            await rig.pull(ghostty)
            await send([])
            rig.windows.transientMiss.withLock { $0 = key }
            await send(["A"])
            #expect(rig.desk.state.placed?.window == ghostty)
            #expect(rig.set.state.desks[.phone]?.recent.count == 2)
        }
    }

    @Test(arguments: [0, 1, 2])
    func emptyReadRetainsWrongStream(_ order: Int) async throws {
        let rig = try Rig()
        func send(_ names: [String], _ display: DisplayID? = nil) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test",
                                     controllers: names, streamedDisplay: display)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(finder)
        if order == 0 { await send(["A"], 99999) }
        await send([], order == 1 ? 99999 : nil)
        if order == 2 { await send([], 99999) }
        rig.journal.clear()
        await send(["A"])
        #expect(rig.set.state.suspended)
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        let current = try #require(rig.set.state.desks[.phone]?.display)
        await send(["A"], current)
        #expect(!rig.set.state.suspended)
        #expect(rig.desk.state.placed?.window == finder)
    }

    @Test func wrongStreamCannotUncover() async throws {
        let rig = try Rig()
        func send(_ names: [String], display: DisplayID? = nil) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names,
                                     streamedDisplay: display)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(finder)
        await send([])
        rig.journal.clear()
        await send(["A"], display: 99999)
        #expect(rig.set.state.suspended)
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        await send([])
        await send(["A"])
        #expect(rig.set.state.suspended)
        let current = try #require(rig.set.state.desks[.phone]?.display)
        await send(["A"], display: current)
        #expect(!rig.set.state.suspended)
        #expect(rig.desk.state.placed?.window == finder)
    }

    @Test func streamChangesDuringResume() async throws {
        let rig = try Rig()
        func send(_ names: [String]) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(finder)
        await send([])
        rig.journal.clear()
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in
                guard let rig else { return }
                rig.set.setSessionWishes([rig.desk.wish], owner: "test", controllers: ["A"], streamedDisplay: 99999)
            }
        }
        await send(["A"])
        #expect(rig.set.state.suspended)
        #expect(!rig.journal.all.contains(where: { $0.hasPrefix("focus ") }))
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
        rig.timeline.advance(61)
        let display = try #require(rig.set.state.desks[.phone]?.display)
        rig.set.setSessionWishes([rig.desk.wish], owner: "test", controllers: ["A"], streamedDisplay: display)
        await rig.set.idle()
        #expect(!rig.set.state.suspended)
        #expect(rig.desk.state.placed == nil && rig.desk.state.listVisible)
    }

    @Test func rapidResumeWithOffscreenWindow() async throws {
        let rig = try Rig()
        rig.set.setSessionWishes([rig.desk.wish], owner: "test", controllers: ["A"])
        await rig.set.idle()
        await rig.pull(finder)
        rig.set.setSessionWishes([], owner: "test", controllers: [])
        rig.windows.setFrame(finder.key, finderHome)
        rig.set.setSessionWishes([rig.desk.wish], owner: "test", controllers: ["A"])
        await rig.set.idle()
        #expect(rig.desk.state.listVisible)
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
    }

    @Test func firstPanelPrecedesReady() async throws {
        let rig = try Rig()
        var early = false
        rig.set.onChange = { [weak rig] state in
            if let desk = state.desks[.phone], desk.surface != nil, desk.display == nil {
                early = true
                #expect(rig?.journal.all.contains("restore") == false)
                #expect(desk.placed == nil)
            }
        }
        await rig.ready()
        #expect(early)
        let desk = try #require(rig.set.state.desks[.phone])
        #expect(desk.surface == desk.display && desk.display != nil)
    }

    @Test func tabletRotationKeepsWindowAndActualFit() async throws {
        let rig = try Rig()
        let device = DeviceScreen(width: 1640, height: 2360, points: 820)
        let wide = ScreenFit(device: device, kind: .tablet, orientation: .landscape)
        let tall = ScreenFit(device: device, kind: .tablet, orientation: .portrait)
        func resize(_ fit: ScreenFit) async {
            rig.set.setWishes([ScreenWish(id: .phone, spec: phoneSpec, fit: fit, behavior: .touchScreen)])
            await rig.set.idle()
        }
        await resize(wide)
        await rig.pull(ghostty)
        rig.displays.reshapeFails = true
        await resize(tall)
        #expect(rig.set.state.desks[.phone]?.actualFit == wide)
        rig.displays.reshapeFails = false
        await resize(wide)
        for fit in [tall, wide, tall] {
            await resize(fit)
            #expect(rig.set.state.desks[.phone]?.actualFit == fit)
            #expect(rig.desk.state.placed?.window == ghostty)
            #expect(!rig.desk.state.listVisible)
            #expect(rig.windows.window(ghostty.key)?.zoom == 2)
        }
        await rig.set.shutdown()
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
    }

    @Test func reconnectRetriesDisplayAndKeepsOriginalWindow() async throws {
        let rig = try Rig()
        func send(_ names: [String]) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(ghostty)
        await send([])
        rig.timeline.advance(58)
        rig.displays.failuresLeft = 1
        await send(["A"])
        #expect(rig.desk.state.placed?.window == ghostty)
        #expect(!rig.desk.state.listVisible)
        #expect(!rig.set.state.suspended)
        rig.journal.clear()
        await send(["A"])
        #expect(rig.journal.all.isEmpty)
    }

    @Test func cancelReplacementWhileEnumerating() async throws {
        let rig = try Rig()
        rig.set.setRemote(true)
        await rig.ready()
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        rig.windows.add(service.key, frame: phoneArea, info: service)
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in rig?.desk.showList() }
        }
        await rig.checkReturns()
        #expect(rig.desk.state.placed == nil)
        #expect(rig.desk.state.listVisible)
    }

    @Test func cancelReplacementWhileRecordingPlacement() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        rig.windows.add(service.key, frame: finderHome, info: service)
        rig.journal.clear()
        let reads = Locked(0)
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in
                if reads.withLock({ $0 += 1; return $0 }) == 2 { rig?.desk.showList() }
            }
        }
        await rig.checkReturns()
        #expect(reads.withLock { $0 } >= 2)
        #expect(rig.desk.state.placed == nil)
        #expect(rig.desk.state.listVisible)
        #expect(rig.windows.window(service.key)?.frame == finderHome)
        #expect(!rig.journal.all.contains { $0.hasPrefix("focus ") || $0.hasPrefix("move ") })
    }

    @Test func visibleExternalFrontWinsOverParkedAfterClose() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        await rig.pull(ghostty)
        rig.windows.setFrame(safari.key, phoneArea)
        rig.windows.front.withLock { $0 = safari.key }
        rig.windows.vanish(ghostty.key)
        var listFlashed = false
        rig.set.onChange = { state in
            if state.desks[.phone]?.listVisible == true { listFlashed = true }
        }
        rig.journal.clear()
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(!listFlashed)
        #expect(rig.desk.state.placed == nil)
        rig.windows.front.withLock { $0 = finder.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == finder)
        #expect(rig.journal.all.isEmpty)
    }

    @Test func replacementCanRetryMove() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        rig.windows.add(service.key, frame: finderHome, info: service)
        rig.windows.refuseMoves { key, _ in key == service.key }
        await rig.checkReturns()
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == true)
        rig.windows.refuseMoves { _, _ in false }
        await rig.checkReturns()
        #expect(rig.desk.state.placed?.window == service)
    }

    @Test func explicitListWinsWhileReplacementFocusIsInFlight() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        rig.windows.add(service.key, frame: finderHome, info: service)
        rig.windows.beforeFocusReturn.withLock { $0 = { [weak rig] in rig?.desk.showList() } }
        await rig.checkReturns()
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.placed == nil)
        #expect(rig.windows.window(service.key)?.frame == finderHome)
    }

    @Test func externalSwitchDuringReplacementWaitDoesNotStealFocus() async throws {
        let rig = try Rig()
        rig.windows.add(service.key, frame: finderHome, info: service)
        await rig.ready()
        await rig.pull(service)
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        rig.windows.setFrame(finder.key, phoneArea)
        rig.windows.front.withLock { $0 = finder.key }
        rig.journal.clear()
        let replacement = WindowInfo(key: WindowKey(pid: ghostty.key.pid, id: 119), app: ghostty.app,
                                     bundleID: ghostty.bundleID, title: "new")
        rig.windows.add(replacement.key, frame: finderHome, info: replacement)
        await rig.checkReturns()
        #expect(!rig.desk.state.listVisible)
        #expect(rig.desk.state.placed == nil)
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
        #expect(!rig.journal.all.contains { $0.hasPrefix("focus ") })
    }

    @Test(arguments: [false, true])
    func actualSelectionSupersedesReplacementEvenBeforeNextPoll(sameProcess: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        if sameProcess {
            rig.windows.add(service.key, frame: finderHome, info: service)
            await rig.pull(service)
        }
        await rig.pull(ghostty)
        await rig.vanishPlaced(ghostty)
        if sameProcess {
            let third = WindowInfo(key: WindowKey(pid: ghostty.key.pid, id: 121), app: ghostty.app,
                                   bundleID: ghostty.bundleID, title: "new")
            rig.windows.add(third.key, frame: finderHome, info: third)
        } else {
            rig.windows.setFrame(finder.key, phoneArea)
        }
        rig.windows.front.withLock { $0 = sameProcess ? service.key : finder.key }
        rig.journal.clear()
        await rig.checkReturns()
        #expect(!rig.desk.state.listVisible)
        #expect(rig.desk.state.placed?.window == (sameProcess ? service : nil))
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
        #expect(!rig.journal.all.contains { $0.hasPrefix("focus ") })
    }

    @Test func resumeTickDoesNotUncoverUntilPlaced() async throws {
        let rig = try Rig()
        func send(_ names: [String]) {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
        }
        send(["A"])
        await rig.set.idle()
        await rig.pull(ghostty)
        send([])
        await rig.set.idle()
        var checked = false
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in
                guard let rig else { return }
                rig.timeline.advance(61)
                rig.set.setSessionWishes([rig.desk.wish], owner: "test", controllers: ["A"])
                #expect(rig.set.state.suspended)
                checked = true
            }
        }
        send(["A"])
        await rig.set.idle()
        #expect(checked)
        #expect(!rig.set.state.suspended)
        #expect(rig.desk.state.placed?.window == ghostty)
    }

    @Test func handoffDuringList() async throws {
        let rig = try Rig()
        let app = rig.apps.run(AppInfo(bundleID: "app", name: "Example", path: nil), pid: 10, windows: [ghostty])
        rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["A"])
        await rig.set.idle()
        rig.windows.beforeList.withLock { hook in
            hook = { [weak rig] in
                guard let rig else { return }
                rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: ["B"])
            }
        }
        rig.desk.newWindow(app)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("newwin 10"))
    }

    @Test func handoffWithQueuedClose() async throws {
        let rig = try Rig()
        func send(_ name: String) {
            rig.set.setSessionWishes([rig.desk.wish], owner: "one", controllers: [name])
        }
        send("A")
        await rig.set.idle()
        await rig.pull(finder)
        rig.windows.onClose(finder.key, .asks(after: 4, save: false))
        rig.set.close(finder, from: .phone)
        send("B")
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 8"))
        #expect(rig.set.state.desks[.phone]?.recent.isEmpty == true)
        #expect(rig.set.state.closing.isEmpty)
    }

    @Test(arguments: [false, true])
    func connectionLossInvalidatesUnsentClose(reconnectImmediately: Bool) async throws {
        let rig = try Rig()
        func send(_ names: [String]) {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "one", controllers: names)
        }
        send(["A"])
        await rig.set.idle()
        await rig.pull(finder)
        rig.set.close(finder, from: .phone)
        send([])
        #expect(rig.set.state.suspended)
        if reconnectImmediately { send(["A"]) }
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 8"))
        #expect(rig.set.state.closing.isEmpty)
        #expect(rig.windows.window(finder.key) != nil)
    }

    @Test(arguments: [false, true])
    func lostWindowRequiresPickerBeforeUncover(coalesced: Bool) async throws {
        let rig = try Rig()
        func send(_ names: [String]) {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "one", controllers: names)
        }
        send(["A"])
        await rig.set.idle()
        await rig.pull(ghostty)
        await rig.pull(finder)
        rig.set.setDesktop(true, on: .phone)
        await rig.set.idle()
        send([])
        if !coalesced { await rig.set.idle() }
        rig.windows.vanish(finder.key)
        var uncovered = false
        rig.set.onChange = { state in
            guard !state.suspended, !state.clearing, !uncovered else { return }
            uncovered = true
            let desk = state.desks[.phone]
            #expect(desk?.placed == nil)
            #expect(desk?.listVisible == true)
            #expect(desk?.desktop == false)
        }
        send(["A"])
        await rig.set.idle()
        #expect(uncovered)
    }

    @Test(arguments: [59.999, 60.0, 60.001])
    func touchReconnectDeadline(seconds: Double) async throws {
        let rig = try Rig()
        func send(_ names: [String]) {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "one", controllers: names)
        }
        send(["A"])
        await rig.set.idle()
        await rig.pull(finder)
        let start = rig.timeline.now
        send([])
        await rig.set.idle()
        rig.timeline.advance(30)
        send([])
        rig.timeline.advance(start + seconds - rig.timeline.now)
        send(["A"])
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == (seconds <= 60 ? finder : nil))
        #expect(!rig.set.state.suspended)
    }

    @Test func tabletStableWhileSwitching() async throws {
        let rig = try Rig()
        let pad = ScreenFit(device: DeviceScreen(width: 1640, height: 2360, points: 820), kind: .tablet, orientation: .portrait)
        rig.set.setWishes([ScreenWish(id: .phone, spec: phoneSpec, fit: pad, behavior: .touchScreen)])
        await rig.set.idle()
        rig.windows.add(service.key, frame: finderHome, info: service)
        let windows = [ghostty, finder, service, notes, safari]
        for w in windows + [ghostty] { await rig.pull(w) }
        #expect(rig.set.state.desks[.phone]?.recent == windows)
    }

    @Test func closeInactiveAfterReconnect() async throws {
        let rig = try Rig()
        func send(_ names: [String]) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(ghostty)
        await rig.pull(finder)
        await send([])
        await send(["A"])
        #expect(rig.set.state.desks[.phone]?.recent.count == 2)
        rig.windows.vanish(ghostty.key)
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.set.state.desks[.phone]?.recent == [finder])
    }

    @Test func incompleteRestore() async throws {
        let rig = try Rig()
        await rig.ready()
        for w in [finder, safari, notes] { await rig.pull(w) }
        rig.windows.setMinSize(finder.key, width: finderHome.width + 200)
        rig.windows.refuseStateChange(true)
        await rig.set.shutdown()
        #expect(PlacedRecords(paths: rig.paths).screens().count == 3)
        rig.windows.setMinSize(finder.key)
        rig.windows.refuseStateChange(false)
        rig.set.recover()
        await rig.set.idle()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
        #expect(rig.windows.window(safari.key)?.fullScreen == true)
        #expect(rig.windows.window(notes.key)?.minimized == true)
        #expect(PlacedRecords(paths: rig.paths).screens().isEmpty)
    }

    @Test func rapidHandoff() async throws {
        let rig = try Rig()
        func send(_ names: [String]) {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
        }
        send(["A"])
        await rig.set.idle()
        await rig.pull(ghostty)
        send(["B"])
        send([])
        send(["B"])
        await rig.set.idle()
        #expect(rig.desk.state.placed == nil)
        #expect(rig.set.state.desks[.phone]?.recent.isEmpty == true)
        rig.set.dismissScreen(.phone)
        await rig.set.idle()
        send(["C"])
        await rig.set.idle()
        #expect(rig.set.state.desks[.phone]?.display != nil)
    }

    @Test func rejoinMinimizedAndDifferentZoom() async throws {
        let rig = try Rig()
        rig.windows.add(service.key, frame: finderHome, info: service)
        func send(_ names: [String]) async {
            rig.set.setSessionWishes(names.isEmpty ? [] : [rig.desk.wish], owner: "test", controllers: names)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(ghostty)
        await rig.pull(service)
        rig.desk.zoom(by: 1)
        await rig.desk.idle()
        await rig.pull(notes)
        await send([])
        await send(["A"])
        #expect(rig.desk.state.placed?.window.key == notes.key)
        await rig.pull(ghostty)
        #expect(rig.desk.state.placed?.zoom == 2)
        await rig.pull(service)
        #expect(rig.desk.state.placed?.zoom == 3)
    }

    @Test func ignoredRestoreRetainsRecord() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.pull(finder)
        rig.windows.ignoreMoves()
        await rig.set.shutdown()
        #expect(PlacedRecords(paths: rig.paths).screens().count == 2)
        rig.windows.ignoreMoves(false)
        rig.set.recover()
        await rig.set.idle()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
    }

    @Test func focusFailureIsNotSelection() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.pull(finder)
        rig.windows.refuseFocus(ghostty.key)
        await rig.pull(ghostty)
        #expect(rig.desk.state.placed?.window == finder)
        #expect(rig.desk.state.notice == .windowUnresponsive(app: ghostty.app))
        #expect(rig.journal.all.last == "focus 8")
    }

    @Test func partialCatalog() {
        let app = AppInfo(bundleID: "one", name: "A", path: nil)
        let first = RunningApp(pid: 1, app: app, windows: [])
        let second = RunningApp(pid: 2, app: app, windows: [])
        let newer = RunningApp(pid: 1, app: AppInfo(bundleID: "other", name: "B", path: nil), windows: [])
        #expect(AppList.missing([first, second], confirmed: [first]) == [second])
        #expect(AppList.missing([first, second], confirmed: [second, first]).isEmpty)
        #expect(AppList.missing([newer, second], confirmed: [first, second]) == [newer])
    }

    @Test func actualFitToDevice() {
        let profile = DeviceScreen(width: 640, height: 1334, points: 320)
        let phone = ScreenFit(device: profile, kind: .phone, orientation: .landscape)
        for w in [phone.baseWidth, phone.widths.last!] {
            let placement = phone.navigation(screen: phone.size(width: w), folded: false)
            #expect(abs(placement.width / placement.scale - 132) < 1)
            #expect(placement.scale >= 1)
        }
        let pad = ScreenFit(device: DeviceScreen(width: 1640, height: 2360, points: 820), kind: .tablet, orientation: .portrait)
        #expect(pad.navigation(screen: pad.size(width: pad.baseWidth), folded: true).width > 0)
        #expect(ScreenFit.standard.navigation(screen: CGSize(width:540,height:950), folded: false).width == 0)
    }

    @Test func geometry() {
        for (width, height, expected) in [(915,412,156), (844,390,156), (667,320,132), (740,371,156), (745,370,132)] {
            let size = CGSize(width: width, height: height)
            #expect(ScreenFit.railWidth(screen: size, folded: false) == CGFloat(expected))
            #expect(ScreenFit.railWidth(screen: size, folded: true) == 78)
        }
        #expect(ScreenFit.railWidth(screen: CGSize(width: 390, height: 844), folded: false) == 0)
    }

    @Test func confirmedResumeAndIsolation() async throws {
        let rig = try Rig()
        func send(_ names: [String], _ owner: String = "one") async {
            rig.set.setSessionWishes(names.count == 1 ? [rig.desk.wish] : [], owner: owner, controllers: names)
            await rig.set.idle()
        }
        await send(["A"])
        await rig.pull(finder)
        await rig.pull(ghostty)
        await send([])
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
        await send(["A"])
        #expect(rig.desk.state.placed?.window == ghostty)
        #expect(rig.set.state.desks[.phone]?.recent.count == 2)
        await send(["B"])
        #expect(rig.desk.state.placed == nil)
        #expect(rig.set.state.desks[.phone]?.recent.isEmpty == true)
        await rig.pull(ghostty)
        await send(["B"], "other")
        #expect(rig.desk.state.placed == nil)
        await rig.pull(finder)
        await send([])
        rig.timeline.advance(61)
        await send(["B"], "other")
        #expect(rig.desk.state.placed == nil)
        await rig.pull(ghostty)
        rig.set.endWorkspace()
        await send(["B"], "other")
        #expect(rig.desk.state.placed == nil)
    }

    @Test func handoffCannotMerge() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.set.clearWorkspace()
        rig.set.setWishes([rig.desk.wish])
        await rig.set.idle()
        #expect(rig.desk.state.placed == nil)
        #expect(rig.set.state.desks[.phone]?.recent.isEmpty == true)
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
    }

    @Test func desktopIsTemporary() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.set.setDesktop(true, on: .phone)
        await rig.set.idle()
        #expect(rig.set.state.desks[.phone]?.desktop == true)
        rig.set.setDesktop(false, on: .phone)
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window == ghostty)
        #expect(rig.windows.window(ghostty.key)?.zoom == 2)
        await rig.set.shutdown()
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
    }

    @Test func recentlyReusedWindowKeepsItsSlot() async throws {
        let rig = try Rig()
        rig.windows.add(service.key, frame: finderHome, info: service)
        await rig.ready()
        for window in [ghostty, finder, service, notes, ghostty, safari] { await rig.pull(window) }
        let desk = try #require(rig.set.state.desks[.phone])
        #expect(desk.railWindows(limit: 4) == [ghostty, safari, service, notes])
        #expect(desk.pickerWindows.prefix(2) == [safari, ghostty])
        #expect(desk.recent.count == 5)
        await rig.set.shutdown()
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
    }

    @Test func returnRequiresWindowOnTarget() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        rig.desk.showList()
        await rig.desk.idle()
        rig.windows.setFrame(finder.key, finderHome)
        rig.windows.blockMoves()
        rig.journal.clear()
        rig.desk.returnToPlaced()
        await rig.desk.idle()
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.notice != nil)
        #expect(!rig.journal.all.contains("focus \(finder.key.id)"))
        rig.windows.blockMoves(false)
        rig.desk.returnToPlaced()
        await rig.desk.idle()
        #expect(!rig.desk.state.listVisible)
        await rig.set.shutdown()
    }

    @Test func dockSelectionRetainsSlot() async throws {
        let rig = try Rig()
        rig.windows.add(service.key, frame: finderHome, info: service)
        await rig.ready()
        for w in [ghostty, finder, service, notes] { await rig.pull(w) }
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        await rig.pull(safari)
        #expect(rig.set.state.desks[.phone]?.railWindows(limit: 4) == [ghostty, safari, service, notes])
        await rig.set.shutdown()
    }

    @Test func failedReturnCannotFocusOffscreen() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.setFrame(ghostty.key, ghosttyHome)
        rig.windows.blockMoves()
        rig.journal.clear()
        await rig.pull(finder)
        #expect(!rig.journal.all.contains("focus 7"))
        #expect(rig.desk.state.listVisible)
        rig.windows.blockMoves(false)
        await rig.set.shutdown()
    }

    @Test(arguments: [true, false]) func lostScreenWhileFocusing(_ returning: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        if returning {
            await rig.pull(finder)
            rig.desk.showList()
            await rig.desk.idle()
        }
        rig.windows.beforeFocusReturn.withLock { hook in
            hook = { [windows = rig.windows] in windows.setFrame(finder.key, finderHome) }
        }
        await rig.pull(finder)
        #expect(rig.desk.state.listVisible)
        #expect(rig.desk.state.notice != nil)
        await rig.set.shutdown()
    }

    @Test func minimizedCurrentCanReturn() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        await rig.windows.setMinimized(finder.key, true)
        rig.desk.showList()
        await rig.desk.idle()
        rig.desk.returnToPlaced()
        await rig.desk.idle()
        #expect(!rig.desk.state.listVisible)
        #expect(rig.windows.window(finder.key)?.minimized == false)
        await rig.set.shutdown()
    }

    @Test func sixSwitches() async throws {
        let rig = try Rig()
        rig.windows.add(service.key, frame: finderHome, info: service)
        await rig.ready()
        for window in [ghostty, service, safari, ghostty] { await rig.pull(window) }
        rig.journal.clear()
        for window in [safari, ghostty, service, ghostty, safari, ghostty] {
            await rig.pull(window)
            #expect(!rig.desk.state.listVisible)
            #expect(rig.desk.state.placed?.window == window)
        }
        #expect(rig.journal.all == ["focus 9", "focus 7", "focus 17", "focus 7", "focus 9", "focus 7"])
        #expect(rig.windows.window(service.key)?.zoom == 2)
        #expect(rig.windows.window(ghostty.key)?.zoom == 2)
        rig.set.recover()
        await rig.set.idle()
        #expect(rig.windows.window(service.key)?.frame == phoneArea)
        await rig.set.shutdown()
        #expect(rig.windows.window(service.key)?.frame == finderHome)
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
        #expect(rig.windows.window(service.key)?.zoom == 0)
        #expect(rig.windows.window(safari.key)?.fullScreen == true)
        #expect(PlacedRecords(paths: rig.paths).screens().isEmpty)
    }

    @Test func crashRecovery() async throws {
        let rig = try Rig()
        await rig.ready()
        for w in [ghostty, finder, notes] { await rig.pull(w) }
        #expect(PlacedRecords(paths: rig.paths).screens().count == 3)
        let restarted = DeskSet(displays: rig.displays, windows: rig.windows, apps: rig.apps,
                                arrangement: rig.arrangement, timeline: rig.timeline, paths: rig.paths)
        restarted.recover()
        await restarted.idle()
        #expect(rig.windows.window(ghostty.key)?.zoom == 0)
        #expect(rig.windows.window(notes.key)?.minimized == true)
        #expect(rig.windows.window(finder.key)?.frame == finderHome)
        #expect(PlacedRecords(paths: rig.paths).screens().isEmpty)
    }

    @Test func failedSwitchKeepsFocus() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.refuseMoves { w, _ in w == finder.key }
        rig.journal.clear()
        await rig.pull(finder)
        #expect(rig.desk.state.placed?.window == ghostty)
        #expect(!rig.desk.state.listVisible)
        #expect(rig.journal.all.last == "focus 7")
        #expect(rig.windows.window(ghostty.key)?.zoom == 2)
    }

    @Test func closeBackground() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.pull(finder)
        rig.journal.clear()
        rig.set.close(ghostty, from: .phone)
        await rig.set.idle()
        #expect(rig.journal.all.contains { $0.hasPrefix("zoom 7 -2") })
        #expect(rig.desk.state.placed?.window == finder)
        #expect(rig.windows.window(finder.key)?.frame == phoneArea)
    }
}
