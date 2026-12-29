import AppKit
import SnugCore
import SwiftUI

/// 试用窗口只创建本次会话视图和临时发布器，绝不构造远控、执行助手或桌面服务。
@MainActor
final class KeyboardTrial: NSObject, NSWindowDelegate {
    static let trialTitle = "UUFlow 键盘试用"
    static let device = "示例电脑"
    static let trialNotice = "这里使用示例设备和模拟助手。切换选项不会改变这台 Mac 的键位。"
    let state = AppState()
    let intents = RenderStub()
    private var publisher: KeyboardPublisher
    private let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("state.json")
        publisher = KeyboardPublisher(url: url)
        super.init()
        state.keyboardLink = .manual
        state.keyboardService = .disconnected
        state.connection = .connected
        state.keyboard.observe(active: true, names: [Self.device], platform: .windows, bindings: [])
        state.policy.observe(link: .manual, service: .disconnected, permission: .enable(from: "off", since: 0))
        intents.onLink = { [weak self] action in
            guard let self, action == state.policy.action else { return }
            let value = action.enabling
            state.keyboardLink = value ? .automatic : .manual
            state.helperClosed = !value
            update()
        }
        intents.onSelect = { [weak self] mode in
            self?.state.keyboard.select(mode)
            self?.update()
        }
    }

    private func update() {
        do {
            try publisher.publish(state.keyboard, now: Date())
            state.keyboardService = state.keyboardLink == .automatic ? .applied : .disconnected
            state.policy.observe(link: state.keyboardLink, service: state.keyboardService, permission: state.keyboardLink == .manual ? .enable(from: "off", since: 0) : .stop(since: 1))
        } catch {
            state.keyboardService = .unavailable
        }
    }

    func windowWillClose(_ notification: Notification) { NSApp.stop(nil) }

    static func run(check: Bool) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(check ? .prohibited : .accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer {
                do { try FileManager.default.removeItem(at: directory) }
                catch { Log.error("试用目录未清理") }
            }
            let trial = KeyboardTrial(directory: directory)
            let host = NSHostingView(rootView: Form {
                Text(trialNotice)
                SessionSummary(state: trial.state, intents: trial.intents)
                KeyboardPolicyRow(state: trial.state, intents: trial.intents)
            }.formStyle(.grouped))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = trialTitle
            window.isReleasedWhenClosed = false
            window.delegate = trial
            window.contentView = host
            if check {
                guard trial.state.selectionHint == KeyboardText.planOnly else { return 5 }
                trial.state.keyboardService = .unavailable
                guard trial.state.selectionHint == KeyboardText.pendingPlan else { return 6 }
                trial.intents.setKeyboardLink(.enable(from: "off", since: 0))
                for mode: KeyboardMode? in [.windows, .mac, .off, nil] {
                    trial.intents.selectKeyboard(mode)
                    host.layoutSubtreeIfNeeded()
                    let record = try JSONSerialization.jsonObject(with: Data(contentsOf: trial.url)) as? [String: Any]
                    guard trial.state.keyboard.selection == mode, trial.state.keyboardService == .applied,
                          record?["effective_mode"] as? String == (mode ?? .windows).rawValue else { return 1 }
                }
                trial.state.keyboard.suspend()
                trial.intents.selectKeyboard(.windows)
                host.layoutSubtreeIfNeeded()
                guard !trial.state.keyboard.active, trial.state.keyboard.selection == nil,
                      trial.state.keyboardPlan == KeyboardText.paused, trial.state.selectionHint == KeyboardText.pauseHint else { return 2 }
                trial.state.keyboardService = .releasing
                guard trial.state.selectionHint == KeyboardText.releaseHint else { return 7 }
                trial.state.keyboard.observe(active: true, names: [], bindings: [])
                trial.intents.selectKeyboard(.mac)
                guard trial.state.keyboard.selection == .mac else { return 3 }
                trial.state.keyboard.observe(active: true, names: [device], platform: .windows, bindings: [])
                trial.state.keyboard.observe(active: true, names: ["另一台电脑"], platform: .windows, bindings: [])
                guard trial.state.keyboard.selection == nil, trial.state.keyboard.mode == .windows else { return 4 }
                trial.intents.setKeyboardLink(.stop(since: 1))
                guard trial.state.helperClosed, trial.state.keyboardService == .disconnected else { return 1 }
                print("trial: isolated window, 4 selections, pause, manual resume, handover, enable/disable passed")
            } else {
                window.center()
                window.makeKeyAndOrderFront(nil)
                app.activate()
                withExtendedLifetime(trial) { app.run() }
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            return 1
        }
    }
}
