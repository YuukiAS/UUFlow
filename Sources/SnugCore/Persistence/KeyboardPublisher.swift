import Foundation

/// 同一请求的心跳保留身份。启动内按单调时钟排序，墙钟只用于跨进程核对有效期。
public struct KeyboardPublisher {
    private let url: URL
    private var last: SessionKeyboard?
    private var written: Date?
    private var writtenUptime: UInt64 = 0
    public private(set) var changedAt: TimeInterval?
    public private(set) var requestID: UUID?
    private var order: UInt64 = 0

    public init(url: URL) { self.url = url }

    /// 助手可能在两拍之间观察到回拨。只让本次明确被撤销的请求进入重新识别。
    public func revoked(by data: Data?, now: Date) -> Bool {
        guard last?.active == true, let requestID, let data,
              let report = try? JSONDecoder().decode(KeyboardService.Report.self, from: data),
              report.request_id == requestID, report.source == "uuflow",
              (0...5).contains(now.timeIntervalSince1970 - report.checked_at) else { return false }
        return report.state_reason == "out_of_order" || report.state_reason == "expired"
    }

    public func expired(at now: Date, uptime: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        guard let written, last?.active == true else { return false }
        return uptime < writtenUptime || uptime - writtenUptime >= 20_000_000_000
            || !(0..<20).contains(now.timeIntervalSince(written))
    }

    @discardableResult
    public mutating func publish(_ keyboard: SessionKeyboard, now: Date) throws -> Bool {
        let age = written.map { now.timeIntervalSince($0) } ?? 0
        let changed = keyboard != last || age < 0
        guard changed || (keyboard.active && age >= 5) else { return false }
        let stamp = now.timeIntervalSince1970
        // 缓存与实读的切换立即写出，但助手仍在执行同一个请求。
        let renewed = age < 0 || age >= 20 || keyboard.episodeID != last?.episodeID || keyboard.name != last?.name
            || keyboard.mode != last?.mode || keyboard.selection != last?.selection
        let request = renewed ? stamp : changedAt ?? stamp
        let id = renewed ? UUID() : requestID ?? UUID()
        let heartbeat = DispatchTime.now().uptimeNanoseconds
        let sequence = renewed || order == 0 ? heartbeat : order
        let state: [String: Any] = [
            "schema_version": 2, "request_order": sequence, "episode_active": keyboard.active,
            "heartbeat_uptime_ns": heartbeat,
            "effective_mode": keyboard.mode.rawValue, "held": keyboard.held,
            "controller_name": keyboard.name.map { $0 as Any } ?? NSNull(),
            "updated_at": stamp, "changed_at": request, "request_id": id.uuidString
        ]
        let data = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        last = keyboard
        written = now
        writtenUptime = heartbeat
        changedAt = request
        requestID = id
        order = sequence
        return true
    }
}
