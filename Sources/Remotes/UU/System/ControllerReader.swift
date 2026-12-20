// 后台读 UU 的控制端表格：串行，同一时刻只有一次读取在跑（不堆积），读得太慢的结果丢弃。
// 结果放在加锁的盒子里，主线程每拍直接取，不经主队列转发：结果要是投回主线程、按到达时间判新鲜，
// 主线程一卡，后台早就读好的结果也会被当成过期，没有覆盖窗口的会话就会被误判断开
import Foundation
import os
import RemoteUU
import SnugCore
import SnugSystem

@MainActor
final class ControllerReader {
    /// 一次读取超过这么久就不可信（UU 卡住时 AX 每次调用最多等 1 秒，一棵树要调很多次）
    nonisolated static let maxReadDuration: TimeInterval = 2

    struct Snapshot: Sendable {
        var table = ControllerTable.unreadable
        var platform: KeyboardMode?
        var fresh = true
        var started: TimeInterval?
        var completed: TimeInterval = 0
    }

    private struct Box: Sendable {
        var inFlightSince: TimeInterval?
        var latest = Snapshot()
        var pid: pid_t?
        var generation = 0
    }

    private let queue = DispatchQueue(label: "com.zephyr4123.snug.ax-reader", qos: .utility)
    private let box = OSAllocatedUnfairLock(initialState: Box())

    /// 每拍调用：返回此刻可信的控制端表格，没有读取在跑就发起下一次
    func poll() -> Snapshot {
        guard AX.isTrusted, let pid = UURemoteApp.pid() else {
            reset()
            return Snapshot()
        }
        let now = Self.uptime()
        let (current, start, generation) = box.withLock { b -> (Snapshot, Bool, Int) in
            if b.pid != pid {
                b = Box(pid: pid, generation: b.generation + 1)
            }
            let latest = now - b.latest.completed <= Self.maxReadDuration ? b.latest : Snapshot()
            b.latest.fresh = false
            if let since = b.inFlightSince {
                // 读取卡住超过上限：手上的结果已经说明不了现在
                return (now - since > Self.maxReadDuration ? Snapshot() : latest, false, b.generation)
            }
            b.inFlightSince = now
            return (latest, true, b.generation)
        }
        if start { read(pid: pid, generation: generation) }
        return current
    }

    private func read(pid: pid_t, generation: Int) {
        let box = box
        queue.async {
            let started = Self.uptime()
            let windows = autoreleasepool { UUAccessibility.windows(pid: pid) }
            let took = Self.uptime() - started
            let tooSlow = took > Self.maxReadDuration
            if tooSlow {
                Log.warn(String(format: "读 UU 控制端表格用了 %.1fs，结果丢弃", took))
            }
            let table = tooSlow ? .unreadable : windows.map(ControllerTable.init(windows:)) ?? .unreadable
            let snapshot = Snapshot(table: table, platform: tooSlow ? nil : windows.flatMap(ControllerTable.platform(in:)),
                                    started: started, completed: started + took)
            if !tooSlow, let windows, ControllerTable.shouldRevealLocalPage(windows: windows),
               UUAccessibility.revealLocalControllerPage(pid: pid) {
                Log.info("UU 本机被控详情收着，已在后台展开控制端表格")
            }
            box.withLock { b in
                guard b.generation == generation else { return }
                b.inFlightSince = nil
                b.latest = snapshot
            }
        }
    }

    /// 没授权或 UU 没在运行：清空，在途的读取结果作废
    private func reset() {
        box.withLock { b in
            b.generation += 1
            b.inFlightSince = nil
            b.latest = Snapshot()
        }
    }

    private nonisolated static func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
}
