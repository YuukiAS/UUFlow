/// 只保留至多四个已识别的动作，前一次读回期间也能按顺序收齐下一次请求。
public struct PilotQueue {
    public struct Action {
        public let intent: ShortcutRouter.Intent
        public let slot: Int
        fileprivate let time: UInt64
    }

    private var pair: PilotPair
    private var waiting: [Action] = []
    public var count: Int { pair.count }
    public init(_ pair: PilotPair) { self.pair = pair }

    public mutating func receive(_ code: Int, now: UInt64) -> Int? {
        guard let intent = pair.accept(code, at: now) else { return nil }
        waiting.append(Action(intent: intent, slot: count, time: now))
        return count
    }

    public mutating func cancel() {
        pair.cancel()
        waiting.removeAll()
    }

    public mutating func next(at now: UInt64) -> Action? {
        while !waiting.isEmpty {
            let action = waiting.removeFirst()
            if now >= action.time && now - action.time <= 1800 { return action }
        }
        return nil
    }
}
