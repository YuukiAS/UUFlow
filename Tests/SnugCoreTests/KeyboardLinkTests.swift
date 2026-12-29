import Foundation
import Testing
import SnugCore

@Test func helperPolicyIsSeparateFromSessionSelection() throws {
    let now = Date(timeIntervalSince1970: 100)
    func link(_ source: String, _ schema: Int?, _ stamp: Double = 99, _ ok: Bool = true) throws -> KeyboardLink {
        var fields: [String: Any] = ["source": source, "checked_at": stamp, "applied": ok]
        fields["uuflow_schema"] = schema
        return KeyboardLink.read(try JSONSerialization.data(withJSONObject: fields), now: now)
    }
    #expect(try link("manual_keeper", nil) == .legacy)
    #expect(try link("manual_keeper", 1) == .legacy)
    #expect(try link("uuflow", 1) == .legacy)
    #expect(try link("uuflow", 2) == .automatic)
    #expect(try link("uuflow", 2, 95, false) == .automatic)
    #expect(try link("uuflow", 2, 94.99) == .unknown)
    #expect(try link("manual_keeper", 2) == .manual)
    #expect(try link("manual_keeper", 3) == .unknown)
    #expect(try link("manual_keeper", 2, 101) == .unknown)
    #expect(try link("other", 1) == .unknown)
    #expect(KeyboardLink.read(Data(), now: now) == .unknown)
    let failure = Data(#"{"source":"manual_keeper","checked_at":99,"uuflow_schema":1,"state_reason":"keeper_failure","applied":false}"#.utf8)
    #expect(KeyboardLink.read(failure, now: now) == .unknown)
    let closed = Data(#"{"source":"uuflow","mode":"off","applied":true,"state_reason":"expired","checked_at":99,"uuflow_schema":2}"#.utf8)
    #expect(KeyboardLink.idleClosed(closed, now: now))
    #expect(!KeyboardLink.idleClosed(failure, now: now))
    #expect(!KeyboardLink.idleClosed(closed, now: now.addingTimeInterval(6)))
    #expect(!KeyboardLink.automatic.confirmed(true, service: .unavailable, idleClosed: false))
    #expect(KeyboardLink.automatic.confirmed(true, service: .applied, idleClosed: false))
    #expect(!KeyboardLink.manual.confirmed(false, service: .disconnected, idleClosed: false))
    #expect(KeyboardLink.manual.confirmed(false, service: .disconnected, idleClosed: true))
}

@Test func sessionCanReturnToAutomatic() {
    var keyboard = SessionKeyboard()
    keyboard.observe(active: true, names: ["A"], platform: .mac, bindings: [])
    for mode in [KeyboardMode.windows, .mac, .off] {
        keyboard.select(mode)
        #expect(keyboard.mode == mode)
        keyboard.select(nil)
        #expect(keyboard.mode == .mac)
    }
    keyboard.select(.off)
    keyboard.observe(active: false, names: [], bindings: [])
    #expect(keyboard.selection == nil)
}

@Test func manualHandoffIsNotAnInvitationToEnable() throws {
    let now = Date(timeIntervalSince1970: 100)
    func sample(_ reason: String, schema: Int = 2, source: String = "manual_selection",
                checked: Double = 99, applied: Bool = false, selected: String = "off") throws -> KeyboardService {
        let data = try JSONSerialization.data(withJSONObject: [
            "source": "manual_keeper", "checked_at": checked, "applied": applied,
            "uuflow_schema": schema, "selected_mode": selected, "state_reason": source, "reason": reason
        ])
        return KeyboardService.read(data, installed: true, mode: .windows, changedAt: 70, now: now, requestID: UUID())
    }
    #expect(try sample("handoff_pending") == .releasing)
    #expect(try sample("release_unconfirmed") == .releaseUnknown)
    #expect(try sample("handoff_pending", selected: "mac") == .releasing)
    #expect(try sample("release_unconfirmed", schema: 1) == .unavailable)
    #expect(try sample("handoff_pending", source: "keeper_failure") == .unavailable)
    #expect(try sample("release_unconfirmed", checked: 94.99) == .unavailable)
    #expect(try sample("cleanup_failed") == .unavailable)
    #expect(try sample("handoff_pending", applied: true) == .unavailable)
}

@Test func stopCanSupersedeAnEnableWithoutRevivingTheOldRequest() throws {
    var policy = KeyboardPolicy()
    policy.observe(link: .manual, service: .disconnected, permission: .enable(from: "off", since: 0))
    #expect(policy.action == .enable(from: "off", since: 0))
    let first = policy.begin(.enable(from: "off", since: 0))
    #expect(first != nil && policy.action == nil)
    policy.observe(link: .automatic, service: .releasing, permission: .stop(since: 50))
    #expect(policy.action == .stop(since: 50))
    policy.observe(link: .unknown, service: .unavailable, permission: nil)
    #expect(policy.action == .stop(since: 50))
    #expect(policy.begin(.stop(since: 42)) == nil)
    let second = policy.begin(.stop(since: 50))
    #expect(second != nil && policy.action == nil)
    let stale = policy.finish(try #require(first))
    #expect(!stale)
    #expect(policy.pending)
    policy.observe(link: .manual, service: .releasing, permission: nil)
    let current = policy.finish(try #require(second))
    #expect(current)
    for service in [KeyboardService.releasing, .releaseUnknown, .unavailable] {
        policy.observe(link: .manual, service: service, permission: nil)
        #expect(policy.action == nil)
    }
    policy.observe(link: .manual, service: .disconnected, permission: .enable(from: "off", since: 0))
    #expect(policy.action == .enable(from: "off", since: 0))
    policy.observe(link: .unknown, service: .unavailable, permission: nil)
    #expect(policy.action == nil)
}

@Test func stopRequiresAnIdentifiableSubscription() throws {
    let now = Date(timeIntervalSince1970: 100)
    func policyTime(_ time: Double, _ checked: Double = 99, _ source: String = "uuflow") throws -> Double? {
        let data = try JSONSerialization.data(withJSONObject: [
            "source": source, "checked_at": checked, "uuflow_schema": 2, "policy_at": time
        ])
        guard case .stop(let stamp) = KeyboardLink.action(data, now: now) else { return nil }
        return stamp
    }
    #expect(try policyTime(89.25) == 89.25)
    // policy_at 只作选档身份，系统回拨后收到的新回报仍可用于有条件地停用。
    #expect(try policyTime(100) == 100)
    #expect(try policyTime(-1) == nil)
    #expect(try policyTime(85, 94) == nil)
    #expect(try policyTime(85, 99, "manual_keeper") == nil)
    var policy = KeyboardPolicy()
    policy.observe(link: .automatic, service: .applied, permission: .stop(since: 70))
    policy.observe(link: .automatic, service: .applied, permission: .stop(since: 80))
    #expect(policy.begin(.stop(since: 70)) == nil)
    policy.observe(link: .legacy, service: .unavailable, permission: nil)
    #expect(policy.action == nil)
}

@Test func enableHasToMatchTheObservedManualChoice() throws {
    func report(_ state: String, _ time: Double?, mode: String = "off") throws -> KeyboardPolicy.Action? {
        var fields: [String: Any] = ["source": "manual_keeper", "checked_at": 99, "state_reason": state,
                                     "mode": mode, "selected_mode": mode, "applied": true, "uuflow_schema": 2]
        fields["selection_updated_at"] = time
        return KeyboardLink.action(try JSONSerialization.data(withJSONObject: fields), now: Date(timeIntervalSince1970: 100))
    }
    #expect(try report("state_missing", nil)?.arguments == ["auto", "--if-manual", "off", "missing"])
    #expect(try report("state_invalid", nil) == nil)
    #expect(try report("manual_selection", nil) == nil)
    #expect(try report("boot_mismatch", 56) == .enable(from: "off", since: 56))
    let observed = try report("manual_selection", 20.25, mode: "mobile")
    let first = try #require(observed)
    #expect(first.arguments == ["auto", "--if-manual", "mobile", "20.25"])
    #expect(KeyboardPolicy.Action.stop(since: 60.5).arguments == ["off", "--if-auto-since", "60.5"])
    var policy = KeyboardPolicy()
    policy.observe(link: .manual, service: .disconnected, permission: first)
    policy.observe(link: .manual, service: .disconnected, permission: try report("manual_selection", 28))
    #expect(policy.begin(first) == nil)
    #expect(policy.action == .enable(from: "off", since: 28))
}
