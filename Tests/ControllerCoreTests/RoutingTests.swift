import Testing
@testable import ControllerCore

typealias Router = ShortcutRouter

extension ShortcutRouter {
    @discardableResult
    mutating func tap(_ key: Key, at time: UInt64 = 0) -> Decision {
        _ = handle(key, down: true, at: time)
        return handle(key, down: false, at: time + 80)
    }
}

@Suite("控制端独立输入契约")
struct RoutingTests {
    @Test(arguments: [Router.Key.leftControl, .rightControl])
    func releaseOnly(_ key: Router.Key) {
        var r = Router()
        r.confirm("A")
        #expect(r.handle(key, down: true, at: 1) == .pass)
        #expect(r.destination == .local)
        #expect(r.handle(key, down: false, at: 40) == .pass)
        #expect(r.destination == .remote)
        _ = r.handle(key, down: false, at: 42)
        #expect(r.destination == .remote)
        r.tap(key, at: 100)
        #expect(r.destination == .local)
    }

    @Test(arguments: [Router.Key.other(1), .rightControl, .alt, .tab])
    func combination(_ other: Router.Key) {
        for pair in [[Router.Key.leftControl, other], [other, Router.Key.leftControl]] {
            for release in [pair, Array(pair.reversed())] {
                var r = Router()
                r.confirm("A")
                for k in pair { #expect(r.handle(k, down: true, at: 10) == .pass) }
                for k in release { #expect(r.handle(k, down: false, at: 45) == .pass) }
                #expect(r.destination == .local)
            }
        }
    }

    @Test func holdAndRepeat() {
        var r = Router()
        r.confirm("A")
        _ = r.handle(.leftControl, down: true, at: 1)
        _ = r.handle(.leftControl, down: false, at: 501)
        #expect(r.destination == .local)
        for flag in [true, false] {
            _ = r.handle(.leftControl, down: true, at: 550)
            _ = r.handle(.leftControl, down: true, at: 560, repeating: flag)
            _ = r.handle(.leftControl, down: false, at: 570)
            #expect(r.destination == .local)
        }
        _ = r.handle(.leftControl, down: true, at: 600)
        _ = r.handle(.leftControl, down: false, at: 599)
        #expect(r.destination == .local)
    }

    @Test(arguments: Router.Reason.allCases)
    func interruption(_ reason: Router.Reason) {
        var r = Router()
        r.confirm("A")
        r.tap(.leftControl)
        #expect(r.destination == .remote)
        _ = r.handle(.rightControl, down: true, at: 120)
        r.reset(reason)
        #expect(!r.ready && r.reason == reason)
        r.select(.remote)
        #expect(r.destination == .local)
        r.confirm("A", held: [.rightControl])
        _ = r.handle(.rightControl, down: false, at: 160)
        #expect(r.destination == .local)
        r.tap(.leftControl, at: 200)
        #expect(r.destination == .remote)
        r.confirm("B")
        #expect(r.ready && r.destination == .local)
        r.confirm("  ")
        #expect(!r.ready)
    }

    @Test func altTabSingleDestination() throws {
        var r = Router()
        r.confirm("A")
        #expect(r.handle(.alt, down: true, at: 1) == .pass)
        #expect(r.handle(.tab, down: true, at: 2) == .pass)
        #expect(r.handle(.tab, down: false, at: 3) == .pass)
        _ = r.handle(.alt, down: false, at: 4)
        r.tap(.leftControl, at: 10)
        #expect(r.tap(.other(4), at: 95) == .pass)
        #expect(r.handle(.alt, down: true, at: 200) == .pass)
        let result = r.handle(.tab, down: true, at: 201)
        guard case let .send(action) = result else { Issue.record("远端动作缺失"); return }
        #expect(action.intent == .switchApplication && action.target == "A")
        #expect(r.acceptOnce(action) == true)
        #expect(r.handle(.tab, down: true, at: 205, repeating: true) == .consume)
        #expect(r.handle(.alt, down: false, at: 210) == .pass)
        #expect(r.handle(.tab, down: false, at: 215) == .consume)
        r.reset(.lostFocus)
        r.confirm("A")
        r.select(.remote)
        #expect(r.acceptOnce(action) == false)
    }

    @Test func capturedAcrossFocus() {
        var r = Router()
        r.confirm("A")
        r.select(.remote)
        _ = r.handle(.alt, down: true, at: 50)
        _ = r.handle(.tab, down: true, at: 51)
        r.reset(.lostFocus)
        #expect(r.handle(.tab, down: true, at: 105, repeating: true) == .consume)
        r.confirm("A", held: [.alt, .tab])
        #expect(r.handle(.tab, down: true, at: 110, repeating: true) == .consume)
        #expect(r.handle(.tab, down: false, at: 120) == .consume)
        #expect(r.handle(.alt, down: false, at: 125) == .pass)
        #expect(r.tap(.tab, at: 130) == .pass)
    }

    @Test func duplicateOrForeign() {
        var r = Router()
        r.confirm("A")
        r.select(.remote)
        _ = r.handle(.alt, down: true, at: 1)
        guard case let .send(action) = r.handle(.tab, down: true, at: 2) else { Issue.record("未识别动作"); return }
        var restarted = Router()
        restarted.confirm("A")
        restarted.select(.remote)
        #expect(restarted.acceptOnce(action) == false)
        #expect(r.acceptOnce(action) == true)
        #expect(r.acceptOnce(action) == false)
    }

    @Test func chordOnRemote() {
        for chord in [[Router.Key.leftControl, .other(3)], [.other(3), .rightControl], [.rightControl, .leftControl]] {
            var r = Router()
            r.confirm("A")
            r.tap(.leftControl)
            for k in chord { #expect(r.handle(k, down: true, at: 100) == .pass) }
            for k in chord.reversed() { #expect(r.handle(k, down: false, at: 150) == .pass) }
            #expect(r.destination == .remote)
            r.tap(.rightControl, at: 200)
            #expect(r.destination == .local)
        }
    }

    @Test func staleKeyAndManualSelection() {
        var r = Router()
        r.confirm("A", held: [.other(9)])
        r.tap(.leftControl)
        #expect(r.destination == .local)
        _ = r.handle(.other(9), down: false, at: 90)
        _ = r.handle(.leftControl, down: true, at: 100)
        r.select(.remote)
        _ = r.handle(.leftControl, down: false, at: 110)
        #expect(r.destination == .remote)
        r.select(.local)
        #expect(r.destination == .local)
    }
}
