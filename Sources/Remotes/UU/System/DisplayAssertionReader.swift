import Foundation
import IOKit.pwr_mgt
import RemoteUU

/// 在后台取快照。只带回目标进程的一条断言身份，读失败及读数过旧均为未知。
@MainActor
final class DisplayAssertionReader {
    private var job: Task<Void, Never>?
    private var result: DisplayAssertion = .unknown
    private(set) var lastHeldSample: Date?
    private(set) var sampled = -Double.infinity

    func poll(pid: pid_t, now: TimeInterval) -> DisplayAssertion {
        if job == nil && now - sampled >= 1 {
            let started = Date()
            job = Task { [weak self] in
                let snapshot = await Task.detached(priority: .utility) { Self.read(pid) }.value
                guard let self else { return }
                result = snapshot
                if case .held = snapshot { lastHeldSample = started }
                sampled = now
                job = nil
            }
        }
        return (0...2).contains(now - sampled) ? result : .unknown
    }

    nonisolated private static func read(_ pid: pid_t) -> DisplayAssertion {
        var data: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&data) == kIOReturnSuccess,
              let dict = data?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return .unknown }
        return .read(dict[NSNumber(value: pid)] ?? [])
    }
}
