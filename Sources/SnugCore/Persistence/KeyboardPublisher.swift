import Foundation

/// 同一请求的心跳保留身份。启动内按单调时钟排序，墙钟只用于跨进程核对有效期。
public struct KeyboardPublisher {
    private let url: URL
    private var last: SessionKeyboard?
    private var written: Date?
    public private(set) var changedAt: TimeInterval?
    public private(set) var requestID: UUID?
    private var order: UInt64 = 0

    public init(url: URL) { self.url = url }

    public func expired(at now: Date) -> Bool {
        guard let written, last?.active == true else { return false }
        return !(0..<20).contains(now.timeIntervalSince(written))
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
        changedAt = request
        requestID = id
        order = sequence
        return true
    }
}
