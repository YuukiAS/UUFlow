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
