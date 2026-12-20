import Foundation

/// 只记录宿主能观察到的里程碑。首帧与实际触点需要客户端同步录屏。
@MainActor
public enum WorkspaceClock {
    private static var start: TimeInterval?
    private static var seen = Set<String>()

    public static func begin() {
        start = ProcessInfo.processInfo.systemUptime
        seen = []
        mark("连接")
    }

    public static func mark(_ stage: String) {
        guard let start, seen.insert(stage).inserted else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        Log.info("工作区 \(stage) +\(Int(elapsed * 1000)) ms")
    }
}
