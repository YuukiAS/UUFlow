// UU远程 的适配器：每拍合成一份观测：覆盖窗口（同步查）、控制端表格（后台读）、推流（日志子进程）
import AppKit
import RemoteUU
import SnugCore
import SnugSystem

@MainActor
package final class UURemoteAdapter: RemoteAdapter {
    package static let identity = UURemote.identity
    private let controllers = ControllerReader()
    private let captureLog = CaptureLogWatcher()
    private var interfaceRecovery = ControllerInterfaceRecovery()
    private var continuity = CaptureContinuity()
    private var power = DisplayAssertionReader()
    private var server: UUID?
    private var lastHeldSample: Date?
    private var previousSample: (Date, TimeInterval)?
    private var suspended: Set<String> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    package var suspendInput: (@MainActor () -> Void)?

    package init() {}

    package func start() {
        UURemoteApp.start()
        captureLog.start()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, "sleep", NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification)
        observe(workspace, "console", NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        observe(DistributedNotificationCenter.default(), "lock", .init("com.apple.screenIsLocked"), .init("com.apple.screenIsUnlocked"))
        if let info = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if info["CGSSessionScreenIsLocked"] as? Bool == true { suspended.insert("lock") }
            if info[kCGSessionOnConsoleKey as String] as? Bool == false { suspended.insert("console") }
        }
    }
    package func stop() {
        captureLog.stop()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }

    private func observe(_ center: NotificationCenter, _ reason: String, _ off: Notification.Name, _ on: Notification.Name) {
        for (name, closing) in [(off, true), (on, false)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if closing { self.suspended.insert(reason) } else { self.suspended.remove(reason) }
                    self.resetInput()
                    self.suspendInput?()
                }
            }
            observers.append((center, token))
        }
    }

    private func resetInput() {
        controllers.reset()
        power = DisplayAssertionReader()
        continuity.interrupt()
    }

    package func sample(wallClock: Date) -> RemoteObservation {
        let capture = captureLog.sample(at: wallClock)
        let now = ProcessInfo.processInfo.systemUptime
        let expired = previousSample.map {
            !(0..<20).contains(now - $0.1) || !(0..<20).contains(wallClock.timeIntervalSince($0.0))
        } ?? false
        previousSample = (wallClock, now)
        if server != captureLog.serverGeneration {
            server = captureLog.serverGeneration
            resetInput()
            continuity = CaptureContinuity()
            lastHeldSample = nil
        } else if expired { resetInput() }
        let pid = captureLog.serverPID
        let assertion = pid.map { power.poll(pid: $0, now: now) } ?? .unknown
        let overlay = UURemoteApp.overlayVisible()
        let available = suspended.isEmpty && pid != nil
        var reading = available ? controllers.poll() : ControllerReader.Snapshot()
        let previous = continuity.generation
        let live = overlay || (reading.fresh && (reading.localCard || !reading.table.names.isEmpty))
        let wasRetired = continuity.retired
        let active = continuity.sample(capture: capture.active, live: live, power: assertion, now: now, measuredAt: power.sampled)
        if continuity.generation != previous {
            controllers.reset()
            // 上一次实读和发现换代之间，新会话的开流日志可能已经到达。
            if !wasRetired {
                captureLog.retire(before: continuity.timedOut ? wallClock : lastHeldSample ?? wallClock)
            }
        }
        if !continuity.retired, case .held = assertion { lastHeldSample = power.lastHeldSample }
        let blocked = continuity.retired || continuity.generation != previous
        if blocked { reading = ControllerReader.Snapshot() }
        let table = reading.table
        if available, AX.isTrusted,
           interfaceRecovery.shouldOpen(present: overlay || active, controllers: table, now: wallClock) {
            UURemoteApp.openInterfaceInBackground()
        }
        var signals = UUSignals(overlayVisible: overlay && !blocked, controllers: reading.fresh ? table : .unreadable, captureActive: active)
        signals.localCard = reading.fresh && reading.localCard
        var observation = signals.observation(streamedDisplay: active && previous == continuity.generation ? capture.display : nil)
        observation.inputSuspended = !available || blocked
        observation.inputGeneration = continuity.generation
        observation.inputPID = pid
        observation.inputProcessStart = captureLog.serverStart
        observation.keyboardPlatform = reading.platform
        observation.controllersFresh = reading.fresh
        observation.controllerReadStart = reading.started
        return observation
    }
}
