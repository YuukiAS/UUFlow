/// 只在 UU 已确认的控制窗口中使用保留功能键。配对只防止串轮，不能代替身份确认。
public struct PilotPair: Sendable {
    private let rank: Int
    private var started: UInt64?
    private var buffer: [Int] = []
    private var inbox = Pilot.Inbox()
    public var count: Int { inbox.count }
    public static let length = 8

    public init?(_ value: String) {
        var available = Array("1234".utf8)
        guard value.utf8.count == available.count else { return nil }
        var n = 0
        for key in value.utf8 {
            guard let i = available.firstIndex(of: key) else { return nil }
            n = n * available.count + i
            available.remove(at: i)
        }
        rank = n
    }

    /// F13 定界，之后五位携带完整配对、序号和动作，两位校验。
    /// 相邻键不同，旧版要求的两个相同前导键在新版中不会出现。
    public func keys(_ action: Int) -> [Int] {
        guard (13..<333).contains(action) else { return [] }
        var payload = (action - 13) * 24 + rank
        var keys = [13]
        var previous = 14
        func append(_ digit: Int) {
            let key = 14 + digit
            previous = key >= previous ? key + 1 : key
            keys.append(previous)
        }
        for _ in 0..<5 {
            append(payload % 6)
            payload /= 6
        }
        let check = keys.reduce(0) { ($0 * 7 + $1) % 31 }
        append(check % 6)
        append(check / 6)
        return keys
    }

    public mutating func cancel() {
        buffer.removeAll(keepingCapacity: true)
        started = nil
    }

    public mutating func accept(_ code: Int, at now: UInt64) -> ShortcutRouter.Intent? {
        if code == 13 {
            cancel()
            buffer.append(code)
            started = now
            return nil
        }
        guard (14...20).contains(code), let started, now >= started, now - started <= 400,
              buffer.last != code else { cancel(); return nil }
        buffer.append(code)
        guard buffer.count == Self.length else { return nil }
        defer { cancel() }
        let width = ShortcutRouter.Intent.allCases.count
        for intent in ShortcutRouter.Intent.allCases {
            let action = 13 + count * width + intent.rawValue
            if buffer == keys(action) { return inbox.receive(action, trusted: true) }
        }
        return nil
    }
}
