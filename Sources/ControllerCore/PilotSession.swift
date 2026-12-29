/// 一次启动只接收一个明确会话。焦点或身份缺证不续期，换手、结束或断线不可沿用。
public struct PilotSession {
    private let expected: String
    private var seen: UInt64?
    private var closed = false
    public init(expected: String) { self.expected = expected }

    public mutating func sample(active: Bool, fresh: Bool, names: [String], now: UInt64) {
        if seen != nil && (!active || (fresh && !names.isEmpty && names != [expected])) { closed = true }
        guard !closed, !expected.isEmpty, active, fresh, names == [expected] else {
            if fresh || !active { valid = false }
            return
        }
        // 不能在失效后用一个迟到的好样本接完之前的半帧。
        if let seen, now < seen || now - seen > 1050 {
            closed = true
            return
        }
        seen = now
        valid = true
    }

    private var valid = false
    public func permits(_ now: UInt64) -> Bool {
        guard !closed, valid, let seen, now >= seen else { return false }
        // 第一次轮询发起异步读取，第二次采纳，第三次才替换。覆盖两拍和 50 ms 调度余量。
        return now - seen <= 1050
    }
}

public struct InputPair {
    private var original: String?
    public init() {}
    public mutating func next(current: String, abc: String, chinese: [String]) -> String? {
        guard !abc.isEmpty else { return nil }
        if current == abc {
            if let original { return chinese.contains(original) ? original : nil }
            return chinese.count == 1 ? chinese.first : nil
        }
        guard chinese.contains(current) else { return nil }
        original = current
        return abc
    }
}

extension Pilot {
    public mutating func choose(from displayed: ShortcutRouter) {
        guard router.owns(displayed), displayed.ready, router.ready, displayed.generation == router.generation,
              displayed.target == router.target, displayed.destination == router.destination else { return }
        router.select(displayed.destination == .local ? .remote : .local)
    }
}
