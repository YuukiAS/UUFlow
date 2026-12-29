// 由推流事件推出「此刻 UU 是否在推流」（纯值类型，时间由调用方给）。
// active：从推流开始算起，到「终止事件之后 restartGrace 内没有任何重新开始的迹象」为止。
// 「重新开始」除了新的推流开始，还包括新建编码会话：2026-11-12 的真实日志里，UU 会在推流中途
// 结束一个编码会话（带 encoded 摘要）再立刻新建一个，不发新的推流开始——
// 19:01:23.822 结束、23.831 新建，推流一直持续到 43.417；17:56:34.133 结束、.136 新建，持续到 18:00:52。
// 只认推流开始的话，这两段会在会话进行中误判为已停流。
// 探测性的编码会话（没有 encoded 摘要）不算终止；单独出现的新建编码会话也不会让状态变成推流中
// （UU 进程启动时会成批试探编码参数）。
// 顺带记下「UU 在推哪块屏」：推流开始前最后一次被描述的那块屏（UU 先枚举全部屏幕，再为要推的那块建过滤器、开推）。
// UU 一次远程开头会先后起两路推流：第一路是画面，推用户在看的那块；紧跟着（中间没有终止）再起一路常驻的，
// 开推前描述的总是主屏，一直推到远程结束。这第二路不能盖掉第一路的屏——
// 22:57:12.969 先为 79（手机屏）开推，13.023 又为 1 开推，画面一直在 79 上
import Foundation
import SnugCore

package struct CaptureSessionState: Sendable {
    /// 终止事件之后等这么久，没有重新开始才算真的停了（加屏、撤屏等屏幕组合变化时 UU 会停流再重开）
    package static let restartGrace: TimeInterval = 3

    // 只为乱序日志保留短尾。更早的记录折入基线，不能再由迟报改写。
    private var checkpoint = Streams()
    private var through: Date?
    private var tail: [CaptureLogRecord] = []
    private var current = Streams()

    package init() {}

    package mutating func apply(_ record: CaptureLogRecord) {
        if let through, record.instant <= through { return }
        if tail.last.map({ $0.instant < record.instant }) ?? true {
            tail.append(record)
            current.apply(record)
        } else {
            // 同一时刻不靠回调先后判断，先认开流，再认停止。
            if record.event == .captureStarted || record.event == .captureStopped, tail.contains(record) { return }
            let index = tail.firstIndex {
                $0.instant > record.instant || ($0.instant == record.instant && $0.event == .captureStopped)
            } ?? tail.endIndex
            tail.insert(record, at: index)
            current = checkpoint
            for row in tail { current.apply(row) }
        }
        if tail.count > 256 {
            for row in tail.prefix(128) { checkpoint.apply(row) }
            through = tail[127].instant
            tail.removeFirst(128)
        }
    }

    package mutating func retire(before boundary: Date) {
        let surviving = tail.filter { $0.instant >= boundary }
        self = CaptureSessionState()
        for record in surviving { apply(record) }
    }

    package func isActive(at now: Date) -> Bool { current.isActive(at: now) }
    package func streamingDisplay(at now: Date) -> DisplayID? {
        isActive(at: now) ? current.captured : nil
    }

    package static func resumed(history: [CaptureLogRecord], live: [CaptureLogRecord], server: pid_t?,
                                since start: Date? = nil) -> CaptureSessionState {
        var state = CaptureSessionState()
        guard let server else { return state }
        let records = history.filter { $0.processID == server } + live.filter { $0.processID == server || $0.processID == nil }
        for r in records.sorted(by: { $0.instant < $1.instant }) where r.instant >= (start ?? .distantPast) {
            state.apply(r)
        }
        return state
    }
}

private struct Streams: Sendable {
    private var active = false
    private var streams: Set<UInt64> = []
    private var anonymous = 0
    private var hadMultiple = false
    private var primary: UInt64?
    private var allStopped = false
    private var pendingEndAt: Date?
    private var lastDescribed: DisplayID?
    private(set) var captured: DisplayID?
    /// 上次推流开始之后见过终止：没见过就是紧跟着起的第二路，不改 captured
    private var stoppedSinceStart = true

    mutating func apply(_ record: CaptureLogRecord) {
        settle(before: record.date)
        switch record.event {
        case .displayDescribed(let id):
            lastDescribed = id
        case .captureStarted:
            // 单路匿名停流后直接重建，旧路被替换。仅编码重建则仍沿用原路。
            if pendingEndAt != nil && !hadMultiple && streams.isEmpty { anonymous = 0 }
            if allStopped { hadMultiple = false }
            if let key = record.stream {
                guard streams.insert(key).inserted else { return }
            } else {
                anonymous += 1
            }
            if streams.count + anonymous > 1 { hadMultiple = true }
            if !active || stoppedSinceStart {
                captured = lastDescribed
                primary = record.stream
            }
            lastDescribed = nil
            allStopped = false
            stoppedSinceStart = false
            active = true
            pendingEndAt = nil
        case .encoderCreated:
            if !allStopped { pendingEndAt = nil }
        case .captureStopped, .encoderEnded:
            if let key = record.stream {
                guard streams.remove(key) != nil else { return }
                if !streams.isEmpty || anonymous > 0 {
                    if primary == key {
                        primary = nil
                        captured = nil
                        stoppedSinceStart = true
                    }
                    return
                }
                allStopped = true
            } else if anonymous > 0 {
                // 对象字段被隐藏时，只消费去重后的明确停止。伴生帧状态和编码摘要不再各扣一路。
                guard record.event == .captureStopped, !record.frameStatus else {
                    // 始终只有一条匿名流时，保留缺失停止记录的旧兜底。多路刚减到一路不能这样判。
                    if !hadMultiple && pendingEndAt == nil {
                        stoppedSinceStart = true
                        pendingEndAt = record.date
                    }
                    return
                }
                anonymous -= 1
                if anonymous > 0 || !streams.isEmpty {
                    // 仍有采集，但不知道是哪条匿名流停止。具名主路不受影响。
                    if primary == nil { captured = nil; stoppedSinceStart = true }
                    return
                }
                allStopped = true
            } else if !streams.isEmpty || allStopped {
                return
            }
            stoppedSinceStart = true
            if active, pendingEndAt == nil { pendingEndAt = record.date }
        case .encoderProbeEnded:
            break
        }
    }

    func isActive(at now: Date) -> Bool {
        guard active else { return false }
        guard let end = pendingEndAt else { return true }
        return now.timeIntervalSince(end) <= CaptureSessionState.restartGrace
    }

    /// 宽限已过的终止先落定，免得之后来的事件把一段早已结束的推流续上
    private mutating func settle(before date: Date) {
        if active, !isActive(at: date) {
            active = false
            streams.removeAll()
            anonymous = 0
            hadMultiple = false
            lastDescribed = nil
            primary = nil
            allStopped = false
            pendingEndAt = nil
            captured = nil
            stoppedSinceStart = true
        }
    }
}
