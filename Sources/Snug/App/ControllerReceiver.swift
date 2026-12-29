import AppKit
import Carbon.HIToolbox
import ControllerCore
import SnugCore
import SnugSystem

/// 被控端的限次试验随主应用退出，不安装独立助手。未显式指定本轮的双方时不建立监听。
@MainActor
final class ControllerReceiver {
    enum Copy {
        static let trial = "试用"
        static let switched = "已切换窗口"
        static let space = "已切换桌面"
        static let captured = "截图已复制到远端剪贴板"
        static let input = "已切换输入源"
        static let gap = "操作次序不符，请在两端重新开始试用"
        static let pending = "操作结果待确认"
    }

    private var gate: PilotSession
    private var queue: PilotQueue
    private let state: AppState
    private var port: CFMachPort?
    private let deadline = Pilot.now + 300_000
    private var stopping = false
    private var trailing: Task<Void, Never>?
    private var pending = false
    private var grantedAt: UInt64?
    private var source: (generation: UUID, pid: pid_t, started: Date)?
    private let allowInput: Bool
    private var inputPair = InputPair()
    private var epoch = 0
    private var screenshot: Process?

    private init(pair: PilotPair, expected: String, state: AppState, input: Bool) {
        queue = PilotQueue(pair)
        gate = PilotSession(expected: expected)
        self.state = state
        allowInput = input
    }

    static func enabled(state: AppState) -> ControllerReceiver? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let config = PilotReceiverConfig(ProcessInfo.processInfo.environment, otherInstance: other),
              state.accessibilityTrusted, CGPreflightPostEventAccess() else { return nil }
        let rx = ControllerReceiver(pair: config.pair, expected: config.name, state: state, input: config.allowInput)
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: Self.callback,
                                           userInfo: Unmanaged.passUnretained(rx).toOpaque()) else {
            Log.warn("receiver unavailable")
            return nil
        }
        rx.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return rx
    }

    func stop() {
        guard !stopping else { return }
        stopping = true
        grantedAt = nil
        cancelScreenshot()
        epoch += 1
        queue.cancel()
        state.controllerFeedback = nil
        guard queue.draining, let port, CGEvent.tapIsEnabled(tap: port) else { return closeTap() }
        // 不重开系统已停用的监听，不向会话补键。漏掉尾部时有界退出。
        let limit = Pilot.now + 3000
        trailing = Task { @MainActor [self] in
            while queue.draining && Pilot.now < limit && CGEvent.tapIsEnabled(tap: port) {
                do { try await Task.sleep(for: .milliseconds(20)) } catch { break }
            }
            closeTap()
        }
    }

    func finish() async {
        stop()
        await trailing?.value
    }

    private func closeTap() {
        if queue.draining { Log.warn("receiver release unconfirmed") }
        if let port { CFMachPortInvalidate(port) }
        port = nil
    }

    func sample(_ session: RemoteSession, changes: [SessionTransition]) {
        guard port != nil, !stopping else { return }
        if Pilot.now >= deadline || !state.accessibilityTrusted || changes.contains(.interrupted) || changes.contains(.ended) {
            stop()
            return
        }
        let observation = session.tracked?.observation
        let active = session.isConnected && session.owner?.logName == "UU" && observation?.present == true
        let read = UInt64((observation?.controllerReadStart ?? 0) * 1000)
        if let source {
            guard let observation, !observation.inputSuspended, source.generation == observation.inputGeneration,
                  source.pid == observation.inputPID, source.started == observation.inputProcessStart else { return stop() }
            if !gate.permits(UInt64(ProcessInfo.processInfo.systemUptime * 1000)) {
                grantedAt = nil
                cancelScreenshot()
                epoch += 1
                queue.cancel()
            }
        }
        gate.sample(active: active, fresh: observation?.controllersFresh == true, names: session.observedControllers, now: read)
        if source == nil, let observation, !observation.inputSuspended, let generation = observation.inputGeneration,
           let pid = observation.inputPID, let started = observation.inputProcessStart,
           gate.permits(UInt64(ProcessInfo.processInfo.systemUptime * 1000)) {
            source = (generation, pid, started)
        }
        if authorized {
            if grantedAt == nil { grantedAt = Pilot.now }
        } else {
            grantedAt = nil
            cancelScreenshot()
            epoch += 1
            queue.cancel()
            state.controllerFeedback = nil
        }
    }

    func keyboardChanged(_ previous: KeyboardMode) {
        let ready = state.keyboardService == .applied && state.keyboard.mode != .off
        guard grantedAt != nil, queue.keyboardChanged(active: ready, changed: previous != state.keyboard.mode) else { return }
        grantedAt = nil
        epoch += 1
        cancelScreenshot()
        state.controllerFeedback = nil
    }

    private var authorized: Bool {
        !stopping && source != nil && port != nil && !state.quitting && state.accessibilityTrusted && Pilot.now < deadline && gate.permits(UInt64(ProcessInfo.processInfo.systemUptime * 1000))
            && state.keyboardService == .applied && state.keyboard.mode != .off
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        let pass = Unmanaged.passUnretained(event)
        guard let info else { return pass }
        let owner = Unmanaged<ControllerReceiver>.fromOpaque(info).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MainActor.assumeIsolated { owner.stop() }
            return pass
        }
        guard let i = [105,107,113,106,64,79,80,90].firstIndex(of: Int(event.getIntegerValueField(.keyboardEventKeycode))) else { return pass }
        let pid = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventSourceUnixProcessID))
        guard let source = MainActor.assumeIsolated({ owner.source }), source.pid == pid else { return pass }
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &bytes, UInt32(bytes.count)))
        guard length > 0, String(decoding: bytes.prefix(length), as: UTF8.self) ==
                "/Applications/UURemote.app/Contents/Helpers/UURemoteServer",
              ProcessIdentity.start(pid) == source.started else {
            MainActor.assumeIsolated {
                Log.warn("receiver stopped: source identity unavailable")
                owner.queue.sourceLost()
                owner.stop()
            }
            return pass
        }
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let eventTime = event.timestamp / 1_000_000
        let consumed = MainActor.assumeIsolated {
            return owner.receive(13 + i, down: type == .keyDown, repeated: repeated, at: eventTime)
        }
        return consumed ? nil : pass
    }

    private func receive(_ code: Int, down: Bool, repeated: Bool, at eventTime: UInt64) -> Bool {
        let grant = authorized ? grantedAt : nil
        let lost = queue.lostFrame
        let result = queue.edge(code, down: down, repeated: repeated, at: eventTime, delivered: Pilot.now, since: grant)
        guard let slot = result.slot else {
            if !lost && queue.lostFrame {
                epoch += 1
                cancelScreenshot()
                queue.cancel()
                state.controllerFeedback = Copy.gap
                Log.warn("receiver rejected=sequence")
            }
            return result.consume
        }
        state.controllerFeedback = "\(Copy.trial) \(slot)　" + Copy.pending
        Log.info("receiver slot=\(slot) received=1")
        drain()
        return true
    }

    private func drain() {
        guard !pending, authorized else { return }
        let next = queue.next(at: Pilot.now)
        for slot in queue.expired {
            Log.warn("receiver slot=\(slot) attempt=0 reason=expired")
        }
        guard let action = next else { return }
        let slot = action.slot
        let intent = action.intent
        let generation = epoch
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { pending = false; drain() }
            guard authorized, epoch == generation else { return }
            let ok: Bool
            let summary: String
            // 组合键的修饰键仍由 UU 传递。等它们自然松开，避免叠加在远端快捷键上。
            guard await modifiersReleased(generation), epoch == generation, authorized, action.fresh(at: Pilot.now) else {
                Log.warn("receiver slot=\(slot) attempt=0 reason=cancelled")
                return
            }
            Log.info("receiver slot=\(slot) action=\(intent) attempt=1")
            switch intent {
            case .previousSpace, .nextSpace:
                ok = await switchSpace(action, generation)
                summary = Copy.space
            case .region:
                ok = await captureRegion(action, generation)
                summary = Copy.captured
            case .switchApplication:
                ok = await switchApplication(action, generation)
                summary = Copy.switched
            case .switchInputSource:
                let source = allowInput && state.keyboard.mode == .windows ? await switchInput(action, generation) : nil
                ok = source != nil
                summary = Copy.input + "　" + (source ?? "")
            }
            guard epoch == generation, authorized else { return }
            if slot == queue.count {
                state.controllerFeedback = "\(Copy.trial) \(slot)　" + (ok ? summary : Copy.pending)
            }
            Log.info("receiver slot=\(slot) action=\(intent) observed=\(ok)")
        }
    }

    private func clear(_ key: CGKeyCode? = nil) -> Bool {
        MacKeyState.clear(action: key, flags: {
            CGEventSource.flagsState($0 == 0 ? .combinedSessionState : .hidSystemState).rawValue
        }, key: { CGEventSource.keyState($0 == 0 ? .combinedSessionState : .hidSystemState, key: $1) })
    }

    /// 完成准备后再校验。已开始发送的按下和抬起必须成对完成。
    private func mayPerform(_ action: PilotQueue.Action, _ generation: Int, key: CGKeyCode? = nil) -> Bool {
        guard let source, epoch == generation, CGPreflightPostEventAccess(), AXIsProcessTrusted(),
              ProcessIdentity.start(source.pid) == source.started, clear(key) else { return false }
        return authorized && action.fresh(at: Pilot.now)
    }

    private func modifiersReleased(_ generation: Int) async -> Bool {
        let limit = Pilot.now + 850
        while epoch == generation && authorized && Pilot.now < limit {
            if clear() { return true }
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return false }
        }
        return false
    }

    private func switchSpace(_ action: PilotQueue.Action, _ generation: Int) async -> Bool {
        guard authorized, CGPreflightPostEventAccess() else { return false }
        let key: CGKeyCode = action.intent == .previousSpace ? 123 : 124
        let steps: [(CGKeyCode, Bool, CGEventFlags)] = [
            (59, true, .maskControl), (key, true, .maskControl),
            (key, false, .maskControl), (59, false, [])
        ]
        let events = steps.compactMap { code, down, flags -> CGEvent? in
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = flags
            return event
        }
        guard events.count == steps.count else { return false }
        let witness = SpaceWitness()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(witness, selector: #selector(SpaceWitness.changed),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        defer { center.removeObserver(witness) }
        guard mayPerform(action, generation, key: key) else { return false }
        for event in events { event.post(tap: .cgSessionEventTap) }
        let limit = Pilot.now + 1400
        while epoch == generation && authorized && Pilot.now < limit {
            if witness.observed { return true }
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return false }
        }
        return false
    }

    private func cancelScreenshot() {
        if let screenshot, screenshot.isRunning { screenshot.terminate() }
    }

    private func captureRegion(_ action: PilotQueue.Action, _ generation: Int) async -> Bool {
        guard authorized, CGPreflightScreenCaptureAccess(), screenshot == nil else { return false }
        let board = NSPasteboard.general
        let start = board.changeCount
        let job = Process()
        job.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        job.arguments = ["-i", "-c", "-s"]
        job.standardInput = FileHandle.nullDevice
        job.standardOutput = FileHandle.nullDevice
        job.standardError = FileHandle.nullDevice
        guard CGPreflightScreenCaptureAccess(), mayPerform(action, generation) else { return false }
        do { try job.run() } catch { return false }
        screenshot = job
        defer { cancelScreenshot(); screenshot = nil }
        let limit = Pilot.now + 25_000
        while job.isRunning {
            guard epoch == generation, authorized, Pilot.now < limit else { return false }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        // 不读取图片或其他剪贴板内容。取消选区、无权限或类型不符均不报成功。
        return job.terminationStatus == 0 && board.changeCount != start &&
            board.availableType(from: [.png, .tiff]) != nil
    }

    private func front() -> (pid_t, AXUIElement)? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.05)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        return (app.processIdentifier, window as! AXUIElement)
    }

    private func switchApplication(_ action: PilotQueue.Action, _ generation: Int) async -> Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.lwouis.alt-tab-macos").count == 1,
              let before = front(), authorized, clear(48)
        else { return false }
        let steps: [(CGKeyCode, Bool, CGEventFlags)] = [(58,true,.maskAlternate), (48,true,.maskAlternate),
                                                        (48,false,.maskAlternate), (58,false,[])]
        let events = steps.compactMap { key, down, flags -> CGEvent? in
            let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            e?.flags = flags
            return e
        }
        guard events.count == steps.count else { return false }
        guard mayPerform(action, generation, key: 48) else { return false }
        for e in events { e.post(tap: .cgSessionEventTap) }
        do { try await Task.sleep(for: .milliseconds(450)) } catch { return false }
        guard let after = front() else { return false }
        return before.0 != after.0 || !CFEqual(before.1, after.1)
    }

    private func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? T
    }

    private func switchInput(_ action: PilotQueue.Action, _ generation: Int) async -> String? {
        let abc = "com.apple.keylayout.ABC"
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id: String = property(current, kTISPropertyInputSourceID),
              let sources = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        var choices: [String:TISInputSource] = [:]
        for source in sources {
            guard let key: String = property(source, kTISPropertyInputSourceID),
                  let selectable: Bool = property(source, kTISPropertyInputSourceIsSelectCapable), selectable,
                  let enabled: Bool = property(source, kTISPropertyInputSourceIsEnabled), enabled,
                  let category: String = property(source, kTISPropertyInputSourceCategory),
                  category == (kTISCategoryKeyboardInputSource as String) else { continue }
            let languages: [String] = property(source, kTISPropertyInputSourceLanguages) ?? []
            if key == abc || languages.contains(where: { $0 == "zh" || $0.hasPrefix("zh-") }) { choices[key] = source }
        }
        guard let wanted = inputPair.next(current: id, abc: abc, chinese: choices.keys.filter { $0 != abc }),
              let source = choices[wanted], state.keyboard.mode == .windows,
              mayPerform(action, generation), TISSelectInputSource(source) == noErr else { return nil }
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return nil }
        guard let result = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let actual: String = property(result, kTISPropertyInputSourceID), actual == wanted else { return nil }
        return property(result, kTISPropertyLocalizedName)
    }
}


@MainActor
private final class SpaceWitness: NSObject {
    private(set) var observed = false
    @objc func changed(_ note: Notification) { observed = true }
}
