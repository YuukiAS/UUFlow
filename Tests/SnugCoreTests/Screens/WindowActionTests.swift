import Foundation
import Testing
@testable import SnugCore

@MainActor
struct WindowActionTests {
    @Test func lostAuthorityWhileRestoring() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        let trusted = Locked(true)
        rig.set.mayOperate = { trusted.withLock { $0 } }
        rig.windows.onMove { _ in trusted.withLock { $0 = false } }
        rig.desk.close(finder)
        await rig.desk.idle()
        #expect(!rig.journal.all.contains("close 8"))
        #expect(rig.desk.state.closing.isEmpty)
    }

    @Test func quitAfterRetirement() async throws {
        let rig = try Rig()
        await rig.ready()
        let app = rig.apps.run(AppInfo(bundleID: "test", name: "App", path: nil), pid: 600)
        rig.desk.quit(app)
        rig.set.setWishes([])
        await rig.desk.idle()
        #expect(!rig.journal.all.contains("quit 600"))
        #expect(rig.desk.state.quitting.isEmpty)
    }

    @Test func singleWindowAndEntireAppCannotRace() async throws {
        let rig = try Rig()
        await rig.ready()
        let app = rig.apps.run(AppInfo(bundleID: "test", name: "App", path: nil), pid: 10, windows: [ghostty])
        rig.desk.close(ghostty)
        rig.desk.quit(app)
        await rig.desk.idle()
        #expect(rig.journal.all == ["close 7"])
    }

    @Test func releaseOverDifferentTarget() {
        var t = TouchTranslator()
        let frame = CGRect(x: 0, y: 0, width: 900, height: 540)
        var region = TouchRegion(frame: frame, scale: 1, closeButton: CloseButton(
            frame: CGRect(x: 8, y: 30, width: 14, height: 14), window: 7, windowFrame: frame))
        let p = CGPoint(x: 14, y: 36)
        for changed in [true, false] {
            _ = t.handle(TouchInput(.press, at: p, time: 0), in: region)
            if changed { region.closeButton?.window = 8 }
            let up = t.handle(TouchInput(.release, at: changed ? p : .zero, time: 0.1), in: region)
            #expect(!up.passOriginal && up.commands.isEmpty)
        }
    }

    private func presented(_ stage: WindowAction.Stage = .menu) async throws -> Rig {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.journal.clear()
        rig.set.beginAction(stage, on: .phone, window: ghostty)
        await rig.set.idle()
        #expect(rig.set.state.action?.stage == stage)
        return rig
    }

    @Test(arguments: [WindowAction.Stage.menu, .close, .quit])
    func lostFocusInvalidatesOldControls(_ stage: WindowAction.Stage) async throws {
        let rig = try await presented(stage)
        let old = try #require(rig.set.state.action)
        rig.windows.front.withLock { $0 = nil }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.set.state.action?.stage == .unavailable)
        #expect(!rig.desk.state.listVisible && rig.desk.state.placed?.window == ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.set.verifyPlacement()
        await rig.set.idle()
        rig.set.respond(to: old, choosing: .close)
        rig.set.respond(to: old, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.set.state.action == nil)
        rig.set.beginAction(.menu, on: .phone, window: ghostty)
        await rig.set.idle()
        let menu = try #require(rig.set.state.action)
        rig.set.respond(to: menu, choosing: .close)
        await rig.set.idle()
        let fresh = try #require(rig.set.state.action)
        rig.set.respond(to: old, choosing: .sending)
        rig.set.respond(to: fresh, choosing: .sending)
        rig.set.respond(to: fresh, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.filter { $0 == "close 7" }.count == 1)
    }

    @Test func restartedTargetBeforeDispatch() async throws {
        let rig = try await presented(.close)
        let action = try #require(rig.set.state.action)
        rig.windows.launch.withLock { $0.addTimeInterval(1) }
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        #expect(rig.set.state.action?.stage == .unavailable)
    }

    @Test(arguments: [WindowAction.Stage.close, .quit])
    func compareScopeOnlyForApp(_ stage: WindowAction.Stage) async throws {
        let rig = try await presented(stage)
        let action = try #require(rig.set.state.action)
        let duplicate = WindowInfo(key: WindowKey(pid: 10, id: 44), app: ghostty.app,
                                   bundleID: ghostty.bundleID, title: ghostty.title)
        rig.windows.add(duplicate.key, frame: ghosttyHome, info: duplicate)
        rig.windows.front.withLock { $0 = finder.key }
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("close 7") == (stage == .close))
        #expect(!rig.journal.all.contains("quit 10"))
    }

    @Test func unassociatedDialogStopsWaiting() async throws {
        let rig = try await presented(.close)
        let action = try #require(rig.set.state.action)
        let key = WindowKey(pid: ghostty.key.pid, id: 111)
        let start = rig.timeline.now
        rig.windows.add(key, frame: ghosttyHome)
        rig.windows.onClose(ghostty.key, .hides)
        rig.windows.onMove { [windows = rig.windows] _ in windows.ask(key, answeredAfter: 20) }
        var disappeared = false
        rig.set.onGone = { _ in disappeared = true }
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("close 7"))
        #expect(!disappeared)
        #expect(rig.timeline.now - start < 20)
        #expect(rig.set.state.action == nil && rig.set.state.closing.isEmpty)
        #expect(!rig.journal.all.contains { $0.hasPrefix("move 111") })
    }

    @Test func originalPromptHasNoRightOverNewRequest() async throws {
        let rig = try Rig()
        let watcher = RequestWatcher(windows: rig.windows, timeline: rig.timeline)
        let request = RequestWatcher.Request.close(ghostty.key)
        let old = UUID(), fresh = UUID()
        var sent = 0
        watcher.watch(request, token: old) {
            if watcher.owns(request, old) { sent += 1 }
        }
        let previous = watcher.running
        watcher.watch(request, token: fresh) {
            for task in previous { await task.value }
            #expect(!watcher.owns(request, old))
            #expect(watcher.owns(request, fresh))
            if watcher.owns(request, fresh) { sent += 1 }
        }
        for task in watcher.running { await task.value }
        #expect(sent == 1)
        #expect(!watcher.owns(request, fresh))
    }

    @Test func promptCancellationDoesNotRepeatClose() async throws {
        let rig = try await presented(.close)
        let action = try #require(rig.set.state.action)
        rig.windows.onClose(ghostty.key, .asks(after: 3, save: false))
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(rig.set.state.action == nil && rig.set.state.closing.isEmpty)
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        #expect(rig.journal.all.filter { $0 == "close 7" }.count == 1)
        #expect(rig.desk.state.closeButton != nil)
    }

    @Test(arguments: [WindowAction.Stage.close, .quit])
    func focusLossDuringRestore(_ stage: WindowAction.Stage) async throws {
        let rig = try await presented(stage)
        let action = try #require(rig.set.state.action)
        rig.windows.onMove { [windows = rig.windows] _ in windows.front.withLock { $0 = nil } }
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 7") && !rig.journal.all.contains("quit 10"))
        #expect(rig.set.state.action?.stage == .unavailable)
        #expect(rig.desk.state.placed?.window.key == ghostty.key && !rig.desk.state.listVisible)
    }

    @Test func restartBeforeFirstScopeRead() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.set.beginAction(.quit, on: .phone, window: ghostty)
        rig.windows.launch.withLock { $0.addTimeInterval(1) }
        await rig.set.idle()
        #expect(rig.set.state.action?.stage == .unavailable)
    }

    @Test func previewNeverBecomesReconnectPreference() async throws {
        let rig = try Rig()
        func connect() {
            rig.set.setSessionWishes([rig.desk.wish], owner: "remote", controllers: ["phone"])
        }
        connect()
        await rig.set.idle()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        let display = try #require(rig.desk.state.display)
        let before = try #require(rig.displays.width(display))
        rig.set.beginAction(.menu, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.tool(try #require(rig.set.state.action), .size)
        rig.set.tool(try #require(rig.set.state.action), .trySize(.room))
        await rig.set.idle()
        #expect(rig.displays.width(display) != before)
        rig.set.setSessionWishes([], owner: "remote", controllers: [])
        await rig.set.idle()
        connect()
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        let resumed = try #require(rig.desk.state.display)
        #expect(rig.displays.width(resumed) == before)
    }

    @Test func noDelayedReplayAcrossContentOrRedButton() {
        let frame = CGRect(x: 0, y: 0, width: 900, height: 540)
        var a = TouchRegion(frame: frame, scale: 1)
        a.target = ghostty.key
        var b = a
        b.target = finder.key
        var c = a
        c.workspaceRevision += 1
        var button = a
        button.closeButton = CloseButton(frame: CGRect(x: 8, y: 30, width: 14, height: 14), window: 7, windowFrame: frame)
        let point = CGPoint(x: 14, y: 36)
        for later in [b, c, button] {
            var tap = TouchTranslator()
            _ = tap.handle(TouchInput(.press, at: point, time: 0), in: a)
            let up = tap.handle(TouchInput(.release, at: point, time: 0.1), in: later)
            #expect(!up.passOriginal && up.commands.isEmpty)
        }
        var drag = TouchTranslator()
        _ = drag.handle(TouchInput(.press, at: point, time: 0), in: button)
        let move = drag.handle(TouchInput(.drag, at: .zero, time: 0.6), in: button)
        #expect(!move.passOriginal && move.commands.isEmpty)
        #expect(!drag.handle(TouchInput(.release, at: .zero, time: 0.8), in: button).passOriginal)
    }

    @Test(arguments: [true, false])
    func closeIsNotAutomaticReplacement(_ hide: Bool) async throws {
        let rig = try await presented(.close)
        if hide { rig.windows.onClose(ghostty.key, .hides) }
        let action = try #require(rig.set.state.action)
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        let another = WindowKey(pid: 10, id: 54)
        rig.windows.add(another, frame: ghosttyHome)
        rig.windows.front.withLock { $0 = another }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(!rig.journal.all.contains { $0.hasPrefix("move 54") || $0 == "focus 54" })
        #expect(rig.set.state.desks[.phone]?.waitingForReplacement == false)
        #expect(rig.desk.state.placed == nil)
        #expect(rig.record == nil)
    }

    @Test func losesFocusAtFinalScopeRead() async throws {
        let rig = try await presented(.close)
        rig.windows.beforeClaim.withLock { hook in
            hook = { [front = rig.windows.front] in front.withLock { $0 = nil } }
        }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 7"))
    }

    @Test func focusLossWaitingForNativePrompt() async throws {
        let rig = try await presented(.close)
        rig.windows.onClose(ghostty.key, .asks(after: 3, save: false))
        rig.set.onChange = { [front = rig.windows.front] state in
            if state.action?.stage == .waiting { front.withLock { $0 = nil } }
        }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(rig.set.state.action?.stage == .unavailable)
        #expect(!rig.journal.all.contains("focus 7"))
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        #expect(rig.journal.all.filter { $0 == "close 7" }.count == 1)
        if let pending = rig.set.state.action {
            rig.set.respond(to: pending, choosing: nil)
            #expect(rig.set.state.action?.id == pending.id)
        }
    }

    @Test func railsRetainPositionsWhenFocusChanges() {
        var desk = Desk.State()
        desk.recent = [ghostty, finder, safari]
        for current in desk.recent {
            desk.placed = Desk.Placed(window: current, zoom: 0)
            #expect(desk.railWindows(limit: 3).map(\.key) == desk.recent.map(\.key))
        }
    }

    @Test(arguments: ["cancel", "save", "lost", "unknown", "restart", "late"])
    func preflightSaveOnlyContinuesOriginal(_ result: String) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.windows.edited.withLock { $0[ghostty.key] = true }
        rig.journal.clear()
        rig.set.beginAction(.close, on: .phone, window: ghostty)
        await rig.set.idle()
        let confirmation = try #require(rig.set.state.action)
        rig.set.respond(to: confirmation, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.isEmpty)
        let waiting = try #require(rig.set.state.action)
        #expect(waiting.id != confirmation.id && waiting.canEditHere)
        rig.set.respond(to: waiting, choosing: .editing)
        await rig.set.idle()
        let editing = try #require(rig.set.state.action)
        #expect(editing.stage == .editing && editing.id != waiting.id)
        rig.set.respond(to: waiting, choosing: nil)
        #expect(rig.set.state.action == editing)
        if result == "cancel" || result == "late" { rig.set.respond(to: editing, choosing: nil) }
        if result == "late" {
            rig.set.beginAction(.close, on: .phone, window: ghostty)
            await rig.set.idle()
            let fresh = try #require(rig.set.state.action)
            rig.set.respond(to: waiting, choosing: .sending)
            #expect(rig.set.state.action?.id == fresh.id)
        }
        if result == "lost" { rig.windows.front.withLock { $0 = nil } }
        if result == "restart" { rig.windows.launch.withLock { $0.addTimeInterval(1) } }
        rig.windows.edited.withLock { $0[ghostty.key] = result == "unknown" ? nil : false }
        for _ in 0..<2 {
            rig.set.verifyAction()
            await rig.set.idle()
        }
        #expect(rig.journal.all.filter { $0 == "close 7" }.count == (result == "save" ? 1 : 0))
        if result == "lost" { #expect(rig.set.state.action?.stage == .unavailable) }
    }

    @Test(arguments: ["save", "cancel", "pick", "other", "denied"])
    func backgroundPromptReturnsAfterFocusLoss(_ answer: String) async throws {
        let save = answer == "save"
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        rig.set.showList(on: .phone)
        await rig.set.idle()
        rig.windows.front.withLock { $0 = finder.key }
        rig.windows.onClose(safari.key, .asks(after: answer == "other" ? 30 : 4, save: save))
        rig.set.beginAction(.close, on: .phone, window: safari)
        await rig.set.idle()
        rig.set.onChange = { [windows = rig.windows] state in
            if state.action?.stage == .waiting && state.desks[.phone]?.placed?.window.key == safari.key {
                windows.front.withLock { $0 = nil }
            }
        }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        rig.timeline.advance(6)
        rig.windows.front.withLock { $0 = finder.key }
        if answer == "other" {
            rig.set.verifyAction()
            await rig.set.idle()
            rig.set.showList(on: .phone)
            await rig.set.idle()
            await rig.pull(finder)
            rig.set.verifyPlacement()
            await rig.set.idle()
            #expect(rig.windows.window(safari.key)?.fullScreen == false)
            rig.timeline.advance(35)
            rig.set.verifyPlacement()
            await rig.set.idle()
            #expect(rig.windows.window(safari.key)?.fullScreen == true)
            #expect(!rig.desk.state.listVisible)
            return
        }
        if !save { rig.windows.refuseStateChange(true) }
        for i in 0..<3 {
            rig.set.verifyPlacement()
            await rig.set.idle()
            rig.windows.refuseStateChange(false)
            if i == 0 && (answer == "pick" || answer == "denied") {
                rig.set.showList(on: .phone)
                await rig.set.idle()
                if answer == "denied" { rig.windows.refuseFocus(safari.key) }
                await rig.pull(safari)
                if answer == "pick" { rig.windows.front.withLock { $0 = safari.key } }
            }
        }
        if answer == "pick" {
            #expect(rig.desk.state.placed?.window.key == safari.key)
            #expect(!rig.desk.state.listVisible)
            #expect(rig.windows.window(safari.key)?.fullScreen == false)
            return
        }
        if save { #expect(rig.windows.window(safari.key) == nil) }
        else { #expect(rig.windows.window(safari.key)?.fullScreen == true) }
        #expect(rig.leftBehind.allSatisfy { $0.record.window != safari.key })
        #expect(rig.desk.state.placed?.window.key == finder.key)
        #expect(rig.desk.state.listVisible)
        #expect(rig.journal.all.filter { $0 == "close 9" }.count == 1)
    }

    @Test(arguments: [false, true])
    func forceAfterExplicitSaveChecksWhatWasSent(_ editedAgain: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.windows.edited.withLock { $0[ghostty.key] = true }
        rig.set.beginAction(.quit, on: .phone, window: ghostty)
        await rig.set.idle()
        let prompt = try #require(rig.set.state.action)
        rig.apps.run(prompt.app.app, pid: prompt.app.pid)
        rig.apps.onQuit(prompt.app.app, .stalls)
        rig.set.respond(to: prompt, choosing: .sending)
        #expect(rig.set.state.action?.stage == .waitingForSave)
        rig.windows.edited.withLock { $0[ghostty.key] = false }
        rig.set.verifyAction()
        await rig.set.idle()
        #expect(rig.journal.all.contains("quit 10"))
        rig.windows.edited.withLock { $0[ghostty.key] = editedAgain }
        rig.set.showList(on: .phone)
        await rig.set.idle()
        rig.set.requestForceQuit(pid: prompt.app.pid, on: .phone)
        await rig.set.idle()
        let result = try #require(rig.set.state.action)
        #expect(result.stage == (editedAgain ? .unavailable : .force))
        #expect(!rig.journal.all.contains("force 10"))
    }

    @Test(arguments: [false, true])
    func independentCloseDialog(_ save: Bool) async throws {
        let rig = try await presented(.close)
        rig.windows.onClose(ghostty.key, .dialog(after: 3, save: save))
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.journal.all.contains("focus 111"))
        #expect(rig.journal.all.filter { $0 == "close 7" }.count == 1)
        #expect(rig.leftBehind.isEmpty)
        #expect(rig.desk.state.placed?.window.key == (save ? nil : ghostty.key))
    }

    @Test(arguments: [false, true])
    func modalWithoutDocumentIdentityStaysWhereItIs(_ late: Bool) async throws {
        let rig = try await presented(.close)
        let other = WindowKey(pid: ghostty.key.pid, id: 112)
        if late {
            rig.set.onChange = { [windows = rig.windows] state in
                if state.action?.stage == .waiting { windows.add(other, frame: finderHome, info: ghostty) }
            }
        } else { rig.windows.add(other, frame: finderHome, info: ghostty) }
        rig.windows.onClose(ghostty.key, .dialog(after: 3, save: false))
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("focus 111"))
        #expect(!rig.journal.all.contains { $0.hasPrefix("move 111") })
    }

    @Test func menuDoesNotLoseRecheck() async throws {
        let rig = try await presented()
        let initial = try #require(rig.windows.window(ghostty.key)?.frame)
        rig.windows.setFrame(ghostty.key, initial.offsetBy(dx: 48, dy: 0))
        rig.set.displaysChanged()
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: nil)
        await rig.set.idle()
        #expect(rig.windows.window(ghostty.key)?.frame == initial)
    }

    @Test func editingSwallowsRedButtonOnly() {
        var tap = TouchTranslator()
        let frame = CGRect(x: 0, y: 0, width: 900, height: 540)
        var region = TouchRegion(frame: frame, scale: 1, closeButton: CloseButton(
            frame: CGRect(x: 8, y: 30, width: 14, height: 14), window: 7, windowFrame: frame))
        region.actionID = UUID()
        region.editingDocument = true
        for x in [14, 100] {
            let p = CGPoint(x: x, y: 36)
            _ = tap.handle(TouchInput(.press, at: p, time: 0), in: region)
            let up = tap.handle(TouchInput(.release, at: p, time: 0.1), in: region)
            #expect(up.commands == (x == 14 ? [] : [.replayPress, .replayCurrent]))
            #expect(!up.passOriginal)
        }
    }

    @Test func applicationQuitCannotForgetNewEdits() async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        let other = WindowKey(pid: 10, id: 111)
        rig.windows.add(other, frame: ghosttyHome, info: ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.windows.edited.withLock { $0 = [ghostty.key: true, other: false] }
        rig.set.beginAction(.quit, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        rig.windows.edited.withLock { $0[other] = true }
        rig.set.verifyAction()
        await rig.set.idle()
        rig.windows.edited.withLock { $0 = [ghostty.key: false] }
        rig.set.verifyAction()
        await rig.set.idle()
        #expect(!rig.journal.all.contains("quit 10"))
    }

    @Test(arguments: [true, false])
    func confirmedExitMustNotInheritIntoAnotherDocument(_ force: Bool) async throws {
        let rig = try await presented(.quit)
        let prompt = try #require(rig.set.state.action)
        rig.apps.run(prompt.app.app, pid: prompt.app.pid)
        rig.apps.onQuit(prompt.app.app, force ? .stalls : .slow(after: 13))
        rig.set.respond(to: prompt, choosing: .sending)
        await rig.set.idle()
        if force {
            rig.set.showList(on: .phone)
            await rig.set.idle()
            rig.set.requestForceQuit(pid: prompt.app.pid, on: .phone)
            await rig.set.idle()
            let confirmation = try #require(rig.set.state.action)
            rig.set.respond(to: confirmation, choosing: .sending)
            await rig.set.idle()
            #expect(rig.journal.all.contains("force 10"))
        }
        rig.set.verifyPlacement()
        await rig.set.idle()
        #expect(rig.windows.window(ghostty.key) == nil)
        #expect(rig.leftBehind.isEmpty)
        #expect(rig.record == nil)
    }

    @Test func toolbarDoesNotCoverRemoteWindow() async throws {
        let rig = try Rig()
        let fit = ScreenFit(device: DeviceScreen(width: 640, height: 1334, points: 320),
                            kind: .phone, orientation: .landscape)
        rig.desk.setFit(fit)
        await rig.ready()
        await rig.pull(ghostty)
        let id = try #require(rig.desk.state.display)
        let frame = try #require(rig.windows.window(ghostty.key)?.frame)
        let screen = try #require(rig.displays.bounds(id))
        let visible = try #require(rig.displays.windowArea(id, withHomeBar: false))
        let layout = fit.navigation(screen: screen.size, folded: false)
        #expect(frame.minY == visible.minY + (48 * layout.scale).rounded())
        #expect(frame.minX == visible.minX + layout.width)
        #expect(frame.maxY == visible.maxY)
    }

    @Test func staleScopeCannotStrandOverlay() async throws {
        let rig = try await presented(.close)
        let old = try #require(rig.set.state.action)
        rig.windows.launch.withLock { $0.addTimeInterval(3) }
        for _ in 0..<3 {
            rig.set.verifyAction()
            await rig.set.idle()
        }
        #expect(rig.set.state.action == nil)
        rig.set.respond(to: old, choosing: .sending)
        #expect(!rig.journal.all.contains("close 7"))
    }

    @Test func missingOnceIsNotConfirmation() async throws {
        let rig = try await presented(.close)
        rig.windows.onClose(ghostty.key, .stalls)
        rig.set.onChange = { [windows = rig.windows] state in
            if state.action?.stage == .waiting { windows.transientMiss.withLock { $0 = ghostty.key } }
        }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        #expect(rig.desk.state.notice == .windowUnresponsive(app: ghostty.app))
        #expect(rig.record != nil)
    }

    @Test(arguments: [true, false])
    func promptRestoresOriginalSelection(_ parked: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        if parked { await rig.pull(ghostty) }
        await rig.pull(finder)
        rig.set.showList(on: .phone)
        await rig.set.idle()
        rig.windows.front.withLock { $0 = finder.key }
        rig.windows.onClose(ghostty.key, .asks(after: 3, save: false))
        rig.set.beginAction(.close, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("close 7"))
        #expect(rig.desk.state.placed?.window.key == finder.key)
        #expect(rig.desk.state.listVisible)
        if !parked { #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome) }
    }

    @Test func cancellingDialogDoesNotLeaveBehindAnUnrelatedDocument() async throws {
        let rig = try await presented(.quit)
        let action = try #require(rig.set.state.action)
        rig.apps.run(action.app.app, pid: action.app.pid)
        rig.apps.onQuit(action.app.app, .asks(111, dialog: true, answer: .cancel(after: 3)))
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("quit 10"))
        #expect(rig.leftBehind.allSatisfy { $0.record.window.id != 111 })
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
    }

    @Test(arguments: [true, false])
    func fullscreenRecoveredAfterRefusalOrCancellation(_ refuse: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(finder)
        rig.set.showList(on: .phone)
        await rig.set.idle()
        rig.windows.front.withLock { $0 = finder.key }
        if refuse {
            rig.windows.beforeClaim.withLock { $0 = { [windows = rig.windows] in windows.front.withLock { $0 = nil } } }
        }
        rig.windows.onClose(safari.key, .asks(after: 3, save: false))
        rig.set.beginAction(.close, on: .phone, window: safari)
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("close 9") != refuse)
        #expect(rig.windows.window(safari.key)?.fullScreen == true)
        #expect(rig.desk.state.placed?.window.key == finder.key)
        #expect(rig.desk.state.listVisible)
    }

    @Test func blockedInputCannotReclaimPlacement() async throws {
        let rig = try await presented(.close)
        let allowed = Locked(true)
        rig.set.mayRequestAction = { _ in allowed.withLock { $0 } }
        rig.windows.onMove { _ in allowed.withLock { $0 = false } }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 7"))
        #expect(rig.windows.window(ghostty.key)?.frame == ghosttyHome)
    }

    @Test(arguments: [true, false])
    func closeFollowsVisibleFocusNotMostRecent(_ hideLast: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        await rig.pull(finder)
        await rig.pull(safari)
        if hideLast { rig.windows.hide(finder.key) }
        rig.windows.front.withLock { $0 = safari.key }
        rig.set.beginAction(.close, on: .phone, window: safari)
        await rig.set.idle()
        rig.set.onChange = { [windows = rig.windows] state in
            if state.action?.stage == .waiting { windows.front.withLock { $0 = ghostty.key } }
        }
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        await rig.set.idle()
        #expect(rig.journal.all.contains("close 9"))
        #expect(rig.desk.state.placed?.window.key == ghostty.key)
        #expect(!rig.desk.state.listVisible)
    }

    @Test func scopeChangeDuringRestore() async throws {
        let rig = try await presented(.quit)
        let action = try #require(rig.set.state.action)
        rig.windows.onMove { [windows = rig.windows] _ in
            windows.add(WindowKey(pid: 10, id: 222), frame: ghosttyHome, info: ghostty)
        }
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("quit 10"))
        #expect(rig.set.state.quitting.isEmpty)
    }

    @Test func switchAwayAndBackCannotRestoreConfirmation() async throws {
        let rig = try await presented(.close)
        let action = try #require(rig.set.state.action)
        rig.set.setSessionWishes([rig.desk.wish], owner: "remote", controllers: ["phone"], streamedDisplay: 102)
        rig.set.setSessionWishes([rig.desk.wish], owner: "remote", controllers: ["phone"], streamedDisplay: 101)
        rig.set.respond(to: action, choosing: .sending)
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 7"))
    }

    @Test(arguments: [true, false])
    func editRequiresFocusOnTheDocument(_ before: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.windows.edited.withLock { $0[ghostty.key] = true }
        rig.set.beginAction(.close, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        let waiting = try #require(rig.set.state.action)
        if before { rig.windows.front.withLock { $0 = finder.key } }
        rig.set.respond(to: waiting, choosing: .editing)
        await rig.set.idle()
        if !before {
            #expect(rig.set.state.action?.stage == .editing)
            rig.windows.front.withLock { $0 = finder.key }
            rig.set.verifyAction()
            await rig.set.idle()
        }
        #expect(rig.set.state.action?.stage == .unavailable)
        rig.windows.edited.withLock { $0[ghostty.key] = false }
        rig.set.verifyAction()
        await rig.set.idle()
        #expect(!rig.journal.all.contains("close 7"))
    }

    @Test(arguments: ["cancel", "expire", "keep", "lost", "after", "brief"])
    func previewFromLibrary(_ outcome: String) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        let before = rig.displays.width(101)
        rig.set.showList(on: .phone)
        await rig.set.idle()
        rig.set.beginAction(.menu, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.tool(try #require(rig.set.state.action), .size)
        #expect(rig.set.state.showsLibrary(on: .phone))
        if outcome == "lost" {
            rig.windows.onMove { [windows = rig.windows] _ in windows.front.withLock { $0 = nil } }
        }
        rig.set.tool(try #require(rig.set.state.action), .trySize(.room))
        await rig.set.idle()
        let preview = try #require(rig.set.state.action)
        if outcome == "lost" {
            #expect(preview.stage == .unavailable && rig.set.state.showsLibrary(on: .phone))
            #expect(rig.displays.width(101) == before)
            return
        }
        guard case .preview = preview.stage else { Issue.record("预览未出现"); return }
        #expect(!rig.set.state.showsLibrary(on: .phone))
        #expect(rig.desk.state.listVisible)
        if outcome == "after" || outcome == "brief" {
            if outcome == "brief" { rig.windows.nextFocus.withLock { $0 = finder.key } }
            else { rig.windows.front.withLock { $0 = finder.key } }
            rig.set.verifyAction()
            await rig.set.idle()
            #expect(rig.set.state.action?.stage == .unavailable && rig.set.state.showsLibrary(on: .phone))
            #expect(rig.displays.width(101) == before)
            rig.windows.front.withLock { $0 = ghostty.key }
            rig.set.tool(preview, .keep(remember: true))
            await rig.set.idle()
            #expect(rig.displays.width(101) == before)
            return
        }
        switch outcome {
        case "keep": rig.set.tool(preview, .keep(remember: false))
        case "expire":
            rig.timeline.advance(12)
            rig.set.verifyAction()
        default: rig.set.respond(to: preview, choosing: nil)
        }
        await rig.set.idle()
        #expect(rig.set.state.action == nil && rig.set.state.showsLibrary(on: .phone))
        #expect((rig.displays.width(101) == before) == (outcome != "keep"))
    }

    @Test(arguments: ["automatic", "exact", "unavailable", "lost"])
    func automaticSizeUsesWindowMinimum(_ mode: String) async throws {
        let rig = try Rig()
        rig.windows.setMinSize(ghostty.key, width: 574)
        rig.set.setSessionWishes([rig.desk.wish], owner: "remote", controllers: ["phone"])
        await rig.set.idle()
        await rig.pull(ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        var saved = [TouchSize?]()
        rig.set.rememberSize = { _, _, value in saved.append(value); return true }
        func sizes() async throws -> WindowAction {
            rig.set.beginAction(.menu, on: .phone, window: ghostty)
            await rig.set.idle()
            rig.set.tool(try #require(rig.set.state.action), .size)
            return try #require(rig.set.state.action)
        }
        let first = try await sizes()
        #expect(first.currentWidth == 580)
        rig.set.tool(first, .trySize(.room))
        await rig.set.idle()
        rig.set.tool(try #require(rig.set.state.action), .keep(remember: true))
        await rig.set.idle()
        #expect(saved == [.room] && rig.displays.width(101) == 740)
        let second = try await sizes()
        #expect(second.currentWidth == 740)
        rig.displays.switchFails = mode == "unavailable"
        if mode == "lost" {
            rig.windows.onMove { [windows = rig.windows] _ in windows.front.withLock { $0 = nil } }
        }
        rig.set.tool(second, mode == "exact" ? .trySize(.larger) : .automatic)
        await rig.set.idle()
        if mode == "automatic" {
            #expect(rig.displays.width(101) == 580)
            #expect(saved == [.room, nil] && rig.set.state.action == nil)
        } else {
            #expect(saved == [.room] && rig.displays.width(101) == 740)
            #expect(rig.set.state.action?.stage == (mode == "lost" ? .unavailable : .sizeFailed))
        }
    }

    @Test(arguments: [true, false])
    func cannotOfferEditInUnrelatedWindow(_ both: Bool) async throws {
        let rig = try Rig()
        await rig.ready()
        await rig.pull(ghostty)
        let other = WindowKey(pid: 10, id: 111)
        rig.windows.add(other, frame: ghosttyHome, info: ghostty)
        rig.windows.front.withLock { $0 = ghostty.key }
        rig.windows.edited.withLock { $0 = [ghostty.key: both, other: true] }
        rig.set.beginAction(.quit, on: .phone, window: ghostty)
        await rig.set.idle()
        rig.set.respond(to: try #require(rig.set.state.action), choosing: .sending)
        let waiting = try #require(rig.set.state.action)
        #expect(waiting.stage == .waitingForSave && !waiting.canEditHere)
        rig.set.respond(to: waiting, choosing: .editing)
        #expect(rig.set.state.action?.stage != .editing)
        #expect(!rig.journal.all.contains("quit 10"))
    }

    @Test(arguments: [11.99, 12.0, 12.01])
    func previewDeadline(_ elapsed: Double) async throws {
        let rig = try await presented()
        let before = rig.displays.width(101)
        let menu = try #require(rig.set.state.action)
        rig.set.tool(menu, .size)
        await rig.set.idle()
        let sizes = try #require(rig.set.state.action)
        rig.set.tool(sizes, .trySize(.room))
        await rig.set.idle()
        let preview = try #require(rig.set.state.action)
        #expect(rig.displays.width(101) != before)
        rig.timeline.advance(elapsed)
        rig.set.tool(preview, .keep(remember: false))
        await rig.set.idle()
        #expect((rig.displays.width(101) == before) == (elapsed >= 12))
        #expect(rig.set.state.action == nil)
    }
}
