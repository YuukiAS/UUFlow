import Foundation

/// 平台层只传入事件边缘，不持久化按键。系统钩子与投递留给显式启用的试验入口。
public struct ShortcutRouter: Sendable {
    public enum Key: Hashable, Sendable {
        case leftControl, rightControl, alt, rightAlt, shift, rightShift, system, rightSystem
        case tab, capsLock, left, right, s, other(UInt16)
    }
    public static func windowsKey(_ vk: UInt16) -> Key {
        switch vk {
        case 0xA2: .leftControl
        case 0xA3: .rightControl
        case 0xA4: .alt
        case 0xA5: .rightAlt
        case 0xA0: .shift
        case 0xA1: .rightShift
        case 0x5B: .system
        case 0x5C: .rightSystem
        case 0x25: .left
        case 0x27: .right
        case 0x53: .s
        case 9: .tab
        case 20: .capsLock
        default: .other(vk)
        }
    }

    public enum Reason: CaseIterable, Sendable {
        case lostFocus, ended, untrusted, failure
    }
    public enum Destination: Equatable, Sendable {
        case local, remote
    }
    public enum Intent: Int, CaseIterable, Codable, Sendable {
        case switchApplication, switchInputSource, previousSpace, nextSpace, region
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
    public enum Platform: Sendable { case mac, windows }
    public let platform: Platform
    public init(platform: Platform = .mac) { self.platform = platform }
    public private(set) var localCaps: Bool?
    public mutating func observeLocalCaps(_ value: Bool) { localCaps = value }
    private var awaiting: (request: Request, tick: UInt64, accepted: Bool)?
    private var report: (value: String, tick: UInt64)?
    private static let reportLifetime: UInt64 = 5000

    public func inputSource(at tick: UInt64) -> String? {
        guard let report, tick >= report.tick, tick - report.tick <= Self.reportLifetime else { return nil }
        return report.value
    }

    /// 调用方必须先核实回报来源。只接受当前轮次最后一次已交付请求的返回值。
    public mutating func recordSource(_ value: String, for request: Request, at tick: UInt64) -> Bool {
        guard let pending = awaiting, pending.request == request, pending.accepted,
              tick >= pending.tick, tick - pending.tick <= Self.reportLifetime,
              value.count <= 128, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        awaiting = nil
        report = (value, tick)
        return true
    }

    // 按下与松开使用同一个单调毫秒时钟。500 是隔离验证的边界，待控制端实测。
    private var held = Set<Key>()
    private var captured = Set<Key>()
    private var candidate: (key: Key, start: UInt64)?
    private let origin = UUID()
    func owns(_ snapshot: Self) -> Bool { snapshot.origin == origin }
    private var sequence: UInt64 = 0
    private var delivered: UInt64 = 0
    private var discarded = Set<Key>()
    private(set) var tailRepeats: UInt64 = 0
    public var draining: Bool { !discarded.isEmpty || !captured.isEmpty }
    public func awaitingRelease(_ key: Key) -> Bool { discarded.contains(key) || captured.contains(key) }
    public mutating func cancelTap() { candidate = nil }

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
        awaiting = nil
        report = nil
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
        awaiting = nil
        report = nil
        generation &+= 1
        destination = choice
    }

    /// 本机与普通键透传。远端只发一个动作，已截获的 Tab 重复及松开均不再送本机。
    public mutating func handle(_ key: Key, down: Bool, at tick: UInt64, repeating: Bool = false, pointerHeld: Bool = false) -> Decision {
        if discarded.contains(key) {
            if !down {
                discarded.remove(key)
                held.remove(key)
                return .consume
            }
            if repeating || held.contains(key) {
                tailRepeats &+= 1
                return .consume
            }
            discarded.remove(key)
        }
        guard ready else { return .pass }
        if down {
            candidate = nil
            let alone = discarded.isEmpty && held.isEmpty && !pointerHeld
            let intent = destination == .remote && discarded.isEmpty && !pointerHeld ? chord(key) : nil
            // 按键归属从按下延续到松开。期间从面板切换去向也不能截走另一端的松开。
            guard held.insert(key).inserted, !repeating else {
                return captured.contains(key) ? .consume : .pass
            }
            if platform == .windows, destination == .remote, key == .capsLock {
                captured.insert(key)
                if alone { candidate = (key, tick) }
                return .consume
            }
            if alone && (key == .leftControl || key == .rightControl) {
                candidate = (key, tick)
            }
            if let intent {
                captured.insert(key)
                return send(intent)
            }
            return .pass
        }
        let consumed = captured.remove(key) != nil
        let pending = pointerHeld ? nil : candidate
        candidate = nil
        if held.remove(key) != nil, held.isEmpty, !repeating, let pending, pending.key == key,
           tick >= pending.start, tick - pending.start < 500 {
            if key == .capsLock {
                let decision = send(.switchInputSource)
                if case let .send(request) = decision {
                    report = nil
                    awaiting = (request, tick, false)
                }
                return decision
            }
            select(destination == .local ? .remote : .local)
        }
        return consumed ? .consume : .pass
    }

    private func chord(_ key: Key) -> Intent? {
        if key == .tab, held == [.alt] || held == [.rightAlt] { return .switchApplication }
        guard held.count == 2 else { return nil }
        let routing: Set<Key> = platform == .mac ? [.alt, .rightAlt] : [.system, .rightSystem]
        guard !held.isDisjoint(with: routing) else { return nil }
        if key == .s, held.contains(.shift) || held.contains(.rightShift) { return .region }
        guard held.contains(.leftControl) || held.contains(.rightControl) else { return nil }
        return key == .left ? .previousSpace : key == .right ? .nextSpace : nil
    }

    private mutating func send(_ intent: Intent) -> Decision {
        guard let target, ready, destination == .remote else { return .consume }
        sequence &+= 1
        return .send(Request(origin: origin, target: target, generation: generation, sequence: sequence, intent: intent))
    }

    /// 发送前再核对确认轮次。同名目标重连后的旧动作无效。
    public mutating func acceptOnce(_ request: Request) -> Bool {
        guard ready, destination == .remote, request.generation == generation, request.target == target,
              request.origin == origin, request.sequence > delivered, request.sequence == sequence else { return false }
        if awaiting?.request == request { awaiting?.accepted = true }
        delivered = request.sequence
        return true
    }
}

extension ShortcutRouter {
    public static func macKey(_ key: UInt16) -> Key {
        switch key {
        case 59: .leftControl
        case 62: .rightControl
        case 58: .alt
        case 61: .rightAlt
        case 56: .shift
        case 60: .rightShift
        case 55: .system
        case 54: .rightSystem
        case 48: .tab
        case 123: .left
        case 124: .right
        case 1: .s
        default: .other(key)
        }
    }
}

extension ShortcutRouter.Intent {
    /// 两侧同类修饰键归为一个标志，仅用于投递前与原生事件再核对。
    public var macModifiers: Set<ShortcutRouter.Key>? {
        switch self {
        case .switchApplication: [.alt]
        case .previousSpace, .nextSpace: [.alt, .leftControl]
        case .region: [.alt, .shift]
        case .switchInputSource: nil
        }
    }
}
