import Foundation

/// 只确认本次请求。旧助手仍在手动执行时，不能把碰巧同名的模式显示成自动增强已生效。
public enum KeyboardService: Equatable, Sendable {
    case missing, disconnected, unavailable, applied, releasing, releaseUnknown

    struct Report: Decodable {
        let source: String
        let selection_updated_at: TimeInterval?
        let request_id: UUID?
        let checked_at: TimeInterval
        let applied: Bool
        let mode: String?
        let reason: String?
        let state_reason: String?
    }

    public static func read(_ data: Data?, installed: Bool, mode: KeyboardMode,
                            changedAt: TimeInterval?, now: Date, requestID: UUID? = nil) -> Self {
        guard installed else { return .missing }
        guard let data, let report = try? JSONDecoder().decode(Report.self, from: data),
              (0...5).contains(now.timeIntervalSince1970 - report.checked_at) else { return .unavailable }
        if report.source == "manual_keeper" { return report.applied ? .disconnected : .unavailable }
        guard report.source == "uuflow", requestID == nil || requestID == report.request_id,
              let changedAt, report.selection_updated_at == changedAt,
              report.checked_at >= changedAt else { return .unavailable }
        if !report.applied && requestID != nil && report.mode == nil {
            if report.reason == "release_unconfirmed" { return .releaseUnknown }
            if report.reason == "handoff_pending" { return .releasing }
        }
        return report.applied && report.mode == mode.rawValue ? .applied : .unavailable
    }
}
