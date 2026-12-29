import Foundation
import Testing
@testable import SnugCore

struct WindowRestoreTests {
    private let target = CGRect(x: 20, y: 10, width: 800, height: 600)
    private let displaced = CGRect(x: 120, y: 10, width: 800, height: 600)

    @Test func oneLookupPerApplicationAndBatch() {
        var reads: [Int32: Int] = [:], fallbacks: [WindowKey] = []
        let remote = WindowKey(pid: 2, id: 30)
        for batch in 0...1 {
            var table = WindowRestore.Lookup<WindowKey>()
            for pid: Int32 in [1, 2] {
                for id: UInt32 in 1...9 {
                    let key = WindowKey(pid: pid, id: id)
                    let found = table.find(key, visible: { app in
                        reads[app, default: 0] += 1
                        if app == 1 && batch == 0 { return nil }
                        return (1...9).map { WindowKey(pid: app, id: $0) }
                    }, number: { $0.id }, otherSpaces: { _ in Issue.record("列表读取失败不得扫描其他空间"); return ([], false) })
                    #expect(found == (pid == 1 && batch == 0 ? nil : key))
                }
            }
            let found = table.find(remote, visible: { _ in [] }, number: { $0.id },
                                   otherSpaces: { _ in fallbacks.append(remote); return ([remote], true) })
            #expect(found == remote)
            #expect(reads == [1: batch + 1, 2: batch + 1])
        }
        #expect(fallbacks == [remote, remote])
    }

    @Test func incompleteSpaceScanIsNotRepeated() {
        var reads = 0, table = WindowRestore.Lookup<UInt32>()
        let found = (1...9).compactMap { id in
            table.find(WindowKey(pid: 19, id: UInt32(id)), visible: { _ in [1, 8] }, number: { $0 },
                       otherSpaces: { _ in reads += 1; return ([2, 4], false) })
        }
        #expect(found == [1, 2, 4, 8])
        #expect(reads == 1)
        #expect(table.unavailable == [19])
    }

    @Test func neverUseDifferentNumberAsFallback() {
        var table = WindowRestore.Lookup<UInt32>()
        let key = WindowKey(pid: 1, id: 7)
        let found = table.find(key, visible: { _ in [1, 2] }, number: { $0 }, otherSpaces: { _ in ([8], true) })
        #expect(found == nil)
    }

    @Test(arguments: [false, true])
    func failedListThenMissingFrameKeepsOriginal(afterWrite: Bool) {
        let key = WindowKey(pid: 1, id: 7)
        var table = WindowRestore.Lookup<UInt32>()
        _ = table.find(key, visible: { _ in nil }, number: { $0 }, otherSpaces: { _ in ([], false) })
        #expect(table.unavailable.contains(key.pid))
        table = WindowRestore.Lookup()
        var writes = 0
        let unreadable = WindowRestore.run([key: target], except: [], find: {
            table.find($0, visible: { _ in [7] }, number: { $0 }, otherSpaces: { _ in ([], true) })
        }, frame: { _ in afterWrite && writes == 0 ? displaced : nil },
           apply: { _, _ in writes += 1 }, wait: {}, finish: { _, _ in })
        #expect(writes == (afterWrite ? 1 : 0))
        #expect(unreadable == Set([key]))
    }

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
