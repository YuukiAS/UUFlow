import Foundation

/// 只有当前服务持有的那一条显示断言可补足缺失的停止记录。系统休眠、用户活动都不能代替。
package enum DisplayAssertion: Equatable, Sendable {
    case unknown, absent, held(UInt64)

    package static func read(_ rows: [[String: Any]]) -> Self {
        let matches = rows.filter {
            $0["AssertType"] as? String == "PreventUserIdleDisplaySleep"
                && $0["AssertName"] as? String == "UURemote Disable Display Sleep"
                && ($0["AssertLevel"] as? NSNumber)?.intValue == 255
        }
        guard !matches.isEmpty else { return .absent }
        guard matches.count == 1, let id = matches[0]["GlobalUniqueID"] as? NSNumber,
              id.int64Value > 0 else { return .unknown }
        return .held(id.uint64Value)
    }
}

/// 日志和防休眠断言都不是控制端身份。断言只能延续已有证据，不得单独触发接管。
package struct CaptureContinuity: Sendable {
    package private(set) var generation = UUID()
    package private(set) var retired = false
    private var assertion: UInt64?
    private var lastProof: TimeInterval?
    private var missingSince: TimeInterval?
    private var released: UInt64?
    private var candidate: UInt64?
    private var candidateSample: TimeInterval = 0
    package var timedOut: Bool { retired && released == nil && candidate == nil && assertion == nil }

    package init() {}

    package mutating func interrupt() {
        // 锁屏、休眠和采样超时只撤销输入许可。服务没有换代时不能忘记已释放的断言。
        generation = UUID()
        lastProof = nil
        retired = retired || assertion != nil
    }

    package mutating func sample(capture: Bool?, live: Bool, power: DisplayAssertion, now: TimeInterval,
                                 measuredAt: TimeInterval? = nil) -> Bool {
        if case .held(let id) = power {
            if released == id { return false }
            if candidate == id {
                // 两次轮询可能拿到同一份后台快照。只有独立读数才能确认这次换代。
                guard (measuredAt ?? now) > candidateSample, live || capture == true else { return false }
                candidate = nil
            } else if retired && assertion == id && released == nil {
                guard live else { return false }
            } else if retired || (assertion != nil && assertion != id) {
                // 不能用上一代的开流或在途读数给新断言作证。下一拍再接收新读数。
                let previous = released ?? assertion
                self = CaptureContinuity()
                released = previous
                candidate = id
                candidateSample = measuredAt ?? now
                retired = true
                return false
            }
            guard assertion == id || live || capture == true else { return false }
            assertion = id
            retired = false
            released = nil
            lastProof = now
            missingSince = nil
            return true
        }
        if released != nil || candidate != nil { return false }
        if assertion != nil && power == .absent {
            missingSince = missingSince ?? now
            if let missingSince, now - missingSince >= CaptureSessionState.restartGrace {
                // 已经配对过的断言确认释放后，旧浮层、表格和漏停的日志不能重新入场。
                let previous = assertion
                self = CaptureContinuity()
                released = previous
                retired = true
                return false
            }
        } else if power != .unknown {
            missingSince = nil
        }
        if retired && assertion != nil { return false }
        if live && missingSince == nil {
            retired = false
            lastProof = now
            return capture == true
        }
        guard !retired else { return false }
        if lastProof == nil && capture == true { lastProof = now }
        guard let lastProof else { return false }
        guard (0..<10).contains(now - lastProof) else {
            self = CaptureContinuity()
            retired = true
            return false
        }
        return capture != false || assertion != nil
    }
}
