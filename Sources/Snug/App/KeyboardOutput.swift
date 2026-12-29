import Foundation
import SnugCore

/// 日常只写自己的状态。切换订阅时由原 CLI 选档，只有常驻助手能执行。
struct KeyboardOutput {
    private var publisher: KeyboardPublisher
    private let report: URL
    private let helper: URL
    private var revoked = false
    private(set) var link = KeyboardLink.unknown
    private(set) var permission: KeyboardPolicy.Action?
    private(set) var closed = false
    private(set) var writeFailed = false

    init(paths: SnugPaths) {
        publisher = KeyboardPublisher(url: paths.dataDirectory.appendingPathComponent("uu-keyboard-state-v2.json"))
        report = paths.dataDirectory.deletingLastPathComponent().appendingPathComponent("UU Keyboard Auto/status.json")
        helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/lib/uu-keyboard/auto.py")
    }

    func expired(at now: Date) -> Bool { revoked || publisher.expired(at: now) }

    mutating func update(_ keyboard: SessionKeyboard, now: Date) -> KeyboardService {
        // 即使自己的请求写不出去，也要保留独立的停用入口。
        let installed = FileManager.default.fileExists(atPath: helper.path)
        let data = installed ? try? Data(contentsOf: report) : nil
        link = data.map { KeyboardLink.read($0, now: now) } ?? .unknown
        permission = data.flatMap { KeyboardLink.action($0, now: now) }
        closed = data.map { KeyboardLink.idleClosed($0, now: now) } ?? false
        do {
            try publisher.publish(keyboard, now: now)
            revoked = publisher.revoked(by: data, now: now)
            writeFailed = false
        } catch {
            if !writeFailed { Log.error("键盘状态写入失败，下次采样重试：\(error)") }
            writeFailed = true
            return .unavailable
        }
        guard installed else { return .missing }
        return KeyboardService.read(data, installed: true, mode: keyboard.mode, changedAt: publisher.changedAt,
                                    now: now, requestID: publisher.requestID)
    }

    /// 固定程序和参数，不通过 shell。CLI 自己核对同一次选择的执行回报。
    static func select(_ action: KeyboardPolicy.Action) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let job = Process()
            job.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uu-keyboard")
            job.arguments = action.arguments
            job.standardInput = FileHandle.nullDevice
            job.standardOutput = FileHandle.nullDevice
            job.standardError = FileHandle.nullDevice
            do {
                try job.run()
                let deadline = ContinuousClock.now.advanced(by: .seconds(20))
                while job.isRunning {
                    if ContinuousClock.now >= deadline { job.terminate(); return false }
                    try await Task.sleep(for: .milliseconds(100))
                }
                return job.terminationReason == .exit && job.terminationStatus == 0
            } catch {
                Log.error("键盘助手选择失败")
                return false
            }
        }.value
    }
}
