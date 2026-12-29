import Foundation
import Testing
@testable import ControllerCore

@Suite struct PilotTests {
    func status(_ rows: String) -> Data { Data(#"{"data":{"connections":[\#(rows)]}}"#.utf8) }
    let row = #"{"deviceId":"abc","connectionState":"connected"}"#

    @Test func replay() {
        var unsafe = PilotPair("1111")
        let emitted = [15,13,15,13,15,13].compactMap { unsafe?.accept($0, at: 1) }
        #expect(emitted.count <= 1)
        #expect(unsafe == nil)
    }

    @Test func staleTail() throws {
        var rx = try #require(PilotPair("1234"))
        let first = rx.keys(13)
        let second = rx.keys(18)
        let third = rx.keys(24)
        let stream = first + second + [third[0], third[1], first[1], third[2]]
        let actions = stream.compactMap { rx.accept($0, at: 2) }
        #expect(actions == [.switchApplication, .switchApplication])
    }

    @Test func pairedActions() throws {
        #expect(PilotPair("0000") == nil)
        let pair = try #require(PilotPair("1234"))
        var receiver = pair
        for slot in 0..<4 {
            let keys = pair.keys(13 + slot * 5)
            #expect(receiver.accept(keys[0], at: 10) == nil)
            #expect(receiver.accept(keys[1], at: 1011) == nil)
            #expect(receiver.accept(keys[2], at: 1020) == nil)
            receiver.cancel()
            #expect(keys.compactMap { receiver.accept($0, at: 1200) } == [.switchApplication])
            #expect(keys.compactMap { receiver.accept($0, at: 1210) }.isEmpty)
        }
        #expect(receiver.count == 4)
    }

    @Test func allPairs() throws {
        for number in 1234...4321 {
            guard let pair = PilotPair(String(number)) else { continue }
            for mask in 0..<16 {
                var rx = pair
                for slot in 0..<4 {
                    let bit = (mask >> slot) & 1
                    let keys = pair.keys(13 + 5 * slot + bit)
                    let actions = (keys + keys + keys).compactMap { rx.accept($0, at: 55) }
                    #expect(actions == [bit == 0 ? .switchApplication : .switchInputSource])
                }
                #expect(rx.count == 4)
            }
        }
    }

    @Test func staleObservation() {
        var p = Pilot(platform: .windows)
        p.observe("test", at: 1300, measured: 200)
        p.check(focused: true, at: 1700)
        #expect(!p.router.ready)
    }

    @Test func firstReadingCannotReportEndOrAcceptMalformedSuccess() {
        let p = Pilot(platform: .mac)
        #expect(p.router.reason == .untrusted)
        for field in [#""success":1"#, #""code":false"#, #""code":null"#] {
            let payload = Data(#"{\#(field),"data":{"connections":[\#(row)]}}"#.utf8)
            #expect(!Pilot.matches(payload, target: "abc"))
        }
    }

    #if os(macOS)
    @Test func delayedDisconnectSurvivesFocusChange() async throws {
        let cli = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "#!/bin/sh\nprintf '%s' '{\"data\":{\"connections\":[]}}'\n".write(to: cli, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: cli) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let front = StatusProbe(), away = StatusProbe()
        for probe in [front, away] { #expect(probe.poll(cli: cli, id: "A") == nil) }
        away.cancel()
        try await Task.sleep(for: .milliseconds(1100))
        for probe in [front, away] {
            #expect(probe.poll(cli: cli, id: "A")?.connection == .disconnected)
        }
    }
    #endif

    @Test func connectionProof() {
        for payload in [status(""), status(row.replacingOccurrences(of: "abc", with: "xyz")),
                        status(row.replacingOccurrences(of: "connected", with: "offline")),
                        status(row.replacingOccurrences(of: "connected", with: "disconnected"))] {
            #expect(Pilot.connection(payload, target: "abc") == .disconnected)
        }
        for payload in [Data(), status(row + "," + row), status("{}"), status(row.replacingOccurrences(of: "connected", with: "connecting")),
                        Data(#"{"success":false,"data":{"connections":[]}}"#.utf8)] {
            #expect(Pilot.connection(payload, target: "abc") == .unknown)
        }
    }

    @Test(arguments: [ShortcutRouter.Platform.mac, .windows])
    func disconnectAfterTransientLoss(_ platform: ShortcutRouter.Platform) {
        var p = Pilot(platform: platform)
        p.reject(.disconnected)
        #expect(!p.sessionEnded)
        p.observe("abc", at: 0)
        p.router.select(.remote)
        p.reject(.unknown)
        #expect(!p.sessionEnded && !p.router.ready && p.router.destination == .local)
        p.observe("abc", at: 40)
        #expect(p.router.ready && p.router.destination == .local)
        let old = p.router
        p.invalidate(.lostFocus)
        p.reject(.disconnected)
        p.observe("abc", at: 50)
        p.choose(from: old)
        #expect(p.sessionEnded && !p.router.ready && p.router.destination == .local)
        #expect(p.router.reason == .ended)
    }

    @Test func evidence() {
        #expect(Pilot.matches(status(row), target: "abc"))
        for payload in [status(row + "," + row), status(""), status(row.replacingOccurrences(of: "connected", with: "connecting")),
                        status(row.replacingOccurrences(of: "abc", with: "ABC")), Data("{}".utf8),
                        Data(#"{"success":false,"data":{"connections":[\#(row)]}}"#.utf8)] {
            #expect(!Pilot.matches(payload, target: "abc"))
        }
    }

    @Test func expiryAndFocus() {
        var p = Pilot(platform: .windows)
        p.observe("mac", at: 200)
        p.router.select(.remote)
        p.observe("mac", at: 450)
        #expect(p.router.destination == .remote)
        p.check(focused: false, at: 500)
        #expect(!p.router.ready)
        p.observe("mac", at: 501)
        #expect(p.router.destination == .local)
        p.router.select(.remote)
        p.check(focused: true, at: 2600)
        #expect(!p.router.ready)
        p.observe("mac", at: 2800)
        p.router.select(.remote)
        p.observe("another", at: 2900)
        #expect(p.router.destination == .local)
    }

    @Test func slots() {
        var p = Pilot(platform: .windows)
        var inbox = Pilot.Inbox()
        p.observe("mac", at: 0)
        p.router.select(.remote)
        for i in 0..<4 {
            guard case let .send(action) = p.router.tap(.capsLock, at: UInt64(200 * i)) else {
                Issue.record("caps"); return
            }
            let code = 14 + i * 5
            #expect(p.consume(action, focused: true, at: 1000) == code)
            #expect(p.consume(action, focused: true, at: 1001) == nil)
            #expect(inbox.receive(code, trusted: false) == nil)
            #expect(inbox.receive(code + 5, trusted: true) == nil)
            #expect(inbox.receive(code, trusted: true) == .switchInputSource)
            #expect(inbox.receive(code, trusted: true) == nil)
        }
        #expect(p.exhausted)
        #expect(inbox.receive(33, trusted: true) == nil)
        #expect(!p.router.ready)
    }

    @Test func releaseAndFocus() {
        var p = Pilot(platform: .mac)
        p.observe("mac", at: 1, held: [.other(5)])
        _ = p.router.tap(.leftControl, at: 10)
        #expect(p.router.destination == .local)
        _ = p.router.handle(.other(5), down: false, at: 100)
        _ = p.router.tap(.rightControl, at: 200)
        _ = p.router.handle(.alt, down: true, at: 300)
        guard case let .send(req) = p.router.handle(.tab, down: true, at: 310) else { Issue.record("tab"); return }
        #expect(p.consume(req, focused: false, at: 311) == nil)
        #expect(p.router.destination == .local)
        #expect(p.router.handle(.tab, down: false, at: 312) == .consume)
        p.observe("mac", at: 315)
        p.router.select(.remote)
        #expect(p.consume(req, focused: true, at: 320) == nil)
        _ = p.router.handle(.alt, down: true, at: 330)
        guard case let .send(next) = p.router.handle(.tab, down: true, at: 335) else { Issue.record("tab"); return }
        #expect(p.consume(next, focused: true, at: 480) == 13)
        var inbox = Pilot.Inbox()
        #expect(inbox.receive(13, trusted: true) == .switchApplication)
    }
}
