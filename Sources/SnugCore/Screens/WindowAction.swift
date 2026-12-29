import Foundation

/// 菜单、确认与系统提示各有自己的事件身份。旧控件存活到下一帧也不能回答新问题。
public struct WindowAction: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case checking, menu, close, quit, force, sending, waitingForSave, editing, waiting, unavailable
        case sizes, adjusting, preview(TouchSize, TimeInterval), sizeFailed
    }

    public enum Tool: Equatable, Sendable {
        case size, siblings, newWindow, zoom(Int), screenshot
        case trySize(TouchSize), keep(remember: Bool), automatic
    }

    public let id = UUID()
    public let screen: ScreenID
    public let stage: Stage
    public let window: WindowInfo?
    public let app: RunningApp
    public let tabCount: Int?
    public let operation: Stage?
    public let currentWidth: Int?
    public let canEditHere: Bool

    public init(screen: ScreenID, stage: Stage, window: WindowInfo?, app: RunningApp, tabCount: Int? = nil,
                operation: Stage? = nil, currentWidth: Int? = nil, canEditHere: Bool = false) {
        self.currentWidth = currentWidth
        self.canEditHere = canEditHere
        self.operation = [.close, .quit, .force].contains(stage) ? stage : operation
        self.tabCount = tabCount
        self.screen = screen
        self.stage = stage
        self.window = window
        self.app = app
    }

    func next(_ stage: Stage, currentWidth: Int? = nil, canEditHere: Bool = false) -> Self {
        Self(screen: screen, stage: stage, window: window, app: app, tabCount: tabCount, operation: operation,
             currentWidth: currentWidth, canEditHere: canEditHere)
    }
}

/// 标题和窗口排序只用于显示。单关不依赖同一程序的其他窗口，整退核对整个实例。
public struct ApplicationWindows: Equatable, Sendable {
    public let launch: Date
    public let bundle: String
    public let keys: Set<WindowKey>
    public let edited: [WindowKey: Bool]
    public let tabCounts: [WindowKey: Int]

    public init(launch: Date, bundle: String, keys: Set<WindowKey>,
                edited: [WindowKey: Bool] = [:], tabCounts: [WindowKey: Int] = [:]) {
        self.edited = edited
        self.tabCounts = tabCounts
        self.launch = launch
        self.bundle = bundle
        self.keys = keys
    }
}

/// 后台辅助功能队列在送出操作前作最后核对。不能持锁执行可能阻塞的系统调用。
public final class WindowPermit: Sendable {
    public let action: WindowAction
    public let original: ApplicationWindows
    private let available = Locked(true)
    private let claimed = Locked<ApplicationWindows?>(nil)
    var sentScope: ApplicationWindows? { claimed.withLock { $0 } }

    public let display: DisplayID?
    public let anchor: WindowKey?
    private let bounds: CGRect?

    init(_ action: WindowAction, _ original: ApplicationWindows, display: DisplayID? = nil,
         anchor: WindowKey? = nil, bounds: CGRect? = nil) {
        self.display = display
        self.anchor = anchor
        self.bounds = bounds
        self.action = action
        self.original = original
    }

    func cancel() { available.withLock { $0 = false } }

    /// 只处理应用明确给出的编辑状态。无此属性的应用自行显示原生保存提示。
    func unsaved(in scope: ApplicationWindows) -> Set<WindowKey> {
        guard action.stage == .close || action.stage == .quit else { return [] }
        return Set(scope.edited.compactMap { key, value in
            value && (action.stage == .quit || action.window?.key == key) ? key : nil
        })
    }

    func ready(_ scope: ApplicationWindows) -> Bool {
        unsaved(in: scope).isEmpty && unsaved(in: original).allSatisfy { scope.edited[$0] == false }
    }

    public func claim(_ current: ApplicationWindows?, focus: WindowKey?, frame: CGRect?, screen: CGRect?) -> Bool {
        available.withLock { value in
            defer { value = false }
            guard value, let current, matches(current), ready(current), let bounds, screen == bounds else { return false }
            if let anchor {
                guard let focus else { return false }
                if focus != anchor {
                    guard let frame, !bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
                }
            }
            // 用户在确认后可能先存了文稿。强退和新弹窗要与真正发出请求时的范围比较。
            claimed.withLock { $0 = current }
            return true
        }
    }

    func matches(_ current: ApplicationWindows?) -> Bool {
        guard let current, current.launch == original.launch, current.bundle == original.bundle,
              current.bundle == action.app.app.bundleID else { return false }
        if action.stage == .force && (current.edited != original.edited || current.tabCounts != original.tabCounts) {
            return false
        }
        if action.stage == .quit && current.tabCounts != original.tabCounts { return false }
        // 等待期间新增的编辑没有被本次确认覆盖。不能在下次读不到其状态时继续退出。
        if !unsaved(in: current).isSubset(of: unsaved(in: original)) { return false }
        if let key = action.window?.key {
            guard current.keys.contains(key) else { return false }
            if let count = original.tabCounts[key], current.tabCounts[key] != count { return false }
        }
        if action.stage == .close || action.stage == .menu { return action.window != nil }
        return original.keys == current.keys && action.app.windows.allSatisfy { current.keys.contains($0.key) }
    }
}
