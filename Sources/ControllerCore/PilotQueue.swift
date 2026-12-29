/// 只保留至多四个已识别的动作，前一次读回期间也能按顺序收齐下一次请求。
public struct PilotQueue {
    public struct Action {
        public let intent: ShortcutRouter.Intent
        public let slot: Int
        fileprivate let time: UInt64
        public func fresh(at now: UInt64) -> Bool {
            now >= time && now - time <= 1800
        }
    }

    private var pair: PilotPair
    private var waiting: [Action] = []
    public var lostFrame: Bool { pair.lostFrame }
    public private(set) var expired: [Int] = []
    public var count: Int { pair.count }
    public init(_ pair: PilotPair) { self.pair = pair }

    public mutating func receive(_ code: Int, now: UInt64, delivered: UInt64? = nil, since: UInt64? = nil) -> Int? {
        if let since, now <= since { pair.cancel(); return nil }
        if let delivered, now == 0 || delivered < now || delivered - now > 400 {
            pair.cancel()
            return nil
        }
        guard let intent = pair.accept(code, at: now) else { return nil }
        waiting.append(Action(intent: intent, slot: count, time: now))
        return count
    }

    @discardableResult
    public mutating func keyboardChanged(active: Bool, changed: Bool) -> Bool {
        // 采样间隙也可能手动换档。已有序号保留，旧档的半帧和排队动作全部丢弃。
        guard !active || changed else { return false }
        cancel()
        return true
    }

    public mutating func cancel() {
        pair.cancel()
        waiting.removeAll()
    }

    public mutating func next(at now: UInt64) -> Action? {
        expired.removeAll()
        guard !lostFrame else { return nil }
        while !waiting.isEmpty {
            let action = waiting.removeFirst()
            if action.fresh(at: now) { return action }
            expired.append(action.slot)
        }
        return nil
    }
}
