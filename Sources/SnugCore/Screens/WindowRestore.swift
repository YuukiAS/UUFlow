import CoreGraphics

package enum WindowRestore {
    package static let maxTries = 10

    /// 连续两次读到同一个尺寸且位置正确时，接受应用自身的尺寸下限。
    package static func settled(_ now: CGRect, after previous: CGRect?, target: CGRect) -> Bool {
        if now.matches(target) { return true }
        guard let previous, now.matches(previous) else { return false }
        return abs(now.minX - target.minX) < 2 && abs(now.minY - target.minY) < 2
    }

    /// 加撤屏时逐窗串行写入，但让同一轮的所有窗口共同等待系统布局。
    /// 句柄只保留到本批结束。夹紧、失效或已就位的窗口不再参加下一轮。
    package static func run<Window>(
        _ snapshot: [WindowKey: CGRect], except: Set<WindowKey>,
        find: (WindowKey) -> Window?, frame: (Window) -> CGRect?,
        apply: (Window, CGRect) -> Void, wait: () -> Void,
        finish: (WindowKey, CGRect?) -> Void
    ) {
        var pending: [(key: WindowKey, window: Window, target: CGRect, previous: CGRect?)] = []
        for (key, target) in snapshot where !except.contains(key) {
            guard let window = find(key), let start = frame(window), !start.matches(target) else { continue }
            pending.append((key, window, target, nil))
        }
        for attempt in 1...maxTries {
            guard !pending.isEmpty else { return }
            for item in pending { apply(item.window, item.target) }
            wait()
            pending = pending.compactMap { item in
                let result = frame(item.window)
                if let result, attempt < maxTries, !settled(result, after: item.previous, target: item.target) {
                    return (item.key, item.window, item.target, result)
                }
                finish(item.key, result)
                return nil
            }
        }
    }
}
