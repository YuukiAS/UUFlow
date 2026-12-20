import Foundation

/// 只记录宿主能观察到的里程碑。首帧与实际触点需要客户端同步录屏。
@MainActor
public enum WorkspaceClock {
    private static var lastController: String?
    private static var start: TimeInterval?
    private static var seen = Set<String>()

    static var origin: TimeInterval? { start }

    public static func observe(_ transitions: [SessionTransition], controllers: [String],
                               now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        for transition in transitions {
            switch transition {
            case .began, .resumed:
                begin(now)
            case .ended:
                start = nil
                lastController = nil
            default: break
            }
        }
        // 晚到的名称与短暂空读都属于原会话，只在确知换手时重新计时。
        guard start != nil, controllers.count == 1, let name = controllers.first else { return }
        if let lastController, lastController != name { begin(now) }
        lastController = name
        mark("取得控制端", now: now)
    }

    private static func begin(_ now: TimeInterval) {
        lastController = nil
        start = now
        seen = []
        mark("连接", now: now)
    }

    public static func mark(_ stage: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let start, seen.insert(stage).inserted else { return }
        let elapsed = now - start
        Log.info("工作区 \(stage) +\(Int(elapsed * 1000)) ms")
    }
}
