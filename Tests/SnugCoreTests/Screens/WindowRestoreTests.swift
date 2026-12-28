import Foundation
import Testing
@testable import SnugCore

struct WindowRestoreTests {
    private let target = CGRect(x: 20, y: 10, width: 800, height: 600)
    private let displaced = CGRect(x: 120, y: 10, width: 800, height: 600)

    @Test func oneWaitPerRoundEvenForSeveralSlowWindows() {
        let keys = (1...9).map { WindowKey(pid: 7, id: UInt32($0)) }
        var waits = 0, writes: [WindowKey: Int] = [:], results: [WindowKey: Bool] = [:]
        WindowRestore.run(Dictionary(uniqueKeysWithValues: keys.map { ($0, target) }), except: [],
                          find: { $0 }, frame: { key in
            writes[key] == nil || key.id < 3 ? displaced : target
        }, apply: { key, _ in
            #expect(writes[key, default: 0] == waits)
            writes[key, default: 0] += 1
        }, wait: { waits += 1 }, finish: { key, frame in
            #expect(results[key] == nil)
            results[key] = frame == target
        })
        #expect(waits == 10)
        #expect(writes.values.reduce(0, +) == 27)
        #expect(results.count == 9)
        #expect(results.values.filter { $0 }.count == 7)
    }

    @Test func skippedWindowsCostNoWait() {
        let skip = WindowKey(pid: 1, id: 4), matched = WindowKey(pid: 2, id: 4)
        let missing = WindowKey(pid: 1, id: 5), unreadable = WindowKey(pid: 2, id: 6)
        var checked: Set<WindowKey> = []
        WindowRestore.run([skip: target, matched: target, missing: target, unreadable: target], except: [skip],
                          find: { key in checked.insert(key); return key == missing ? nil : key },
                          frame: { $0 == unreadable ? nil : target },
                          apply: { _, _ in Issue.record("不应搬动") },
                          wait: { Issue.record("不应等待") },
                          finish: { _, _ in Issue.record("不应回报一次移动") })
        #expect(checked == [matched, missing, unreadable])
    }

    @Test func constrainedSizeRequiresTwoReadbacksAndCorrectOrigin() {
        let a = WindowKey(pid: 1, id: 8), b = WindowKey(pid: 2, id: 8)
        var writes: [WindowKey: Int] = [:], waits = 0
        WindowRestore.run([a: target, b: target], except: [], find: { $0 }, frame: { key in
            CGRect(x: target.minX + (key == a ? 1.99 : 2), y: target.minY, width: 850, height: 600)
        }, apply: { key, _ in writes[key, default: 0] += 1 },
                          wait: { waits += 1 }, finish: { _, _ in })
        #expect(writes == [a: 2, b: 10])
        #expect(waits == 10)
    }

    @Test func disappearedWindowDoesNotStopItsSibling() {
        let a = WindowKey(pid: 2, id: 1), b = WindowKey(pid: 2, id: 2)
        var waits = 0, writes: [WindowKey: Int] = [:], lost: Set<WindowKey> = []
        WindowRestore.run([a: target, b: target], except: [], find: { $0 }, frame: { key in
            if key == a && writes[key] != nil { return nil }
            return writes[key, default: 0] >= 3 ? target : displaced
        }, apply: { key, _ in writes[key, default: 0] += 1 },
                          wait: { waits += 1 }, finish: { key, frame in
            if frame == nil { lost.insert(key) }
        })
        #expect(lost == [a])
        #expect(writes == [a: 1, b: 3])
        #expect(waits == 3)
    }
}
