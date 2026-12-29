import CoreGraphics

package enum WindowRestore {
    package static let maxTries = 10

    /// 一轮还原只向同一个应用索取一次列表。超时也限于这一轮，不阻断别的应用。
    package struct Lookup<Element> {
        private var byProcess: [Int32: [UInt32: Element]] = [:]
        private var scannedOtherSpaces: Set<Int32> = []
        package private(set) var unavailable: Set<Int32> = []

        package init() {}

        package mutating func find(_ key: WindowKey, visible: (Int32) -> [Element]?,
                                   number: (Element) -> UInt32?, otherSpaces: (Int32) -> (windows: [Element], complete: Bool)) -> Element? {
            if let match = byProcess[key.pid]?[key.id] { return match }
            guard !unavailable.contains(key.pid) else { return nil }
            if byProcess[key.pid] == nil {
                guard let elements = visible(key.pid) else {
                    unavailable.insert(key.pid)
                    return nil
                }
                var index: [UInt32: Element] = [:]
                for item in elements {
                    if let id = number(item) { index[id] = item }
                }
                byProcess[key.pid] = index
            }
            if let match = byProcess[key.pid]?[key.id] { return match }
            if scannedOtherSpaces.insert(key.pid).inserted {
                let result = otherSpaces(key.pid)
                for item in result.windows {
                    if let id = number(item), byProcess[key.pid]?[id] == nil { byProcess[key.pid]?[id] = item }
                }
                if !result.complete { unavailable.insert(key.pid) }
            }
            return byProcess[key.pid]?[key.id]
        }
    }

    /// 连续两次读到同一个尺寸且位置正确时，接受应用自身的尺寸下限。
    package static func settled(_ now: CGRect, after previous: CGRect?, target: CGRect) -> Bool {
        if now.matches(target) { return true }
        guard let previous, now.matches(previous) else { return false }
        return abs(now.minX - target.minX) < 2 && abs(now.minY - target.minY) < 2
    }

    /// 加撤屏时逐窗串行写入，但让同一轮的所有窗口共同等待系统布局。
    /// 句柄只保留到本批结束。夹紧、失效或已就位的窗口不再参加下一轮。
    @discardableResult package static func run<Window>(
        _ snapshot: [WindowKey: CGRect], except: Set<WindowKey>,
        find: (WindowKey) -> Window?, frame: (Window) -> CGRect?,
        apply: (Window, CGRect) -> Void, wait: () -> Void,
        finish: (WindowKey, CGRect?) -> Void
    ) -> Set<WindowKey> {
        var pending: [(key: WindowKey, window: Window, target: CGRect, previous: CGRect?)] = []
        var unreadable = Set<WindowKey>()
        for (key, target) in snapshot where !except.contains(key) {
            guard let window = find(key) else { continue }
            guard let start = frame(window) else { unreadable.insert(key); continue }
            guard !start.matches(target) else { continue }
            pending.append((key, window, target, nil))
        }
        for attempt in 1...maxTries {
            guard !pending.isEmpty else { break }
            for item in pending { apply(item.window, item.target) }
            wait()
            pending = pending.compactMap { item in
                let result = frame(item.window)
                if result == nil { unreadable.insert(item.key) }
                if let result, attempt < maxTries, !settled(result, after: item.previous, target: item.target) {
                    return (item.key, item.window, item.target, result)
                }
                finish(item.key, result)
                return nil
            }
        }
        return unreadable
    }
}
