import Foundation
import ControllerCore
import WindowsTray

// 唯一持有者是 Win32 消息循环。后台查询只更新 StatusProbe 内部带锁结果。
final class WindowsController: @unchecked Sendable {
    typealias R = ShortcutRouter
    private var pilot = Pilot(platform: .windows)
    private var displayed = R(platform: .windows)
    private var pressed: R?
    private let probe = StatusProbe()
    private let profile: PilotProfile?
    private let pair: PilotPair?
    private var sample = false
    private var failed = false
    private var sent: UInt64?
    private var focused = false
    private let deadline = Pilot.now + 300_000
    private let test: Bool

    init(test: Bool, live: Bool) {
        self.test = test
        profile = live && !test ? PilotProfile.load() : nil
        pair = live && !test ? PilotPair(ProcessInfo.processInfo.environment["UUFLOW_PILOT"] ?? "") : nil
    }

    private var isolated: Bool { profile?.executable?.isEmpty != false || pair == nil }
    private var ended: Bool { pilot.sessionEnded || pilot.exhausted || Pilot.now >= deadline }

    private func drop(_ reason: R.Reason) {
        if reason == .failure { failed = true }
        if reason == .lostFocus { focused = false }
        pilot.invalidate(reason)
        probe.cancel()
        sent = nil
    }

    private func refresh() {
        guard !isolated, !failed, let profile else { return }
        if ended { return drop(.ended) }
        guard let cli = uf_cli() else { return drop(.untrusted) }
        let front = uf_focused() != 0
        if !front { drop(.lostFocus) }
        else if !focused { probe.cancel(); focused = true }
        guard front || pilot.connectedOnce else { return }
        pilot.check(focused: true, at: Pilot.now)
        guard let proof = probe.poll(cli: URL(fileURLWithPath: String(cString: cli)), id: profile.deviceId) else { return }
        if proof.connection == .disconnected { return pilot.reject(.disconnected) }
        guard front else { return }
        guard proof.connection == .connected, uf_focused() != 0 else { return drop(.untrusted) }
        var held = Set<R.Key>()
        if !pilot.router.ready {
            guard uf_injected() == 0 else { return }
            for vk: Int32 in 8...254 where !(16...18).contains(vk) && uf_down(vk) != 0 { held.insert(R.windowsKey(UInt16(truncatingIfNeeded: vk))) }
        }
        pilot.observe(profile.label, at: Pilot.now, measured: proof.measured, held: held)
    }

    private func event(_ vk: Int32, flags: Int32) -> Int32 {
        let winStart = uf_clock()
        let now = Pilot.now
        if ended { drop(.ended) }
        if pilot.router.ready, uf_focused() == 0 { drop(.lostFocus) }
        pilot.check(focused: true, at: Pilot.now)
        let was = pilot.router.destination
        let age = UInt64(UInt32(bitPattern: flags) >> 3)
        let edge = now - min(now, age)
        let blocked = flags & 4 != 0 || age >= 500 || age > now || Pilot.now - edge >= 500 ||
            (vk == 162 && uf_down(163) != 0) || (vk == 163 && uf_down(162) != 0) ||
            [1, 2, 4, 5, 6].contains { uf_down(Int32($0)) != 0 }
        let decision = pilot.router.handle(R.windowsKey(UInt16(truncatingIfNeeded: vk)), down: flags & 1 != 0,
                                           at: edge, repeating: flags & 2 != 0, pointerHeld: blocked)
        if was != pilot.router.destination { sent = nil }
        switch decision {
        case .pass: return 0
        case .consume: return 1
        case .send(let request):
            guard let pair, let limit = pilot.frameDeadline(at: now, until: deadline),
                  let code = pilot.consume(request, focused: uf_focused() != 0, at: Pilot.now) else {
                drop(.failure)
                return 1
            }
            let keys = pair.keys(code).map(Int32.init)
            // 用同一回调起点换算时钟，不给复核焦点与编码额外延时。
            let posted = keys.withUnsafeBufferPointer {
                uf_send_until($0.baseAddress, Int32($0.count), winStart + (limit - now))
            }
            guard posted != 0 else { drop(.failure); return 1 }
            sent = Pilot.now
            print("controller slot=\(pilot.count) suppressed=1 requested=1 confirmed=unknown")
            return 1
        }
    }

    private func present() {
        let reason: Int32
        if sample { reason = 1 }
        else if isolated { reason = 2 }
        else if failed { reason = 3 }
        else if pilot.sessionEnded { reason = 10 }
        else if ended { reason = 4 }
        else if pilot.router.reason == .lostFocus { reason = 5 }
        else if !pilot.router.ready { reason = 6 }
        else if sent != nil { reason = 7 }
        else { reason = 0 }
        displayed = pilot.router
        let name = displayed.ready ? (displayed.target ?? "") : ""
        name.withCString { uf_display(displayed.ready ? 1 : 0, displayed.destination == .remote ? 1 : 0,
                                      sample ? 1 : 0, $0, reason) }
    }

    func process(_ kind: Int32, _ vk: Int32, _ flags: Int32) -> Int32 {
        switch kind {
        case Int32(UF_REFRESH): refresh()
        case Int32(UF_KEY): return event(vk, flags: flags)
        case Int32(UF_DISCONNECTED): if !isolated { pilot.endConnection() }
        case Int32(UF_BLUR): if !isolated { drop(.lostFocus) }
        case Int32(UF_PRESS): pressed = displayed; return 0
        case Int32(UF_RELEASE): pressed = nil; return 0
        case Int32(UF_CHOICE):
            refresh()
            pilot.choose(from: pressed ?? displayed)
        case Int32(UF_SAMPLE):
            guard isolated else { return 0 }
            sample.toggle()
            if sample { pilot.router.confirm("书桌 Mac") } else { drop(.ended) }
        case Int32(UF_QUIT): drop(.failure)
        case Int32(UF_MOUSE):
            pilot.router.cancelTap()
            return 0
        default: drop(.failure)
        }
        present()
        guard !isolated, ended || failed else { return 0 }
        let router = pilot.router
        return pilot.canStopListening(at: Pilot.now, held: [9, 20, 0x25, 0x27, 0x53].contains {
            router.awaitingRelease(R.windowsKey($0)) && uf_down(Int32($0)) != 0
        }) ? 1 : 0
    }

    func run() -> Int32 {
        let title = isolated ? "" : (profile?.window ?? "")
        let path = isolated ? "" : (profile?.executable ?? "")
        return title.withCString { name in
            path.withCString { exe in
                (isolated ? "" : profile?.focusClass ?? "").withCString { focus in
                    uf_run({ kind, vk, flags in controller.process(kind, vk, flags) }, name, exe, focus, test ? 1 : 0)
                }
            }
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.isEmpty || arguments == ["--self-test"] || arguments == ["--pilot"] else { exit(2) }
let controller = WindowsController(test: arguments == ["--self-test"], live: arguments == ["--pilot"])
exit(controller.run())
