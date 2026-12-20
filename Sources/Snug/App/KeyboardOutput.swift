import Foundation
import SnugCore

/// 不启动助手，不改键盘配置。只写自己的状态，读取唯一执行端的回报。
struct KeyboardOutput {
    private var publisher: KeyboardPublisher
    private let report: URL
    private let helper: URL
    private var writeFailed = false

    init(paths: SnugPaths) {
        publisher = KeyboardPublisher(url: paths.dataDirectory.appendingPathComponent("uu-keyboard-state.json"))
        report = paths.dataDirectory.deletingLastPathComponent().appendingPathComponent("UU Keyboard Auto/status.json")
        helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/lib/uu-keyboard/auto.py")
    }

    mutating func update(_ keyboard: SessionKeyboard, now: Date) -> KeyboardService {
        do {
            try publisher.publish(keyboard, now: now)
            writeFailed = false
        } catch {
            if !writeFailed { Log.error("键盘状态写入失败，下次采样重试：\(error)") }
            writeFailed = true
            return .unavailable
        }
        guard FileManager.default.fileExists(atPath: helper.path) else { return .missing }
        do {
            let data = try Data(contentsOf: report)
            return KeyboardService.read(data, installed: true, mode: keyboard.mode, changedAt: publisher.changedAt, now: now)
        } catch {
            return .unavailable
        }
    }
}
