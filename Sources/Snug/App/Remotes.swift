// 唯一登记远控的地方：会话、手势翻译、资源库的排除名单、诊断命令都从这里取。
// 接一家新的远控：在 Sources/Remotes 下建它的两个目标，在这里加一行，再给契约测试加一个驱动（见 docs/remotes/README.md）
import Foundation
import RemoteUU
import RemoteUUSystem
import SnugCore

@MainActor
enum Remotes {
    @MainActor
    struct Entry {
        let adapter: any RemoteAdapter.Type
        /// --dump-remote：打印读到的原始信号，返回退出码
        let dump: @MainActor () -> Int32
        /// --check-remote：兼容自检，返回退出码
        let check: @MainActor (_ hours: Int) -> Int32

        var identity: RemoteIdentity { adapter.identity }
        /// 命令行里的名字：日志名的小写
        var name: String { identity.logName.lowercased() }
    }

    /// 登记顺序就是归属顺序：两家同时报在场时归前面那家
    static let all: [Entry] = [
        Entry(adapter: UURemoteAdapter.self, dump: UUDump.run, check: UUCheckRun.run(hours:)),
    ]

    static var displayRules: [RemoteDisplayRule] { all.compactMap(\.identity.displayRule) }

    static var names: [String] { all.map(\.name) }

    static func dump(_ name: String) -> Int32 {
        entry(name)?.dump() ?? 2
    }

    static func check(_ name: String, hours: Int) -> Int32 {
        entry(name)?.check(hours) ?? 2
    }

    private static func entry(_ name: String) -> Entry? {
        if let entry = all.first(where: { $0.name == name.lowercased() }) { return entry }
        FileHandle.standardError.write(Data("没有登记叫「\(name)」的远控（可选：\(names.joined(separator: " / "))）\n".utf8))
        return nil
    }
}

extension Remotes {
    /// 试用窗口使用两路合成采集，不启动真实适配器。只把中性观测交给试用界面。
    struct TrialCapture {
        private var state = CaptureSessionState()
        private(set) var time: TimeInterval = 0

        mutating func connect() {
            state = CaptureSessionState()
            record(.displayDescribed(101))
            record(.captureStarted, 1)
            display(true)
        }

        mutating func display(_ on: Bool) {
            if on { record(.displayDescribed(102)) }
            record(on ? .captureStarted : .captureStopped, 2)
        }

        mutating func end(secondary: Bool) {
            if secondary { display(false) }
            record(.captureStopped, 1)
        }

        private mutating func record(_ event: CaptureLogEvent, _ stream: UInt64? = nil) {
            time += 0.1
            state.apply(CaptureLogRecord(date: Date(timeIntervalSince1970: time), event: event, stream: stream))
        }

        mutating func sample() -> RemoteObservation {
            time += CaptureSessionState.restartGrace + ConnectionTracker.disconnectDebounce + 1
            let now = Date(timeIntervalSince1970: time)
            return RemoteObservation(present: state.isActive(at: now), controllers: [],
                                     streamedDisplay: state.streamingDisplay(at: now), evidence: "trial")
        }
    }
}
