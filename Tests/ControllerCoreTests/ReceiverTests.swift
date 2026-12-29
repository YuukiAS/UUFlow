import Testing
@testable import ControllerCore

@Suite struct ReceiverTests {
    @Test func uncertainSourceDisarmsReceiver() throws {
        var q = PilotQueue(try #require(PilotPair("1234")))
        let down = q.edge(13, down: true, repeated: false, at: 101, delivered: 101, since: 99)
        #expect(down.consume)
        q.sourceLost()
        let up = q.edge(13, down: false, repeated: false, at: 110, delivered: 110, since: nil)
        #expect(!up.consume)
    }

    @Test func repeatedDownOrLateUpCannotStealOwnership() throws {
        var q = PilotQueue(try #require(PilotPair("1234")))
        func consume(_ down: Bool, _ time: UInt64, _ grant: UInt64?) -> Bool {
            q.edge(13, down: down, repeated: false, at: time, delivered: 120, since: grant).consume
        }
        #expect(!consume(true, 100, nil))
        #expect(!consume(true, 102, 101))
        #expect(!consume(false, 103, 101))
        #expect(consume(true, 110, 101))
        _ = consume(false, 105, 101)
        #expect(q.draining)
        #expect(consume(false, 115, nil))
        #expect(!q.draining)
        #expect(consume(true, 400000, 101))
        #expect(consume(false, 120, 101))
        #expect(!q.draining)
        for key in try #require(PilotPair("1234")).keys(13) {
            for down in [true, false] {
                _ = q.edge(key, down: down, repeated: false, at: 130, delivered: 130, since: 101)
            }
        }
        #expect(q.count == 1)
    }

    @Test func interruptedDelivery() throws {
        let pair = try #require(PilotPair("1234"))
        for delivered in 0...16 {
            var queue = PilotQueue(pair)
            for edge in 0..<delivered {
                let code = pair.keys(13)[edge / 2]
                let t = UInt64(100 + edge)
                let result = queue.edge(code, down: edge.isMultiple(of: 2), repeated: false,
                                        at: t, delivered: t, since: 99)
                #expect(result.consume)
                #expect((result.slot != nil) == (edge == 15))
            }
            #expect(queue.draining == !delivered.isMultiple(of: 2))
            #expect((queue.next(at: 120) != nil) == (delivered == 16))
        }
    }

    @Test func receiverReleaseOwnership() throws {
        let pair = try #require(PilotPair("4321"))
        var q = PilotQueue(pair)
        func event(_ down: Bool, _ repeatKey: Bool, _ grant: UInt64?) -> Bool {
            q.edge(13, down: down, repeated: repeatKey, at: 100, delivered: 101, since: grant).consume
        }
        #expect(!event(true, false, nil))
        #expect(!event(true, true, 90))
        #expect(!event(false, false, 90))
        #expect(event(true, false, 90))
        q.cancel()
        #expect(q.draining)
        #expect(event(true, true, nil))
        #expect(event(false, false, nil))
        #expect(!q.draining)
        for gap in 0..<16 {
            var interrupted = PilotQueue(pair)
            for i in 0..<16 where i != gap {
                _ = interrupted.edge(pair.keys(13)[i / 2], down: i % 2 == 0, repeated: false,
                                     at: UInt64(200 + i), delivered: 230, since: 100)
            }
            #expect(interrupted.count == 0)
        }
        for gap in 0..<16 {
            var interrupted = PilotQueue(pair)
            for i in 0..<16 {
                if i == gap { interrupted.cancel() }
                _ = interrupted.edge(pair.keys(13)[i / 2], down: i % 2 == 0, repeated: false,
                                     at: UInt64(200 + i), delivered: 230, since: i == gap ? nil : 100)
            }
            #expect(interrupted.count == 0)
            #expect(!interrupted.draining)
        }
    }

    @Test func repeatWhileDraining() {
        for platform in [ShortcutRouter.Platform.mac, .windows] {
            var p = Pilot(platform: platform)
            p.observe("A", at: 10)
            p.choose(from: p.router)
            _ = p.router.handle(.alt, down: true, at: 11)
            _ = p.router.handle(.tab, down: true, at: 12)
            p.invalidate(.failure)
            _ = p.canStopListening(at: 13, held: false)
            #expect(p.router.handle(.tab, down: true, at: 5014, repeating: true) == .consume)
            let early = p.canStopListening(at: 5014, held: false)
            let late = p.canStopListening(at: 10014, held: false)
            #expect(!early && late)
        }
    }

    @Test func requireReceiverInputs() {
        let valid = ["UUFLOW_RECEIVE_FROM": "A B", "UUFLOW_PILOT": "2314"]
        #expect(PilotReceiverConfig(valid, otherInstance: false)?.name == "A B")
        #expect(PilotReceiverConfig(valid, otherInstance: true) == nil)
        #expect(PilotReceiverConfig([:], otherInstance: false) == nil)
        for (key, value) in [("UUFLOW_RECEIVE_FROM", " "), ("UUFLOW_PILOT", "1233"),
                             ("UUFLOW_RECEIVE_FROM", "A\n"), ("UUFLOW_RECEIVE_INPUT", "true")] {
            var invalid = valid
            invalid[key] = value
            #expect(PilotReceiverConfig(invalid, otherInstance: false) == nil)
        }
        #expect(PilotReceiverConfig(valid, otherInstance: false)?.allowInput == false)
        var input = valid
        input["UUFLOW_RECEIVE_INPUT"] = "1"
        #expect(PilotReceiverConfig(input, otherInstance: false)?.allowInput == true)
    }

    @Test func missedRelease() {
        var p = Pilot(platform: .windows)
        p.observe("A", at: 10)
        p.choose(from: p.router)
        _ = p.router.handle(.alt, down: true, at: 20)
        _ = p.router.handle(.tab, down: true, at: 25)
        p.invalidate(.failure)
        let states = [p.canStopListening(at: 30, held: false),
                      p.canStopListening(at: 5029, held: false),
                      p.canStopListening(at: 5030, held: true),
                      p.canStopListening(at: 5031, held: false)]
        #expect(states == [false, false, false, true])
        #expect(p.router.handle(.tab, down: false, at: 5040) == .consume)
        let released = p.canStopListening(at: 5041, held: true)
        #expect(released)
    }

    @Test func panelFromAnotherProcess() {
        for platform in [ShortcutRouter.Platform.mac, .windows] {
            var previous = Pilot(platform: platform)
            var current = Pilot(platform: platform)
            previous.observe("A", at: 1)
            current.observe("A", at: 1)
            current.choose(from: previous.router)
            #expect(current.router.destination == .local)
            current.choose(from: current.router)
            #expect(current.router.destination == .remote)
        }
    }

    @Test(arguments: [110, 120])
    func receiverPreservesEventOrder(_ third: UInt64) throws {
        let pair = try #require(PilotPair("2143"))
        var queue = PilotQueue(pair)
        for (key, time) in zip(pair.keys(13), [100,120,third,130,140,150,160,170]) {
            _ = queue.receive(key, now: time, delivered: 180, since: 99)
        }
        #expect((queue.next(at: 180) != nil) == (third == 120))
    }

    @Test func receiveWhileVerifying() throws {
        let pair = try #require(PilotPair("2143"))
        var queue = PilotQueue(pair)
        for (i, time) in [0, 200, 290, 380].enumerated() {
            for code in pair.keys(13 + i * 5 + i / 2) { _ = queue.receive(code, now: UInt64(time)) }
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
        for code in pair.keys(18) { _ = lost.receive(code, now: 10) }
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

    @Test func repeatedAndLateSamplesCannotBridgeAFrame() {
        var g = PilotSession(expected: "neo")
        g.sample(active: true, fresh: true, names: ["neo"], now: 100)
        g.sample(active: true, fresh: true, names: ["neo"], now: 75)
        #expect(!g.permits(100))
        var other = PilotSession(expected: "neo")
        other.sample(active: true, fresh: true, names: ["neo"], now: 0)
        other.sample(active: true, fresh: true, names: ["neo"], now: 1100)
        #expect(!other.permits(1100))
    }

    @Test func conflictingModifierRecords() {
        for (code, side, kind) in [(59, 1, 18), (62, 8192, 18), (58, 32, 19), (61, 64, 19),
                                   (55, 8, 20), (54, 16, 20), (56, 2, 17), (60, 4, 17)] {
            let key = UInt16(code)
            let flags = UInt64(side | (1 << kind))
            #expect(MacKeyState.edge(key, flags: flags) == true)
            #expect(MacKeyState.edge(key, flags: 0) == false)
            #expect(MacKeyState.edge(key, flags: UInt64(side)) == nil)
            #expect(MacKeyState.edge(key, flags: 1 << kind) == nil)
            for source in [0, 1] {
                #expect(!MacKeyState.clear(action: nil, flags: { _ in 0 }, key: { $0 == source && $1 == key }))
                #expect(!MacKeyState.clear(action: nil, flags: { $0 == source ? flags : 0 }, key: { _, _ in false }))
            }
        }
        #expect(MacKeyState.edge(63, flags: 1 << 23) == true)
        #expect(MacKeyState.edge(63, flags: 0) == false)
        #expect(MacKeyState.edge(59, flags: 0x42000) == false)
        #expect(MacKeyState.edge(62, flags: 0x42001) == true)
        for key: UInt16 in [48, 123, 124] {
            #expect(!MacKeyState.clear(action: key, flags: { _ in 0 }, key: { $1 == key && $0 == 1 }))
        }
        #expect(MacKeyState.clear(action: 48, flags: { _ in 0x10000 }, key: { _, _ in false }))
    }

    @Test func delayedDeliveryCannotShortenFrameOrExtendAction() throws {
        let pair = try #require(PilotPair("2143"))
        for gap: UInt64 in [400, 401, 450] {
            var q = PilotQueue(pair)
            for (i, code) in pair.keys(13).enumerated() {
                _ = q.receive(code, now: i == 0 ? 100 : 100 + gap, delivered: i == 0 ? 200 : 600)
            }
            #expect(q.count == (gap <= 400 ? 1 : 0))
            #expect(q.next(at: 2301) == nil)
        }
    }

    @Test func missingOppositeControlDownDoesNotSwitch() {
        for (code, mine, other): (UInt16, UInt64, UInt64) in [(59, 1, 8192), (62, 8192, 1)] {
            for edge in [0, 1, 2] {
                var router = Router()
                router.confirm("A")
                for i in 0...1 {
                    var flags = i == 0 ? 0x40000 | mine : 0
                    if edge == i { flags |= 0x40000 | other }
                    guard let down = MacKeyState.edge(code, flags: flags) else { Issue.record("无效边沿"); return }
                    _ = router.handle(Router.macKey(code), down: down, at: UInt64(i * 100),
                                      pointerHeld: !MacKeyState.controlAlone(code, flags: flags))
                }
                #expect(router.destination == (edge == 2 ? .remote : .local))
            }
        }
    }

    @Test func queuedBeforeGrant() throws {
        let pair = try #require(PilotPair("2143"))
        for start: UInt64 in [920, 995, 1000, 1001] {
            var q = PilotQueue(pair)
            for (i, code) in pair.keys(13).enumerated() {
                _ = q.receive(code, now: start + UInt64(i), delivered: 1020, since: 1000)
            }
            #expect(q.count == (start > 1000 ? 1 : 0))
        }
    }

    @Test func grantCannotSpanManualKeyboardChange() throws {
        let pair = try #require(PilotPair("2143"))
        for (active, changed, count) in [(false, false, 0), (true, true, 0), (true, false, 1)] {
            var queue = PilotQueue(pair)
            for (i, key) in pair.keys(13).enumerated() {
                if i == 4 { queue.keyboardChanged(active: active, changed: changed) }
                _ = queue.receive(key, now: i < 4 ? 300 : 530)
            }
            #expect(queue.count == count)
        }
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
