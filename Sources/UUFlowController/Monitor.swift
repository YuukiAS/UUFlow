import AppKit
import ControllerCore
import ControllerPanelKit

@MainActor
final class Monitor {
    typealias T = ControllerText
    private let profile: PilotProfile?
    private let pair: PilotPair?
    private let status = StatusProbe()
    private let cli = URL(fileURLWithPath: "/Applications/UURemote.app/Contents/Helpers/uuyc-cli")
    private var tap: CFMachPort?
    private var window: AXUIElement?
    private var control: AXUIElement?
    private var pid: pid_t?
    private var until: UInt64 = 0
    private var lastSent: UInt64?
    private var disabled = false
    private var retried = false
    var pilot = Pilot(platform: .mac)
    var sample = false
    var onChange: () -> Void = {}

    init(live: Bool) {
        profile = live ? PilotProfile.load() : nil
        pair = live ? PilotPair(ProcessInfo.processInfo.environment["UUFLOW_PILOT"] ?? "") : nil
    }

    var isolated: Bool { profile == nil || pair == nil }
    var needsRestart: Bool { !isolated && (disabled || pilot.exhausted || Pilot.now >= until) }
    var message: String? {
        if sample { return T.preview }
        if isolated { return retried ? T.recheckFailed : T.idle }
        if disabled { return AXIsProcessTrusted() ? T.unavailable : T.denied }
        if needsRestart { return pilot.exhausted && lastSent != nil ? T.lastRequest : T.done }
        if pilot.router.ready, let sent = lastSent, Pilot.now - sent < 2000 { return T.receipt }
        return nil
    }

    func toggleSample() {
        guard isolated else { return }
        retried = false
        sample.toggle()
        if sample { pilot.router.confirm(T.sample) } else { pilot.invalidate(.ended) }
        onChange()
    }

    func action(_ displayed: ShortcutRouter) {
        guard !needsRestart else { return }
        if !sample { refresh(); retried = true }
        let before = pilot.router.destination
        pilot.choose(from: displayed)
        if before != pilot.router.destination { lastSent = nil }
        onChange()
    }

    func start() {
        guard !isolated else { return }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess(),
              let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: Self.callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            disabled = true
            return
        }
        until = Pilot.now + 300_000
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        refresh()
    }

    @objc private func appChanged() { drop(.lostFocus) }

    private func drop(_ why: ShortcutRouter.Reason) {
        window = nil
        pid = nil
        control = nil
        if why != .ended { lastSent = nil }
        status.cancel()
        pilot.invalidate(why)
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private func focused() -> (pid_t, AXUIElement)? {
        guard let profile, let app = NSWorkspace.shared.frontmostApplication, app.isActive,
              app.bundleIdentifier == "com.netease.uuremote",
              app.bundleURL?.path == "/Applications/UURemote.app" else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.03)
        guard let value = attribute(ax, kAXFocusedWindowAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let current = value as! AXUIElement
        AXUIElementSetMessagingTimeout(current, 0.03)
        guard attribute(current, kAXTitleAttribute) as? String == profile.window,
              attribute(current, kAXRoleAttribute) as? String == kAXWindowRole,
              attribute(current, kAXMinimizedAttribute) as? Bool == false else { return nil }
        guard let element = attribute(ax, kAXFocusedUIElementAttribute),
              CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let focus = element as! AXUIElement
        AXUIElementSetMessagingTimeout(focus, 0.03)
        guard let role = attribute(focus, kAXRoleAttribute) as? String,
              [kAXWindowRole, kAXGroupRole, kAXImageRole].contains(role),
              CFEqual(focus, current) || isChild(focus, of: current),
              control == nil || CFEqual(control!, focus) else { return nil }
        control = focus
        return (app.processIdentifier, current)
    }

    private func isChild(_ element: AXUIElement, of window: AXUIElement) -> Bool {
        guard let parent = attribute(element, kAXWindowAttribute),
              CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
        return CFEqual(parent, window)
    }

    private func stillFocused(_ process: pid_t) -> Bool {
        guard let window, let control, let profile,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == process,
              attribute(window, kAXTitleAttribute) as? String == profile.window else { return false }
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 0.01)
        guard let focus = attribute(app, kAXFocusedUIElementAttribute),
              let current = attribute(app, kAXFocusedWindowAttribute) else { return false }
        return CFEqual(focus, control) && CFEqual(current, window)
    }

    private func sameWindow() -> Bool {
        guard let window, let (owner, current) = focused() else { return false }
        return owner == pid && CFEqual(window, current)
    }

    func finish() -> Bool {
        guard tap != nil else { return true }
        stopSending()
        refresh()
        return tap == nil
    }

    func refresh() {
        guard let profile, let tap else { return }
        if needsRestart {
            drop(disabled ? .failure : .ended)
            let router = pilot.router
            guard pilot.canStopListening(at: Pilot.now, held: [48, 123, 124, 1].contains {
                router.awaitingRelease(ShortcutRouter.macKey($0)) && CGEventSource.keyState(.hidSystemState, key: $0)
            }) else { return }
            CFMachPortInvalidate(tap)
            self.tap = nil
            return
        }
        guard CGEvent.tapIsEnabled(tap: tap), AXIsProcessTrusted() else { return tapFailed() }
        guard let (owner, current) = focused() else { return drop(.lostFocus) }
        if let window, owner != pid || !CFEqual(current, window) { drop(.lostFocus) }
        window = current
        pid = owner
        pilot.check(focused: true, at: Pilot.now)
        guard let result = status.poll(cli: cli, id: profile.deviceId) else { return }
        guard result.valid, sameWindow() else { return drop(.untrusted) }
        var held = Set<ShortcutRouter.Key>()
        if !pilot.router.ready {
            for k in UInt16(0)...127 where k != 57 && CGEventSource.keyState(.combinedSessionState, key: k) {
                held.insert(ShortcutRouter.macKey(k))
            }
        }
        pilot.observe(profile.label, at: Pilot.now, measured: result.measured, held: held)
    }

    // 投递失败后依旧需要接住本次 Tab 的重复和松开，下一拍由 refresh 决定何时撤销监听。
    private func stopSending() {
        drop(.failure)
        disabled = true
    }

    private func tapFailed() {
        stopSending()
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
    }

    private func matches(_ flags: CGEventFlags, _ intent: ShortcutRouter.Intent) -> Bool {
        var active = Set<ShortcutRouter.Key>()
        if flags.contains(.maskControl) { active.insert(.leftControl) }
        if flags.contains(.maskShift) { active.insert(.shift) }
        if flags.contains(.maskCommand) { active.insert(.system) }
        if flags.contains(.maskAlternate) { active.insert(.alt) }
        return active == intent.macModifiers
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        let pass = Unmanaged.passUnretained(event)
        guard let info else { return pass }
        let owner = Unmanaged<Monitor>.fromOpaque(info).takeUnretainedValue()
        let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let flags = event.flags
        let eventTime = event.timestamp / 1_000_000
        let physical = event.getIntegerValueField(.eventSourceUnixProcessID) == 0
        let consumed = MainActor.assumeIsolated {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { owner.tapFailed(); return false }
            if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .scrollWheel {
                owner.pilot.router.cancelTap()
                return false
            }
            guard physical else { owner.pilot.router.cancelTap(); return false }
            let down: Bool
            if type == .flagsChanged {
                guard let edge = MacKeyState.edge(key, flags: flags.rawValue) else {
                    owner.pilot.router.cancelTap()
                    if key != 57 { owner.drop(.untrusted) }
                    return false
                }
                down = edge
            } else {
                down = type == .keyDown
            }
            return owner.handle(key, down: down, repeated: repeated, flags: flags, at: eventTime)
        }
        return consumed ? nil : pass
    }

    private func handle(_ raw: UInt16, down: Bool, repeated: Bool, flags: CGEventFlags, at eventTime: UInt64) -> Bool {
        if Pilot.now >= until || pilot.exhausted { drop(.ended) }
        let key = ShortcutRouter.macKey(raw)
        // 普通输入只在内存中用于取消点按。系统回调内不查询 CLI，不持久化键值。
        if pilot.router.ready, [.leftControl, .rightControl, .tab, .s, .left, .right].contains(key) {
            if !sameWindow() { drop(.lostFocus) }
        }
        pilot.check(focused: true, at: Pilot.now)
        let before = pilot.router.destination
        let dragging = [CGMouseButton.left, .right, .center].contains {
            CGEventSource.buttonState(.combinedSessionState, button: $0)
        }
        // 点按时长取自原事件，前台身份和投递期限仍按当前时钟核验。
        let now = Pilot.now
        let stale = eventTime == 0 || eventTime > now || now - eventTime >= 500
        let blocked = stale || ((key == .leftControl || key == .rightControl) &&
            !MacKeyState.controlAlone(raw, flags: flags.rawValue))
        let decision = pilot.router.handle(key, down: down, at: eventTime, repeating: repeated,
                                           pointerHeld: dragging || blocked)
        if before != pilot.router.destination { lastSent = nil }
        switch decision {
        case .pass: return false
        case .consume: return true
        case .send(let request):
            guard matches(flags, request.intent),
                  let pair, let pid, let limit = pilot.frameDeadline(at: Pilot.now, until: until),
                  let code = pilot.consume(request, focused: true, at: Pilot.now) else {
                stopSending()
                return true
            }
            let slot = pilot.count - 1
            for index in pair.keys(code) {
                let raw: [CGKeyCode] = [105, 107, 113, 106, 64, 79, 80, 90]
                guard Pilot.now < limit, stillFocused(pid), Pilot.now < limit,
                      let press = CGEvent(keyboardEventSource: nil, virtualKey: raw[index - 13], keyDown: true),
                      let lift = CGEvent(keyboardEventSource: nil, virtualKey: raw[index - 13], keyDown: false) else {
                    stopSending()
                    return true
                }
                press.flags = []
                lift.flags = []
                guard CGPreflightPostEventAccess(), Pilot.now < limit else {
                    stopSending()
                    return true
                }
                press.postToPid(pid)
                lift.postToPid(pid)
            }
            lastSent = Pilot.now
            DispatchQueue.main.async {
                print("controller slot=\(slot + 1) suppressed=1 requested=1 confirmed=unknown")
            }
            return true
        }
    }
}
