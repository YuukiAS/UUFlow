import Testing
@testable import ControllerCore

@Suite struct ReceiverTests {
    @Test func receiveWhileVerifying() throws {
        let pair = try #require(PilotPair("2143"))
        var queue = PilotQueue(pair)
        for (i, time) in [0, 200, 290, 380].enumerated() {
            for code in pair.keys(13 + i * 2 + i / 2) { _ = queue.receive(code, now: UInt64(time)) }
            if i == 0 { #expect(queue.next(at: 0)?.slot == 1) }
        }
        #expect(queue.next(at: 450)?.slot == 2)
        #expect(queue.next(at: 900)?.intent == .switchInputSource)
        #expect(queue.next(at: 1020)?.slot == 4)
        #expect(queue.next(at: 1200) == nil)
        var lost = PilotQueue(pair)
        for code in pair.keys(13) { _ = lost.receive(code, now: 0) }
        lost.cancel()
        #expect(lost.next(at: 1) == nil)
        for code in pair.keys(15) { _ = lost.receive(code, now: 10) }
        #expect(lost.next(at: 3000) == nil)
    }

    @Test func stalePanel() {
        var p = Pilot(platform: .mac)
        let idle = p.router
        p.observe("A", at: 10)
        p.choose(from: idle)
        #expect(p.router.destination == .local)
        let local = p.router
        p.invalidate(.lostFocus)
        p.observe("A", at: 50)
        p.choose(from: local)
        #expect(p.router.destination == .local)
        let fresh = p.router
        p.choose(from: fresh)
        #expect(p.router.destination == .remote)
        p.choose(from: fresh)
        #expect(p.router.destination == .remote)
        p.choose(from: p.router)
        #expect(p.router.destination == .local)
    }

    @Test func pointerAndModifiers() {
        var r = Router()
        r.confirm("A")
        _ = r.handle(.leftControl, down: true, at: 0)
        r.cancelTap()
        _ = r.handle(.leftControl, down: false, at: 10)
        _ = r.handle(.alt, down: true, at: 20)
        _ = r.handle(.rightAlt, down: true, at: 21)
        _ = r.handle(.alt, down: false, at: 22)
        _ = r.tap(.leftControl, at: 23)
        #expect(r.destination == .local)
    }

    @Test func lastRelease() {
        var r = Router()
        r.confirm("A")
        r.select(.remote)
        _ = r.handle(.alt, down: true, at: 1)
        _ = r.handle(.tab, down: true, at: 2)
        r.reset(.ended)
        #expect(r.draining)
        #expect(r.handle(.tab, down: true, at: 400, repeating: true) == .consume)
        #expect(r.handle(.tab, down: false, at: 410) == .consume)
        #expect(!r.draining)
    }

    @Test func cadence() {
        var g = PilotSession(expected: "neo")
        for start: UInt64 in [0, 500, 1000] {
            g.sample(active: true, fresh: true, names: ["neo"], now: start)
            for offset: UInt64 in [500, 800, 801, 850, 999, 1000, 1040] {
                #expect(g.permits(start + offset))
            }
            #expect(!g.permits(start + 1051))
        }
    }

    @Test func permit() {
        var gate = PilotSession(expected: "neo")
        #expect(!gate.permits(1))
        gate.sample(active: true, fresh: true, names: ["neo"], now: 10)
        #expect(gate.permits(10))
        #expect(!gate.permits(1100))
        gate.sample(active: true, fresh: true, names: ["neo", "extra"], now: 1101)
        gate.sample(active: true, fresh: true, names: ["neo"], now: 1102)
        #expect(!gate.permits(1102))
        var interrupted = PilotSession(expected: "neo")
        interrupted.sample(active: true, fresh: true, names: ["neo"], now: 1)
        interrupted.sample(active: false, fresh: true, names: [], now: 2)
        interrupted.sample(active: true, fresh: true, names: ["neo"], now: 3)
        #expect(!interrupted.permits(3))
    }

    @Test func inputPair() {
        var picker = InputPair()
        #expect(picker.next(current: "abc", abc: "abc", chinese: ["one", "two"]) == nil)
        #expect(picker.next(current: "other", abc: "abc", chinese: ["one"]) == nil)
        #expect(picker.next(current: "two", abc: "abc", chinese: ["one", "two"]) == "abc")
        #expect(picker.next(current: "abc", abc: "abc", chinese: ["one", "two"]) == "two")
        #expect(picker.next(current: "abc", abc: "abc", chinese: []) == nil)
    }
}
