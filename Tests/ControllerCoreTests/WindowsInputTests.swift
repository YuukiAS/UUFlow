import Testing
@testable import ControllerCore

@Suite("Windows 输入源动作与本机大写隔离")
struct WindowsInputTests {
    private func remote(_ uppercase: Bool) -> Router {
        var router = Router(platform: .windows)
        router.observeLocalCaps(uppercase)
        router.confirm("A")
        router.select(.remote)
        return router
    }

    @Test(arguments: [true, false])
    func twoIndependentTaps(_ initial: Bool) {
        var r = remote(initial)
        // 输入源只由隔离的接收端切换。面板不能按点击次数推算名称。
        var source = "拼音"
        var count = 0
        for tick: UInt64 in [10, 250] {
            #expect(r.handle(.capsLock, down: true, at: tick) == .consume)
            guard case let .send(action) = r.handle(.capsLock, down: false, at: tick + 42) else {
                Issue.record("输入源动作缺失")
                return
            }
            #expect(action.intent == .switchInputSource)
            #expect(r.handle(.capsLock, down: false, at: tick + 43) == .pass)
            #expect(r.inputSource(at: tick + 44) == nil)
            #expect(r.acceptOnce(action) == true)
            count += 1
            source = source == "拼音" ? "ABC" : "拼音"
            #expect(r.recordSource(source, for: action, at: tick + 60) == true)
            #expect(r.recordSource("旧值", for: action, at: tick + 61) == false)
            #expect(r.inputSource(at: tick + 75) == source)
            #expect(r.localCaps == initial)
        }
        #expect(count == 2 && source == "拼音")
        #expect(r.inputSource(at: 6000) == nil)
    }

    @Test(arguments: [Router.Key.leftControl, .rightControl])
    func bothOrders(_ control: Router.Key) {
        for pair in [[control, .capsLock], [.capsLock, control]] {
            for end in [pair, Array(pair.reversed())] {
                var r = remote(true)
                for key in pair {
                    #expect(r.handle(key, down: true, at: 1) == (key == .capsLock ? .consume : .pass))
                }
                for key in end {
                    #expect(r.handle(key, down: false, at: 50) == (key == .capsLock ? .consume : .pass))
                }
                #expect(r.destination == .remote && r.localCaps == true)
            }
        }
    }

    @Test(arguments: Router.Reason.allCases)
    func lostDuringCaps(_ reason: Router.Reason) {
        var r = remote(false)
        _ = r.handle(.capsLock, down: true, at: 40)
        r.reset(reason)
        #expect(r.handle(.capsLock, down: false, at: 52) == .consume)
        r.confirm("A")
        #expect(r.destination == .local)
        #expect(r.handle(.capsLock, down: true, at: 100) == .pass)
        #expect(r.handle(.capsLock, down: false, at: 120) == .pass)
        r.observeLocalCaps(true)
        #expect(r.localCaps == true && r.inputSource(at: 200) == nil)
    }

    @Test(arguments: [false, true])
    func pressOwnerDoesNotChange(_ startsRemote: Bool) {
        var r = remote(true)
        r.select(startsRemote ? .remote : .local)
        let expected: Router.Decision = startsRemote ? .consume : .pass
        #expect(r.handle(.capsLock, down: true, at: 20) == expected)
        r.select(startsRemote ? .local : .remote)
        #expect(r.handle(.capsLock, down: true, at: 50, repeating: true) == expected)
        #expect(r.handle(.capsLock, down: false, at: 70) == expected)
        r.confirm("A", held: [.capsLock])
        r.select(.remote)
        #expect(r.handle(.capsLock, down: true, at: 90, repeating: true) == .pass)
        #expect(r.handle(.capsLock, down: false, at: 100) == .pass)
        #expect(r.localCaps == true && r.inputSource(at: 100) == nil)
    }

    @Test func noLocalKeysLeakedAcrossReconnect() {
        var r = remote(false)
        _ = r.handle(.capsLock, down: true, at: 1)
        r.reset(.failure)
        r.confirm("A", held: [.capsLock])
        #expect(r.handle(.capsLock, down: true, at: 50, repeating: true) == .consume)
        #expect(r.handle(.capsLock, down: false, at: 90) == .consume)
        #expect(r.tap(.capsLock, at: 100) == .pass)
    }

    @Test func repeatedOrHeld() {
        var r = remote(false)
        #expect(r.handle(.capsLock, down: true, at: 0) == .consume)
        #expect(r.handle(.capsLock, down: true, at: 90, repeating: true) == .consume)
        #expect(r.handle(.capsLock, down: false, at: 100) == .consume)
        #expect(r.handle(.capsLock, down: true, at: 200) == .consume)
        #expect(r.handle(.capsLock, down: false, at: 700) == .consume)
        #expect(r.localCaps == false)
        var mac = Router()
        mac.confirm("A")
        mac.select(.remote)
        #expect(mac.tap(.capsLock) == .pass)
    }

    @Test func staleReplyAndUndeliveredAction() {
        var r = remote(false)
        guard case let .send(a) = r.tap(.capsLock) else { Issue.record("缺少 A"); return }
        #expect(r.recordSource("未交付", for: a, at: 90) == false)
        #expect(r.acceptOnce(a) == true)
        guard case let .send(b) = r.tap(.capsLock, at: 100) else { Issue.record("缺少 B"); return }
        #expect(r.recordSource("迟到", for: a, at: 190) == false)
        #expect(r.acceptOnce(b) == true)
        #expect(r.recordSource("ABC", for: b, at: 175) == false)
        #expect(r.recordSource(" ", for: b, at: 200) == false)
        var late = r
        #expect(late.recordSource("ABC", for: b, at: 6000) == false)
        #expect(late.inputSource(at: 6001) == nil)
        r.reset(.ended)
        r.confirm("A")
        r.select(.remote)
        #expect(r.recordSource("ABC", for: b, at: 210) == false)
        #expect(r.inputSource(at: 230) == nil)
        _ = r.handle(.alt, down: true, at: 250)
        guard case let .send(c) = r.handle(.tab, down: true, at: 280) else { Issue.record("缺少 C"); return }
        r.confirm("A")
        r.select(.remote)
        #expect(r.acceptOnce(c) == false)
    }
}
