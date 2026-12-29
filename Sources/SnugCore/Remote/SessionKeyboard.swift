import Foundation

public enum KeyboardMode: String, Codable, CaseIterable, Sendable {
    case windows, mac, off
}

/// 覆盖期间仍跟踪自动判断。这样切回自动时，看到的是当前控制端而非覆盖前的旧设备。
public struct SessionKeyboard: Equatable, Sendable {
    public private(set) var active = false
    public private(set) var name: String?
    public private(set) var selection: KeyboardMode?
    public private(set) var automatic: KeyboardMode?
    public private(set) var observed = false

    private var lastPlatform: KeyboardMode?
    private var platformHeld = false
    private(set) var episodeID: UUID?
    private var inputGeneration: UUID?

    public init() {}

    public var mode: KeyboardMode { selection ?? automatic ?? .off }
    public var held: Bool { selection == nil && automatic != nil && (!observed || platformHeld) }
    public var unknown: Bool { active && automatic == nil && selection == nil }

    public mutating func select(_ mode: KeyboardMode?) {
        if active { selection = mode }
    }

    public mutating func suspend() {
        let disabled = selection == .off
        self = SessionKeyboard()
        if disabled { selection = .off }
    }

    public mutating func update(_ session: RemoteSession, changes: [SessionTransition], bindings: [ControllerBinding]) {
        if changes.contains(.ended) { self = SessionKeyboard() }
        let reading = session.tracked?.observation
        // 跨断连边界的迟报会被整份丢弃。屏幕还在等重连，不代表键盘可以重新选档。
        if reading == nil, session.inEpisode, !session.isConnected || !active {
            suspend()
            return
        }
        if reading?.inputSuspended == true || (reading?.inputGeneration != nil && !session.isConnected) {
            suspend()
            return
        }
        if let generation = reading?.inputGeneration, inputGeneration != generation {
            suspend()
            inputGeneration = generation
        }
        observe(active: session.inEpisode, names: session.isConnected ? session.observedControllers : [],
                platform: reading?.keyboardPlatform, bindings: bindings)
    }

    public mutating func observe(active: Bool, names: [String], platform: KeyboardMode? = nil,
                                 bindings: [ControllerBinding]) {
        guard active else { self = SessionKeyboard(); return }
        if !self.active { episodeID = UUID() }
        self.active = true
        observed = names.count == 1
        if let name, !names.isEmpty, !names.contains(name) {
            // 屏幕重连期可以跨换手，已授权的键盘增强只属于原控制端。
            episodeID = UUID()
            if selection != .off { selection = nil }
        }
        if observed, let current = names.first {
            if current != name || platform != nil { lastPlatform = platform }
            name = current
        } else if let name, !names.isEmpty, !names.contains(name) {
            // 多行已排除原控制端。之后空读时也不能复活上一台的模式。
            self.name = nil
            lastPlatform = nil
        }
        let saved = bindings.first { $0.name == name }?.keyboardMode
        automatic = saved ?? lastPlatform
        platformHeld = saved == nil && platform == nil && lastPlatform != nil
    }
}
