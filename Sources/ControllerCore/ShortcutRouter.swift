import Foundation

/// 只处理隔离输入。生产端尚未注册任何系统热键、监听器或通信通道。
public struct ShortcutRouter: Sendable {
    public enum Key: Hashable, Sendable {
        case leftControl, rightControl, alt, tab, other(UInt16)
    }
    public enum Reason: CaseIterable, Sendable {
        case lostFocus, ended, untrusted, failure
    }
    public enum Destination: Equatable, Sendable {
        case local, remote
    }
    public enum Intent: Equatable, Sendable {
        case switchApplication
    }
    public struct Request: Equatable, Sendable {
        fileprivate let origin: UUID
        public let target: String
        public let generation: UInt64
        public let sequence: UInt64
        public let intent: Intent
    }
    public enum Decision: Equatable, Sendable {
        case pass
        case consume
        case send(Request)
    }

    public private(set) var destination = Destination.local
    public private(set) var reason: Reason? = .ended
    public private(set) var target: String?
    public private(set) var generation: UInt64 = 0
    public var ready: Bool { target != nil && reason == nil }
    public init() {}

    // 按下与松开使用同一个单调毫秒时钟。500 是隔离验证的边界，待控制端实测。
    private var held = Set<Key>()
    private var captured = Set<Key>()
    private var candidate: (key: Key, start: UInt64)?
    private let origin = UUID()
    private var sequence: UInt64 = 0
    private var delivered: UInt64 = 0
    private var discarded = Set<Key>()

    /// 新确认或重新聚焦时，已经按住的键只能参与组合，不能补出一次单击。
    public mutating func confirm(_ identity: String, held: Set<Key> = []) {
        guard !identity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              identity.count <= 256, identity.rangeOfCharacter(from: .controlCharacters) == nil else {
            return reset(.untrusted)
        }
        reset(.ended)
        self.held = held
        target = identity
        reason = nil
    }

    public mutating func reset(_ why: Reason) {
        generation &+= 1
        target = nil
        destination = .local
        reason = why
        candidate = nil
        held.removeAll()
        // 仅抑制已消费的同一按键尾部，清空所有可触发动作的状态。
        discarded.formUnion(captured)
        captured.removeAll()
    }

    public mutating func select(_ choice: Destination) {
        candidate = nil
        guard ready, choice != destination else { return }
        generation &+= 1
        destination = choice
    }

    /// 本机与普通键透传。远端只发一个动作，已截获的 Tab 重复及松开均不再送本机。
    public mutating func handle(_ key: Key, down: Bool, at tick: UInt64, repeating: Bool = false) -> Decision {
        if discarded.contains(key) {
            if !down {
                discarded.remove(key)
                held.remove(key)
                return .consume
            }
            if repeating || held.contains(key) { return .consume }
            discarded.remove(key)
        }
        guard ready else { return .pass }
        if down {
            candidate = nil
            let alone = held.isEmpty
            let altOnly = held == [.alt]
            guard held.insert(key).inserted, !repeating else {
                return captured.contains(key) ? .consume : .pass
            }
            if alone && (key == .leftControl || key == .rightControl) {
                candidate = (key, tick)
            }
            if destination == .remote && altOnly && key == .tab {
                captured.insert(key)
                return send(.switchApplication)
            }
            return .pass
        }
        let consumed = captured.remove(key) != nil
        let pending = candidate
        candidate = nil
        if held.remove(key) != nil, held.isEmpty, !repeating, let pending, pending.key == key,
           tick >= pending.start, tick - pending.start < 500 {
            select(destination == .local ? .remote : .local)
        }
        return consumed ? .consume : .pass
    }

    private mutating func send(_ intent: Intent) -> Decision {
        guard let target, ready, destination == .remote else { return .consume }
        sequence &+= 1
        return .send(Request(origin: origin, target: target, generation: generation, sequence: sequence, intent: intent))
    }

    /// 发送前再核对确认轮次。同名目标重连后的旧动作无效。
    public mutating func acceptOnce(_ request: Request) -> Bool {
        guard ready, destination == .remote, request.generation == generation, request.target == target,
              request.origin == origin, request.sequence > delivered, request.sequence <= sequence else { return false }
        delivered = request.sequence
        return true
    }
}
