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
