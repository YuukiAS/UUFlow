import Testing
@testable import ControllerCore

@Suite struct ActionTests {
    @Test func wrongPairWithSamePrefix() throws {
        let tx = try #require(PilotPair("1234"))
        var rx = try #require(PilotPair("1324"))
        #expect(tx.keys(13).compactMap { rx.accept($0, at: 10) }.isEmpty)
        #expect(rx.count == 0)
    }

    @Test func mixedVersion() throws {
        let tx = try #require(PilotPair("1234"))
        let wire = tx.keys(13)
        #expect(!zip(wire, wire.dropFirst()).contains { $0 == $1 })
        var rx = tx
        #expect([13, 13, 14].compactMap { rx.accept($0, at: 10) }.isEmpty)
    }
}

extension ActionTests {
    @Test func exactChords() throws {
        for platform in [Router.Platform.mac, .windows] {
            let modifier: Router.Key = platform == .mac ? .alt : .system
            let cases: [([Router.Key], Router.Key, Router.Intent)] = [
                ([.alt], .tab, .switchApplication),
                ([.leftControl, modifier], .left, .previousSpace),
                ([modifier, .rightControl], .right, .nextSpace),
                ([.rightShift, modifier], .s, .region)
            ]
            for (mods, key, intent) in cases {
                for local in [true, false] {
                    var router = Router(platform: platform)
                    router.confirm("A")
                    router.select(local ? .local : .remote)
                    for m in mods { #expect(router.handle(m, down: true, at: 0) == .pass) }
                    let d = router.handle(key, down: true, at: 3)
                    if local { #expect(d == .pass) }
                    else {
                        guard case let .send(req) = d else { Issue.record("missing intent"); return }
                        #expect(req.intent == intent)
                        #expect(router.acceptOnce(req) == true)
                        #expect(router.acceptOnce(req) == false)
                    }
                    router.reset(.lostFocus)
                    let tail: Router.Decision = local ? .pass : .consume
                    #expect(router.handle(key, down: true, at: 4, repeating: true) == tail)
                    #expect(router.handle(key, down: false, at: 5) == tail)
                    #expect(!router.draining)
                }
            }
        }
    }

    @Test func pointerFirstAndOtherModifiers() {
        for platform in [Router.Platform.mac, .windows] {
            var r = Router(platform: platform)
            r.confirm("test")
            _ = r.handle(.leftControl, down: true, at: 0, pointerHeld: true)
            _ = r.handle(.leftControl, down: false, at: 10)
            #expect(r.destination == .local)
            r.select(.remote)
            _ = r.handle(.capsLock, down: true, at: 15, pointerHeld: true)
            #expect(r.handle(.capsLock, down: false, at: 25) == (platform == .windows ? .consume : .pass))
            for key in [Router.Key.leftControl, .alt, .system, .right, .s, .tab] {
                #expect(r.handle(key, down: true, at: 40) == .pass)
            }
        }
    }

    @Test func everyIntentRejectsPartialAndDamagedFrames() throws {
        for intent in Router.Intent.allCases {
            let pair = try #require(PilotPair("3214"))
            let frame = pair.keys(13 + intent.rawValue)
            for index in frame.indices {
                var rx = pair
                var bad = frame
                bad[index] = bad[index] == 20 ? 14 : bad[index] + 1
                #expect(bad.compactMap { rx.accept($0, at: 10) }.isEmpty)
                #expect(frame.dropLast().compactMap { rx.accept($0, at: 20) }.isEmpty)
                #expect(frame.compactMap { rx.accept($0, at: 450) } == [intent])
                #expect(frame.compactMap { rx.accept($0, at: 460) }.isEmpty)
            }
        }
    }
}

extension ActionTests {
    @Test func delayedClaimIsNotSentAfterAnotherIntent() {
        var router = Router(platform: .windows)
        router.confirm("test")
        router.select(.remote)
        _ = router.handle(.capsLock, down: true, at: 0)
        guard case let .send(a) = router.handle(.capsLock, down: false, at: 10) else { Issue.record("A"); return }
        _ = router.handle(.capsLock, down: true, at: 20)
        guard case let .send(b) = router.handle(.capsLock, down: false, at: 30) else { Issue.record("B"); return }
        #expect(router.acceptOnce(a) == false)
        #expect(router.acceptOnce(b) == true)
    }
}

extension ActionTests {
    @Test func macNativeKeysAndModifiers() {
        let cases: [(UInt16, Router.Key)] = [
            (59, .leftControl), (62, .rightControl), (58, .alt), (61, .rightAlt),
            (56, .shift), (60, .rightShift), (48, .tab), (123, .left), (124, .right),
            (1, .s), (55, .system), (54, .rightSystem), (8, .other(8))
        ]
        for (raw, expected) in cases { #expect(Router.macKey(raw) == expected) }
        for intent in Router.Intent.allCases {
            let modifiers = intent.macModifiers
            #expect((modifiers != nil) == (intent != .switchInputSource))
            #expect(modifiers?.contains(.alt) ?? true)
            #expect((modifiers?.contains(.shift) ?? false) == (intent == .region))
            #expect((modifiers?.contains(.leftControl) ?? false) == (intent == .previousSpace || intent == .nextSpace))
        }
    }

    @Test func lossStopsRoundAndExpiryIsVisible() throws {
        let pair = try #require(PilotPair("4321"))
        var queue = PilotQueue(pair)
        for code in pair.keys(18) { #expect(queue.receive(code, now: 10) == nil) }
        #expect(queue.lostFrame)
        for code in pair.keys(13) { #expect(queue.receive(code, now: 20) == nil) }
        #expect(queue.next(at: 20) == nil)
        var recovered = PilotQueue(pair)
        for code in pair.keys(13) { _ = recovered.receive(code, now: 1) }
        for code in pair.keys(18) { _ = recovered.receive(code, now: 10) }
        #expect(recovered.next(at: 1802)?.slot == 2)
        #expect(recovered.expired == [1])
        #expect(!recovered.lostFrame)
    }
}

extension ActionTests {
    @Test func checkAgeImmediatelyBeforePosting() throws {
        let pair = try #require(PilotPair("1234"))
        var queue = PilotQueue(pair)
        for key in pair.keys(13) { _ = queue.receive(key, now: 100) }
        let queued = queue.next(at: 1899)
        let action = try #require(queued)
        #expect(action.fresh(at: 1900))
        #expect(!action.fresh(at: 1901))
        #expect(!action.fresh(at: 99))
        var pilot = Pilot(platform: .mac)
        pilot.observe("A", at: 1000, measured: 900)
        let limit = try #require(pilot.frameDeadline(at: 2100, until: 3100))
        #expect(limit == 2400)
        #expect(pilot.frameDeadline(at: 1500, until: 1550) == 1550)
        #expect(pilot.frameDeadline(at: 1500, until: 3000) == 1900)
        #expect(pilot.frameDeadline(at: 2400, until: 3000) == nil)
    }
}
