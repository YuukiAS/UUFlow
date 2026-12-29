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
    private var pressed: [Int: (time: UInt64, consume: Bool)] = [:]
    private var downEdge: Int?
    private var frameStart: UInt64?
    private var lastUp: UInt64?
    public var draining: Bool { pressed.values.contains { $0.consume } }
    private var waiting: [Action] = []
    public var lostFrame: Bool { pair.lostFrame }
    public private(set) var expired: [Int] = []
    public var count: Int { pair.count }
    public init(_ pair: PilotPair) { self.pair = pair }

    /// 来源实例由入口固定。撤权只取消动作资格，已截获的按压仍按原归属收尾。
    public mutating func edge(_ code: Int, down: Bool, repeated: Bool, at time: UInt64,
                              delivered: UInt64, since grant: UInt64?) -> (consume: Bool, slot: Int?) {
        guard (13...20).contains(code) else { return (false, nil) }
        let first = pressed[code]
        if let first, down || time < first.time {
            partialReset()
            return (first.consume, nil)
        }
        let consume: Bool
        if down {
            consume = grant != nil && count < 4 && !lostFrame && !repeated
            // 未来时间戳不能让随后的真实松开一直被当作迟报。
            pressed[code] = (min(time, delivered), consume)
        } else {
            consume = pressed.removeValue(forKey: code)?.consume == true
        }
        guard consume, let grant, time > grant, time <= delivered, delivered - time <= 400,
              !repeated, time >= (lastUp ?? 0) else {
            partialReset()
            return (consume, nil)
        }
        if down {
            guard downEdge == nil, pressed.count == 1 else {
                partialReset()
                return (true, nil)
            }
            if code == 13 { frameStart = time }
            downEdge = code
            return (true, nil)
        }
        guard downEdge == code,
              let start = frameStart, time >= start, time - start <= 400 else {
            partialReset()
            return (consume, nil)
        }
        downEdge = nil
        lastUp = time
        let slot = receive(code, now: time, delivered: delivered, since: grant)
        if slot != nil { frameStart = nil }
        return (true, slot)
    }

    private mutating func partialReset() {
        downEdge = nil
        frameStart = nil
        pair.cancel()
    }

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
        partialReset()
        waiting.removeAll()
    }

    /// 来源无法复核时本轮必须退出。后续按键不能与身份中断前的按压配对。
    public mutating func sourceLost() {
        cancel()
        pressed.removeAll()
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
