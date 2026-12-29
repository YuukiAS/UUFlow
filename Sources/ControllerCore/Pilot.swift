import Foundation
import CoreFoundation
import Dispatch

/// 接收入口先拒绝无效配对和第二个主程序，再触及实际工作区。
public struct PilotReceiverConfig: Sendable {
    public let pair: PilotPair
    public let name: String
    public let allowInput: Bool

    public init?(_ environment: [String: String], otherInstance: Bool) {
        guard !otherInstance, let name = environment["UUFLOW_RECEIVE_FROM"],
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 200, name.rangeOfCharacter(from: .controlCharacters) == nil,
              let pair = PilotPair(environment["UUFLOW_PILOT"] ?? ""),
              ["0", "1"].contains(environment["UUFLOW_RECEIVE_INPUT"] ?? "0") else { return nil }
        self.name = name
        self.pair = pair
        allowInput = environment["UUFLOW_RECEIVE_INPUT"] == "1"
    }
}

/// 仅用于前台限次试验。设备 ID 和用户确认过的操控窗口必须同时匹配。
public struct PilotProfile: Decodable, Sendable {
    public let deviceId: String
    public let window: String
    public let controlling: Bool
    public let label: String
    public let executable: String?
    public let focusClass: String?

    public static func load() -> Self? {
        guard let file = ProcessInfo.processInfo.environment["UUFLOW_CONTROLLER_PROFILE"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: file)), data.count <= 8192,
              let profile = try? JSONDecoder().decode(Self.self, from: data),
              profile.controlling, [profile.deviceId, profile.window, profile.label].allSatisfy({
                  !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 200 &&
                      $0.rangeOfCharacter(from: .controlCharacters) == nil
              }) else { return nil }
        return profile
    }
}

public struct Pilot: Sendable {
    public var router: ShortcutRouter
    private var proof: UInt64?
    public private(set) var connectedOnce = false
    public private(set) var sessionEnded = false
    private var drainStarted: UInt64?
    private var tailRepeats: UInt64 = 0
    public private(set) var count = 0
    public var exhausted: Bool { count >= 4 }
    public static var now: UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    public init(platform: ShortcutRouter.Platform) {
        router = ShortcutRouter(platform: platform)
        router.reset(.untrusted)
    }

    /// 终态不再投递，只等待已截获的键松开。漏收松键时用物理状态兜底。
    public mutating func canStopListening(at now: UInt64, held: @autoclosure () -> Bool) -> Bool {
        guard router.draining else { return true }
        guard let start = drainStarted, tailRepeats == router.tailRepeats else {
            tailRepeats = router.tailRepeats
            drainStarted = now
            return false
        }
        return now >= start && now - start >= 5000 && !held()
    }

    public enum Connection: Sendable { case connected, unknown, disconnected }

    public static func connection(_ data: Data, target: String) -> Connection {
        guard !target.isEmpty, data.count <= 262144,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["data"] as? [String: Any],
              let rows = result["connections"] as? [[String: Any]] else { return .unknown }
        // Foundation 的 NSNumber 会把 1 当成 true、false 当成 0。只认原始 JSON 类型。
        if let flag = object["success"] {
            guard let n = flag as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID(), n.boolValue else { return .unknown }
        }
        if let code = object["code"] {
            guard let n = code as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n == 0 else { return .unknown }
        }
        if rows.isEmpty { return .disconnected }
        guard rows.count == 1, let id = rows[0]["deviceId"] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              id.count <= 200, id.rangeOfCharacter(from: .controlCharacters) == nil,
              let state = rows[0]["connectionState"] as? String else { return .unknown }
        switch state {
        case "connected": return id == target ? .connected : .disconnected
        case "offline", "disconnected", "ended": return .disconnected
        default: return .unknown
        }
    }

    public static func matches(_ data: Data, target: String) -> Bool {
        connection(data, target: target) == .connected
    }

    /// 不完整的读取只回本机。首次确认之后，明确断开或更换目标必须在两端重新配对。
    public mutating func reject(_ evidence: Connection) {
        if connectedOnce && evidence == .disconnected { return endConnection() }
        invalidate(sessionEnded ? .ended : .untrusted)
    }

    public mutating func endConnection() {
        sessionEnded = true
        invalidate(.ended)
    }

    public mutating func observe(_ target: String, at now: UInt64, measured: UInt64? = nil, held: Set<ShortcutRouter.Key> = []) {
        guard !exhausted, !sessionEnded else { return }
        check(focused: true, at: now)
        if router.target != target { router.confirm(target, held: held) }
        proof = measured ?? now
        check(focused: true, at: now)
        if router.ready { connectedOnce = true }
    }

    public mutating func check(focused: Bool, at now: UInt64) {
        guard router.ready else { return }
        guard focused, let proof, proof <= now, now - proof < 1500 else {
            invalidate(focused ? .untrusted : .lostFocus)
            return
        }
    }

    public mutating func invalidate(_ why: ShortcutRouter.Reason) {
        proof = nil
        if router.ready || router.reason != why { router.reset(why) }
    }

    public func frameDeadline(at now: UInt64, until: UInt64) -> UInt64? {
        guard now < until, router.ready, let proof, proof <= now, now - proof < 1500 else { return nil }
        return min(until, now + min(400, 1500 - (now - proof)))
    }

    // 内部编号由 PilotPair 编成一帧。槽位只前进，不重发。
    public mutating func consume(_ request: ShortcutRouter.Request, focused: Bool, at now: UInt64) -> Int? {
        check(focused: focused, at: now)
        guard !exhausted, router.acceptOnce(request) else { return nil }
        let code = 13 + ShortcutRouter.Intent.allCases.count * count + request.intent.rawValue
        count += 1
        if exhausted { invalidate(.ended) }
        return code
    }

    public struct Inbox: Sendable {
        public private(set) var count = 0
        public init() {}
        public mutating func receive(_ code: Int, trusted: Bool) -> ShortcutRouter.Intent? {
            let width = ShortcutRouter.Intent.allCases.count
            guard trusted, count < 4, code >= 13, (code - 13) / width == count else { return nil }
            count += 1
            return ShortcutRouter.Intent(rawValue: (code - 13) % width)
        }
    }
}

/// 前台检查和事件回调不能等 CLI。过期、超时及跨焦点的查询均不再采纳。
public final class StatusProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var result: (UInt64, UInt64, Pilot.Connection)?
    private var identity: (URL, String)?
    private var last: UInt64?
    private var epoch: UInt64 = 0
    public init() {}

    public func cancel() {
        lock.lock()
        defer { lock.unlock() }
        // 失焦前的可用回报不能跨焦点复用。明确断开的回报仍能关闭旧轮。
        epoch &+= 1
        if result?.2 != .disconnected { result = nil }
    }

    public func poll(cli: URL, id: String) -> (connection: Pilot.Connection, measured: UInt64)? {
        lock.lock()
        defer { lock.unlock() }
        let now = Pilot.now
        if identity?.0 != cli || identity?.1 != id {
            identity = (cli, id)
            epoch &+= 1
            result = nil
            last = nil
        }
        let answer = result
        result = nil
        if !running, answer == nil, last == nil || now - (last ?? now) >= 500 {
            running = true
            last = now
            let requested = epoch
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let evidence = Self.query(cli, id: id)
                lock.lock()
                if epoch == requested || (evidence == .disconnected && identity?.0 == cli && identity?.1 == id) {
                    result = (requested, now, evidence)
                }
                running = false
                lock.unlock()
            }
        }
        guard let answer, answer.0 == epoch || answer.2 == .disconnected else { return nil }
        // 时限只约束放行。界面线程阻塞不得让已断开的配对复活。
        if answer.2 == .connected && (now < answer.1 || now - answer.1 > 900) { return (.unknown, answer.1) }
        return (answer.2, answer.1)
    }

    private static func query(_ cli: URL, id: String) -> Pilot.Connection {
        let job = Process()
        job.executableURL = cli
        job.arguments = ["device", "status", "--json"]
        let pipe = Pipe()
        job.standardOutput = pipe
        job.standardError = FileHandle.nullDevice
        job.standardInput = FileHandle.nullDevice
        do {
            try job.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(800)) {
                if job.isRunning { job.terminate() }
            }
            let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
            job.waitUntilExit()
            return job.terminationStatus == 0 ? Pilot.connection(data, target: id) : .unknown
        } catch {
            if job.isRunning { job.terminate() }
            return .unknown
        }
    }
}
