import Foundation
import Testing
@testable import SnugCore

@Suite("键盘与屏幕独立，自动判断只看当前会话")
struct KeyboardTests {
    let rules = [ControllerBinding(name: "A", screen: nil, keyboardMode: .windows),
                 ControllerBinding(name: "B", screen: nil, keyboardMode: .mac),
                 ControllerBinding(name: "C", screen: nil, keyboardMode: .off)]

    @Test func legacyAndExplicitOff() throws {
        let data = Data(#"{"controllerBindings":[{"name":"A","screen":null},{"name":"B","keyboardMode":"off"},{"name":"C","keyboardMode":"invalid"}]}"#.utf8)
        var config = try JSONDecoder().decode(AppConfig.self, from: data)
        config.bindController("B", to: nil)
        let copy = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
        #expect(copy.controllerBindings.map(\.keyboardMode) == [nil, .off, .off])
        var k = SessionKeyboard()
        k.observe(active: true, names: ["A"], platform: .windows, bindings: copy.controllerBindings)
        #expect(k.mode == .windows)
        k.observe(active: true, names: ["B"], platform: .windows, bindings: copy.controllerBindings)
        #expect(k.mode == .off)
    }

    @Test func automatic() {
        var k = SessionKeyboard()
        func read(_ names: [String], _ platform: KeyboardMode? = nil) {
            k.observe(active: true, names: names, platform: platform, bindings: rules)
        }
        read([])
        #expect(k.mode == .off && !k.held)
        read(["A","B"])
        #expect(k.name == nil)
        read(["A"], .mac)
        #expect(k.mode == .windows && !k.held)
        read([])
        #expect(k.mode == .windows && k.held)
        read(["B","A"])
        #expect(k.mode == .windows && k.held)
        read(["B","C"])
        #expect(k.mode == .off && !k.held)
        read([])
        #expect(k.mode == .off)
        read(["B"])
        #expect(k.mode == .mac)
        read(["a"])
        #expect(k.mode == .off && k.unknown)
        read(["new"], .mac)
        #expect(k.mode == .mac)
        read(["Windows laptop"])
        #expect(k.mode == .off && k.unknown)
        read(["C"], .mac)
        #expect(k.mode == .off && !k.unknown)
    }

    @Test func overrideAndEnd() {
        var k = SessionKeyboard()
        k.observe(active: true, names: ["A"], bindings: rules)
        k.select(.mac)
        k.observe(active: true, names: [], bindings: rules)
        #expect(k.mode == .mac && !k.held)
        k.select(nil)
        #expect(k.mode == .windows && k.held)
        k.select(.off)
        k.observe(active: true, names: ["B"], bindings: rules)
        #expect(k.mode == .off)
        k.select(nil)
        #expect(k.mode == .mac)
        k.select(.windows)
        k.observe(active: false, names: ["A"], bindings: rules)
        k.select(.mac)
        #expect(k == SessionKeyboard())
    }

    @Test func handoverRetiresOnlyPositiveOverride() {
        var k = SessionKeyboard()
        for next in ["B", "C", "unknown"] {
            k.observe(active: true, names: ["A"], bindings: rules)
            k.select(.windows)
            let previous = k.episodeID
            k.observe(active: true, names: [], bindings: rules)
            #expect(k.mode == .windows)
            k.observe(active: true, names: [next], bindings: rules)
            #expect(k.selection == nil)
            #expect(k.episodeID != previous)
            #expect(k.mode == (next == "B" ? .mac : .off))
        }
        k.select(.off)
        k.observe(active: true, names: ["A"], bindings: rules)
        #expect(k.mode == .off)
        k.select(.mac)
        k.observe(active: true, names: ["B", "C"], bindings: rules)
        #expect(k.mode == .off)
    }

    @Test func atomicHeartbeatAndRetry() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("state.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        var k = SessionKeyboard()
        var writer = KeyboardPublisher(url: file)
        k.observe(active: true, names: ["A"], bindings: rules)
        let t = Date(timeIntervalSince1970: 1800000000)
        try Data().write(to: dir)
        #expect(throws: (any Error).self) { try writer.publish(k, now: t) }
        try FileManager.default.removeItem(at: dir)
        #expect(try writer.publish(k, now: t))
        let initial = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(try !writer.publish(k, now: t.addingTimeInterval(4.99)))
        #expect(!writer.expired(at: t.addingTimeInterval(19.999)))
        #expect(writer.expired(at: t.addingTimeInterval(20)))
        #expect(try writer.publish(k, now: t.addingTimeInterval(5)))
        let beat = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(beat["request_order"] as? UInt64 == initial["request_order"] as? UInt64)
        let sent = try #require(initial["heartbeat_uptime_ns"] as? UInt64)
        #expect((beat["heartbeat_uptime_ns"] as? UInt64 ?? 0) > sent)
        k.select(.mac)
        #expect(try writer.publish(k, now: t.addingTimeInterval(6)))
        let obj = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(obj["effective_mode"] as? String == "mac")
        #expect(obj["updated_at"] as? Double == 1800000006)
        #expect(obj["schema_version"] as? Int == 2)
        #expect((obj["request_order"] as? UInt64 ?? 0) > 0)
        #expect(try writer.publish(SessionKeyboard(), now: t.addingTimeInterval(7)))
        #expect(try !writer.publish(SessionKeyboard(), now: t.addingTimeInterval(30)))
        let closed = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(closed["episode_active"] as? Bool == false && closed["effective_mode"] as? String == "off")
        #expect(closed["controller_name"] is NSNull)
    }

    @Test func activeLeaseExpiresAcrossClockCorrection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var k = SessionKeyboard()
        k.observe(active: true, names: ["A"], bindings: rules)
        var output = KeyboardPublisher(url: root.appendingPathComponent("state.json"))
        let now = Date(timeIntervalSince1970: 1000)
        try output.publish(k, now: now)
        let id = try #require(output.requestID)
        let uptime = DispatchTime.now().uptimeNanoseconds
        #expect(output.expired(at: now.addingTimeInterval(17), uptime: uptime + 20_000_000_000))
        func report(_ request: UUID, _ stamp: Double, _ reason: String) -> Data {
            Data("""
            {"source":"uuflow","applied":true,"checked_at":\(stamp),"mode":"off","request_id":"\(request.uuidString)","state_reason":"\(reason)"}
            """.utf8)
        }
        #expect(!output.revoked(by: report(UUID(), 999, "out_of_order"), now: now))
        #expect(!output.revoked(by: report(id, 990, "out_of_order"), now: now))
        #expect(!output.revoked(by: report(id, 1000, "active"), now: now))
        #expect(output.revoked(by: report(id, 1000, "out_of_order"), now: now))
        k.suspend()
        try output.publish(k, now: now)
        #expect(!output.revoked(by: report(id, 1000, "out_of_order"), now: now))
        k.observe(active: true, names: ["A"], bindings: rules)
        try output.publish(k, now: now)
        #expect(output.requestID != id)
    }

    @Test func feedbackMustMatch() {
        let now = Date(timeIntervalSince1970: 200)
        func result(_ time: Double, _ changed: Double, _ ok: Bool = true) -> KeyboardService {
            let report = Data("""
            {"source":"uuflow","selection_updated_at":\(changed),"applied":\(ok),"mode":"mac","checked_at":\(time)}
            """.utf8)
            return KeyboardService.read(report, installed: true, mode: .mac, changedAt: 199, now: now)
        }
        #expect(result(200, 199) == .applied)
        #expect(result(200, 189) != .applied)
        #expect(result(180, 199) == .unavailable)
        #expect(result(201, 199) == .unavailable)
        #expect(result(200, 199, false) == .unavailable)
        #expect(KeyboardService.read(nil, installed: false, mode: .off, changedAt: nil, now: now) == .missing)
        let manual = Data(#"{"source":"manual_keeper","applied":true,"mode":"mac","checked_at":199}"#.utf8)
        #expect(KeyboardService.read(manual, installed: true, mode: .mac, changedAt: 199, now: now) == .disconnected)
    }

    @Test func sameTimeDifferentRequest() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var writer = KeyboardPublisher(url: file)
        var k = SessionKeyboard()
        let t = Date(timeIntervalSince1970: 200)
        func write(_ name: String) throws -> String? {
            k.observe(active: true, names: name.isEmpty ? [] : [name], bindings: rules)
            try writer.publish(k, now: t)
            let obj = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            return obj["request_id"] as? String
        }
        let first = try write("A")
        #expect(first != nil)
        #expect(try write("") == first)
        _ = try write("B")
        #expect(try write("A") != first)
        func check(_ id: String) -> KeyboardService {
            let report = Data("""
            {"source":"uuflow","request_id":"\(id)","selection_updated_at":200,"applied":true,"mode":"windows","checked_at":200}
            """.utf8)
            return KeyboardService.read(report, installed: true, mode: .windows, changedAt: 200,
                                        now: t, requestID: writer.requestID)
        }
        #expect(check(try #require(first)) == .unavailable)
        #expect(check(try #require(writer.requestID).uuidString) == .applied)
        let previous = writer.requestID
        try writer.publish(k, now: t.addingTimeInterval(20))
        #expect(writer.requestID != previous)
    }

    @Test func releaseStatusHasToBelongToThisRequest() {
        let id = UUID()
        func result(_ token: UUID, _ age: Double) -> KeyboardService {
            let data = Data("""
            {"source":"uuflow","request_id":"\(token)","selection_updated_at":199,"applied":false,"mode":null,
             "reason":"release_unconfirmed","checked_at":200}
            """.utf8)
            return KeyboardService.read(data, installed: true, mode: .off, changedAt: 199,
                                        now: Date(timeIntervalSince1970: 200 + age), requestID: id)
        }
        #expect(result(id, 0) == .releaseUnknown)
        #expect(result(id, 6) == .unavailable)
        #expect(result(UUID(), 0) == .unavailable)
    }

    @Test func exactNames() throws {
        var c = AppConfig()
        c.bindController("A", to: .phone)
        c.bindController(" A ", to: nil)
        let copy = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
        #expect(copy.controllerBindings.map(\.name) == ["A", " A "])
    }

    @Test func cachedDoesNotConfirm() {
        var k = SessionKeyboard()
        var session = RemoteSession()
        let now = Date()
        let began = session.update([reading(present("A"))], now: now)
        k.update(session, changes: began, bindings: rules)
        var cached = present("A")
        cached.controllersFresh = false
        let changes = session.update([reading(cached)], now: now.addingTimeInterval(0.5))
        k.update(session, changes: changes, bindings: rules)
        #expect(!k.observed && k.held && session.observedControllers.isEmpty)
        k.update(session, changes: [], bindings: [ControllerBinding(name: "A", screen: nil, keyboardMode: .off)])
        #expect(k.mode == .off)
    }

    @Test func episodeAndFreshness() {
        var k = SessionKeyboard()
        var session = RemoteSession()
        func tick(_ t: Double, _ observation: RemoteObservation) {
            let changes = session.update([reading(observation)], now: Date(timeIntervalSince1970: t))
            k.update(session, changes: changes, bindings: rules)
        }
        tick(1, present("A"))
        tick(2, present())
        #expect(session.controllers == ["A"] && session.observedControllers.isEmpty)
        #expect(k.held && k.mode == .windows)
        var cached = present("B")
        cached.controllersFresh = false
        tick(3, cached)
        #expect(k.mode == .windows && k.held)
        k.select(.mac)
        tick(5, absent)
        tick(20, absent)
        #expect(k.selection == .mac && session.inEpisode)
        tick(20.1, present("A"))
        #expect(k.selection == nil && k.mode == .windows)
        k.select(.off)
        tick(22, absent)
        tick(30, present("A"))
        #expect(k.selection == .off)
        tick(32, absent)
        let end = session.endNow()
        k.update(session, changes: [end].compactMap { $0 }, bindings: rules)
        #expect(k == SessionKeyboard())
    }

    @Test func changingRuleWhileCacheHeld() {
        var k = SessionKeyboard()
        k.observe(active: true, names: ["A"], platform: .mac, bindings: [])
        k.observe(active: true, names: [], bindings: rules)
        #expect(k.mode == .windows)
        k.observe(active: true, names: [], bindings: [])
        #expect(k.mode == .mac && k.held)
        k.observe(active: true, names: ["A"], bindings: [])
        #expect(k.mode == .mac && k.held)
        k.observe(active: true, names: ["X"], bindings: [])
        #expect(k.unknown)
    }

    @Test func delayedReadCannotResumeSelection() {
        var k = SessionKeyboard()
        var session = RemoteSession()
        let generation = UUID()
        func tick(_ t: Double, _ value: RemoteObservation, started: Double) {
            var sample = value
            sample.inputGeneration = generation
            sample.controllerReadStart = started
            let changes = session.update([reading(sample)], now: Date(timeIntervalSince1970: t), uptime: t)
            k.update(session, changes: changes, bindings: rules)
        }
        tick(0, present("A"), started: 0)
        #expect(k.mode == .windows)
        tick(2, absent, started: 2)
        #expect(!k.active)
        tick(2.5, present("A"), started: 1.9)
        #expect(session.inEpisode && !session.isConnected && session.tracked == nil)
        k.select(.windows)
        #expect(!k.active && k.mode == .off && k.selection == nil)
        tick(3, present("B"), started: 3)
        #expect(k.active && k.mode == .mac)
    }

    @Test func processRestartLockAndWakeNeedFreshOwnership() {
        var k = SessionKeyboard()
        var session = RemoteSession()
        var generation = UUID()
        func tick(_ second: Double, _ name: String?, locked: Bool = false) {
            var sample = name.map { present($0) } ?? present()
            sample.inputGeneration = generation
            sample.inputSuspended = locked
            let changes = session.update([reading(sample)], now: Date(timeIntervalSince1970: second))
            k.update(session, changes: changes, bindings: rules)
        }
        tick(0, "A")
        k.select(.windows)
        tick(1, nil)
        #expect(k.mode == .windows)
        generation = UUID()
        tick(2, nil)
        #expect(k.mode == .off && k.selection == nil)
        tick(3, "B")
        #expect(k.mode == .mac)
        tick(4, "B", locked: true)
        #expect(k.mode == .off)
        tick(5, nil)
        #expect(k.mode == .off)
        tick(6, "A")
        #expect(k.mode == .windows)
        k.select(.off)
        tick(7, "A", locked: true)
        generation = UUID()
        tick(8, "A")
        #expect(k.mode == .off)
        k.select(nil)
        #expect(k.mode == .windows)
    }

    @Test func requestSurvivesFreshnessOnly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var k = SessionKeyboard()
        var writer = KeyboardPublisher(url: url)
        for (i, name) in ["A", "", "A", "B", "", "B"].enumerated() {
            k.observe(active: i != 4, names: name.isEmpty ? [] : [name], platform: .windows, bindings: [])
            let t = 101 + Double(i)
            #expect(try writer.publish(k, now: Date(timeIntervalSince1970: t)))
            #expect(writer.changedAt == (i < 3 ? 101 : t))
        }
    }

    @Test func handoffSamples() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("keyboard.json")
        var writer = KeyboardPublisher(url: file)
        var k = SessionKeyboard()
        let cases: [(String, [String], KeyboardMode, Bool)] = [
            ("windows", ["A"], .windows, false), ("held", [], .windows, true),
            ("mac", ["B"], .mac, false), ("return", ["A"], .windows, false),
            ("mobile", ["C"], .off, false), ("ended", [], .off, false)
        ]
        var samples: [Data] = []
        for (i, row) in cases.enumerated() {
            k.observe(active: row.0 != "ended", names: row.1, bindings: rules)
            #expect(k.mode == row.2 && k.held == row.3)
            try writer.publish(k, now: Date(timeIntervalSince1970: 1800000000 + Double(i)))
            let data = try Data(contentsOf: file)
            let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(obj["effective_mode"] as? String == row.2.rawValue)
            #expect(obj["held"] as? Bool == row.3)
            #expect(obj["episode_active"] as? Bool == (row.0 != "ended"))
            samples.append(data)
        }
        if let target = ProcessInfo.processInfo.environment["KEYBOARD_SAMPLE_DIR"] {
            let folder = URL(fileURLWithPath: target, isDirectory: true)
            for (row, data) in zip(cases, samples) {
                try data.write(to: folder.appendingPathComponent(row.0 + ".json"), options: .withoutOverwriting)
            }
        }
    }
}
