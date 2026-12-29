import Foundation

/// 助手订阅跨会话保留，和本次选档、执行成功分别判断。
public enum KeyboardLink: Equatable, Sendable {
    case unknown, legacy, manual, automatic

    private struct Policy: Decodable {
        let source: String
        let checked_at: Double
        let uuflow_schema: Int?
        let state_reason: String?
        let mode: String?
        let applied: Bool?
    }

    public static func idleClosed(_ data: Data, now: Date) -> Bool {
        guard let report = try? JSONDecoder().decode(Policy.self, from: data),
              report.applied == true, report.mode == "off" else { return false }
        switch read(data, now: now) {
        case .automatic: return report.state_reason == "ended" || report.state_reason == "expired"
        case .manual: return report.state_reason == "manual_selection"
        default: return false
        }
    }

    public func confirmed(_ enabling: Bool, service: KeyboardService, idleClosed: Bool) -> Bool {
        enabling ? self == .automatic && (service == .applied || idleClosed)
                 : self == .manual && idleClosed
    }

    public static func read(_ data: Data, now: Date) -> Self {
        guard let report = try? JSONDecoder().decode(Policy.self, from: data),
              report.state_reason != "keeper_failure", (0...5).contains(now.timeIntervalSince1970 - report.checked_at) else { return .unknown }
        switch (report.uuflow_schema, report.source) {
        case (nil, "manual_keeper"), (1, "manual_keeper"), (1, "uuflow"): return .legacy
        case (2, "manual_keeper"): return .manual
        case (2, "uuflow"): return .automatic
        default: return .unknown
        }
    }
}
