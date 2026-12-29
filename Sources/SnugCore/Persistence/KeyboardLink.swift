import Foundation

/// 助手订阅跨会话保留，和本次选档、执行成功分别判断。
public enum KeyboardLink: Equatable, Sendable {
    case unknown, legacy, manual, automatic

    private struct Policy: Decodable {
        let source: String
        let checked_at: Double
        let uuflow_schema: Int?
        let policy_at: Double?
        let selection_updated_at: Double?
        let selected_mode: String?
        let state_reason: String?
        let mode: String?
        let applied: Bool?
    }

    package static func action(_ data: Data, now: Date) -> KeyboardPolicy.Action? {
        guard let report = try? JSONDecoder().decode(Policy.self, from: data),
              report.uuflow_schema == 2, report.state_reason != "keeper_failure",
              (0...5).contains(now.timeIntervalSince1970 - report.checked_at) else { return nil }
        // 策略时间只是锁内比对的身份，不能因墙钟回拨而丢掉停用入口。
        if report.source == "uuflow", let stamp = report.policy_at, stamp >= 0 { return .stop(since: stamp) }
        guard report.source == "manual_keeper", report.applied == true, let mode = report.mode,
              report.selected_mode == mode, ["off", "mobile", "mac", "windows"].contains(mode) else { return nil }
        if report.state_reason == "state_missing", mode == "off", report.selection_updated_at == nil {
            return .enable(from: mode, since: nil)
        }
        guard report.state_reason == "manual_selection" || (report.state_reason == "boot_mismatch" && mode == "off"),
              let stamp = report.selection_updated_at, stamp >= 0 else { return nil }
        return .enable(from: mode, since: stamp)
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

/// 停用可以打断启用的等待，但必须带上实际读到的自动订阅，不能覆盖后来手动选择的档位。
package struct KeyboardPolicy: Equatable, Sendable {
    package enum Action: Equatable, Sendable {
        case enable(from: String, since: TimeInterval?)
        case stop(since: TimeInterval)

        package var enabling: Bool {
            if case .enable = self { return true }
            return false
        }

        package var arguments: [String] {
            switch self {
            case .enable(let mode, let since): ["auto", "--if-manual", mode, since.map { String($0) } ?? "missing"]
            case .stop(let since): ["off", "--if-auto-since", String(since)]
            }
        }
    }

    private var permitted: Action?
    private var request: UUID?
    private var stopping = false
    package init() {}

    package var pending: Bool { request != nil }
    package var action: Action? {
        guard !stopping, let permitted else { return nil }
        return pending && permitted.enabling ? nil : permitted
    }

    package mutating func observe(link: KeyboardLink, service: KeyboardService, permission: Action?) {
        // 回报过期只保留有条件的停用入口。CLI 在同一把锁内再次核验订阅。
        switch link {
        case .manual: permitted = service == .disconnected && permission?.enabling == true ? permission : nil
        case .automatic: permitted = permission?.enabling == false ? permission : nil
        case .unknown:
            if service == .missing || permitted?.enabling == true { permitted = nil }
        case .legacy: permitted = nil
        }
    }

    package mutating func begin(_ next: Action) -> UUID? {
        guard next == action else { return nil }
        request = UUID()
        stopping = !next.enabling
        return request
    }

    package mutating func finish(_ id: UUID) -> Bool {
        guard request == id else { return false }
        request = nil
        stopping = false
        return true
    }
}
