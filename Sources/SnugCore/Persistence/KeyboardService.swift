import Foundation

/// 只确认本次请求。旧助手仍在手动执行时，不能把碰巧同名的模式显示成自动增强已生效。
public enum KeyboardService: Equatable, Sendable {
    case missing, disconnected, unavailable, applied, releasing, releaseUnknown

    struct Report: Decodable {
        let source: String
        let uuflow_schema: Int?
        let selected_mode: String?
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
        if report.source == "manual_keeper" {
            // 停用后助手切到手动来源，最后一个按键此时可能还没松开。
            if report.reason == "handoff_pending" || report.reason == "release_unconfirmed" {
                guard report.uuflow_schema == 2, report.state_reason == "manual_selection",
                      !report.applied, report.mode == nil,
                      let selected = report.selected_mode, ["off", "windows", "mac", "mobile"].contains(selected)
                else { return .unavailable }
                return report.reason == "handoff_pending" ? .releasing : .releaseUnknown
            }
            guard report.applied, let actual = report.mode,
                  ["off", "windows", "mac", "mobile"].contains(actual),
                  report.selected_mode == nil || report.selected_mode == actual else { return .unavailable }
            return .disconnected
        }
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
