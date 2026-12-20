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
        if needsRestart { return T.done }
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
        pilot.choose(from: displayed)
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
        lastSent = nil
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
        return (app.processIdentifier, current)
    }

    private func sameWindow() -> Bool {
        guard let window, let (owner, current) = focused() else { return false }
        return owner == pid && CFEqual(window, current)
    }

    func refresh() {
        guard let profile, let tap else { return }
        if needsRestart {
            drop(disabled ? .failure : .ended)
            guard pilot.canStopListening(at: Pilot.now, held: CGEventSource.keyState(.hidSystemState, key: 48)) else { return }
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
            for k in UInt16(0)...127 where CGEventSource.keyState(.combinedSessionState, key: k) {
                held.insert(Self.key(k))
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

    private static func key(_ key: UInt16) -> ShortcutRouter.Key {
        switch key {
        case 59: .leftControl
        case 62: .rightControl
        case 58: .alt
        case 61: .rightAlt
        case 48: .tab
        default: .other(key)
        }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        let pass = Unmanaged.passUnretained(event)
        guard let info else { return pass }
        let owner = Unmanaged<Monitor>.fromOpaque(info).takeUnretainedValue()
        let key = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let flags = event.flags
        let physical = event.getIntegerValueField(.eventSourceUnixProcessID) == 0
        let consumed = MainActor.assumeIsolated {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { owner.tapFailed(); return false }
            if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .scrollWheel {
                owner.pilot.router.cancelTap()
                return false
            }
            guard physical else { owner.pilot.router.cancelTap(); return false }
            let down = type == .flagsChanged ? CGEventSource.keyState(.combinedSessionState, key: key) : type == .keyDown
            return owner.handle(key, down: down, repeated: repeated, flags: flags)
        }
        return consumed ? nil : pass
    }

    private func handle(_ raw: UInt16, down: Bool, repeated: Bool, flags: CGEventFlags) -> Bool {
        if Pilot.now >= until || pilot.exhausted { drop(.ended) }
        let key = Self.key(raw)
        // 普通输入只在内存中用于取消点按。系统回调内不查询 CLI，不持久化键值。
        if pilot.router.ready, key == .leftControl || key == .rightControl || key == .tab {
            if !sameWindow() { drop(.lostFocus) }
        }
        pilot.check(focused: true, at: Pilot.now)
        let before = pilot.router.destination
        let decision = pilot.router.handle(key, down: down, at: Pilot.now, repeating: repeated)
        if before != pilot.router.destination { lastSent = nil }
        switch decision {
        case .pass: return false
        case .consume: return true
        case .send(let request):
            guard flags.contains(.maskAlternate), flags.intersection([.maskControl, .maskCommand, .maskShift]).isEmpty,
                  let pair, let pid, let code = pilot.consume(request, focused: sameWindow(), at: Pilot.now) else {
                stopSending()
                return true
            }
            let slot = pilot.count - 1
            for index in pair.keys(code) {
                let raw: [CGKeyCode] = [105, 107, 113, 106, 64, 79, 80, 90]
                guard sameWindow(), let press = CGEvent(keyboardEventSource: nil, virtualKey: raw[index - 13], keyDown: true),
                      let lift = CGEvent(keyboardEventSource: nil, virtualKey: raw[index - 13], keyDown: false) else {
                    stopSending()
                    return true
                }
                press.flags = []
                lift.flags = []
                press.postToPid(pid)
                lift.postToPid(pid)
            }
            lastSent = Pilot.now
            print("controller slot=\(slot + 1) suppressed=1 requested=1 confirmed=unknown")
            return true
        }
    }
}
