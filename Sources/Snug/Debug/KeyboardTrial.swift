import AppKit
import SnugCore
import SwiftUI

/// 只把合成的采集记录交给正式会话逻辑。时间随操作推进，不查询用户按键或远控进程。
@MainActor
@Observable
final class TrialConnection {
    private var capture = Remotes.TrialCapture()
    private var session = RemoteSession()
    private var generation = UUID()
    private(set) var secondary = false
    private(set) var windows = true
    private(set) var held = false
    private(set) var connected = false
    private(set) var reconnected = false
    private(set) var released = false

    enum Event { case connect, change, display, chord, end }

    func send(_ event: Event, to state: AppState) {
        if event == .chord {
            held.toggle()
            released = !held
            return
        }
        reconnected = event == .connect && capture.time > 0
        if event == .connect {
            guard !connected && !held else { return }
            released = false
            generation = UUID()
            secondary = true
            capture.connect()
        } else {
            guard connected else { return }
            switch event {
            case .display:
                secondary.toggle()
                capture.display(secondary)
            case .change:
                guard !held else { return }
                windows.toggle()
            case .end:
                capture.end(secondary: secondary)
                secondary = false
            default: return
            }
        }
        // 关闭副屏时模拟设备列表短时不可读，只剩采集可证明连接。
        var observation = capture.sample()
        let time = capture.time
        let now = Date(timeIntervalSince1970: time)
        let fresh = observation.present && (event != .display || secondary)
        observation.controllers = fresh ? [windows ? KeyboardTrial.device : "示例 Mac"] : []
        observation.controllersFresh = fresh
        observation.inputGeneration = generation
        observation.keyboardPlatform = fresh ? (windows ? .windows : .mac) : nil
        let remote = RemoteIdentity(logName: "Trial", displayName: "试用", bundleIDs: [],
                                    injector: InjectedEventSource(executableName: "trial"))
        var changes = session.update([RemoteReading(remote: remote, observation: observation)], now: now, uptime: time)
        if event == .end, let ended = session.endNow(uptime: time) { changes.append(ended) }
        state.keyboard.update(session, changes: changes, bindings: [])
        connected = session.isConnected
        state.connection = connected ? .connected : .idle
        state.controllers = session.controllers
        state.streamedDisplay = observation.streamedDisplay
    }
}

struct KeyboardTrialView: View {
    let state: AppState
    let intents: RenderStub
    let demo: TrialConnection
    let send: (TrialConnection.Event) -> Void

    var connectedHint: String? {
        // 即使副屏也在变化，先给出待完成的松键操作，避免把停止订阅当成交接完成。
        if demo.held && state.awaitingRelease {
            return state.keyboardLink == .manual
                ? "模拟组合键仍按住。请点「模拟松键」完成交接。"
                : "请点「模拟松键」完成换档。"
        }
        if !demo.secondary {
            return demo.held ? "副屏已关闭。主屏仍在传输，模拟组合键仍按住。" : "副屏已关闭，主屏仍在传输。"
        }
        if demo.held { return "模拟组合键已按住。现在可以关闭副屏或断开连接。" }
        return demo.reconnected ? "已重新连接，主屏和副屏都在传输。" : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(KeyboardTrial.trialNotice).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(demo.held ? "模拟松键" : "模拟按住组合键") { send(.chord) }
                    .disabled(!demo.held && (!demo.connected || state.keyboardLink != .automatic))
                if demo.connected {
                    Button(demo.secondary ? "关闭副屏" : "打开副屏") { send(.display) }
                    Button(demo.windows ? "换到 Mac" : "换到 Windows") { send(.change) }
                        .disabled(demo.held)
                    Spacer()
                    Button("断开连接") { send(.end) }
                } else {
                    Spacer()
                    Button("重新连接") { send(.connect) }.disabled(demo.held)
                }
            }
            Divider()
            if demo.connected {
                if let connectedHint { Text(connectedHint).font(.callout) }
                SessionSummary(state: state, intents: intents)
            } else {
                Text("已断开连接").font(.headline)
                if demo.held { Text("请点「模拟松键」，完成交接后才能重新连接。") }
                else if demo.released { Text("模拟组合键已松开，可以重新连接。") }
            }
            Divider()
            KeyboardPolicyRow(state: state, intents: intents)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(minWidth: 540, minHeight: 410)
    }
}

/// 试用窗口只创建本次会话视图和临时发布器，绝不构造远控、执行助手或桌面服务。
@MainActor
final class KeyboardTrial: NSObject, NSWindowDelegate {
    static let trialTitle = "UUFlow 键盘试用"
    static let device = "示例电脑"
    static let trialNotice = "所有操作只在本窗口模拟。无需按实体键，不会改变键位、屏幕或远程连接。"
    let state = AppState(simulatesKeyboard: true)
    let intents = RenderStub()
    private let demo = TrialConnection()
    private var applied = KeyboardMode.off
    private var pending: Task<Void, Never>?
    private var publisher: KeyboardPublisher
    private let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("state.json")
        publisher = KeyboardPublisher(url: url)
        super.init()
        state.keyboardLink = .manual
        state.keyboardService = .disconnected
        demo.send(.connect, to: state)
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
            let linked = state.keyboardLink == .automatic
            let target = linked ? state.keyboard.mode : .off
            // 模拟助手先撤 Windows 映射，再等待松键后关闭监听。改回 Windows 也得等。
            if applied == .windows && target != .windows { applied = .mac }
            if demo.held && applied != target {
                if pending == nil {
                    state.keyboardService = .releasing
                    pending = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(6)) } catch { return }
                        self?.state.keyboardService = .releaseUnknown
                    }
                }
                state.helperClosed = false
            } else {
                pending?.cancel()
                pending = nil
                applied = target
                state.keyboardService = linked ? .applied : .disconnected
                state.helperClosed = !linked || !state.keyboard.active
            }
            state.policy.observe(link: state.keyboardLink, service: state.keyboardService, permission: state.keyboardLink == .manual ? .enable(from: "off", since: 0) : .stop(since: 1))
        } catch {
            pending?.cancel()
            pending = nil
            state.helperClosed = false
            state.keyboardService = .unavailable
        }
    }

    func windowWillClose(_ notification: Notification) { NSApp.stop(nil) }

    static func run(check: Bool) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(check ? .prohibited : .accessory)
        if check { app.finishLaunching() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer {
                do { try FileManager.default.removeItem(at: directory) }
                catch { Log.error("试用目录未清理") }
            }
            let trial = KeyboardTrial(directory: directory)
            let host = NSHostingView(rootView: KeyboardTrialView(state: trial.state, intents: trial.intents, demo: trial.demo) { event in
                trial.demo.send(event, to: trial.state)
                trial.update()
            })
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.contentMinSize = CGSize(width: 540, height: 410)
            window.title = trialTitle
            window.isReleasedWhenClosed = false
            window.delegate = trial
            window.contentView = host
            if check {
                guard trial.state.selectionHint == "先点「启用自动接管」启动模拟助手，仅在本窗口有效。" else { return 5 }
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
                let initialID = trial.publisher.requestID
                func click(_ label: String) -> Bool { WorkspaceTrial.press(label, in: host) }
                guard click("模拟按住组合键"), click("关闭副屏"),
                      trial.state.keyboard.active, trial.state.keyboard.mode == .windows,
                      trial.publisher.requestID == initialID, trial.state.keyboardService == .applied,
                      click("断开连接"), !trial.state.keyboard.active,
                      trial.state.keyboardService == .releasing, trial.publisher.requestID != initialID,
                      click("模拟松键"), trial.state.keyboardService == .applied,
                      click("重新连接"), trial.state.keyboard.mode == .windows else { return 8 }
                trial.intents.selectKeyboard(.windows)
                guard click("换到 Mac"), trial.state.keyboard.selection == nil,
                      trial.state.keyboard.mode == .mac, click("换到 Windows"),
                      trial.state.keyboard.mode == .windows, click("关闭副屏"), click("打开副屏"),
                      trial.state.keyboardService == .applied else { return 9 }
                print("trial: partial stop kept request, disconnect waited, release, reconnect and handover passed")
                guard click("模拟按住组合键") else { return 10 }
                trial.intents.selectKeyboard(.off)
                guard trial.state.keyboardService == .releasing,
                      host.rootView.connectedHint == "请点「模拟松键」完成换档。" else { return 11 }
                trial.intents.selectKeyboard(.windows)
                guard trial.state.keyboardService == .releasing, click("模拟松键"),
                      trial.state.keyboardService == .applied else { return 12 }
                trial.state.keyboard.suspend()
                trial.intents.selectKeyboard(.windows)
                host.layoutSubtreeIfNeeded()
                guard !trial.state.keyboard.active, trial.state.keyboard.selection == nil,
                      trial.state.keyboardPlan == KeyboardText.paused, trial.state.selectionHint == KeyboardText.pauseHint else { return 2 }
                trial.state.keyboardService = .releasing
                guard trial.state.selectionHint == "点「模拟松键」完成交接，无需操作实体键盘。" else { return 7 }
                trial.state.keyboard.observe(active: true, names: [], bindings: [])
                trial.intents.selectKeyboard(.mac)
                guard trial.state.keyboard.selection == .mac else { return 3 }
                trial.state.keyboard.observe(active: true, names: [device], platform: .windows, bindings: [])
                trial.state.keyboard.observe(active: true, names: ["另一台电脑"], platform: .windows, bindings: [])
                guard trial.state.keyboard.selection == nil, trial.state.keyboard.mode == .windows else { return 4 }
                guard click("模拟按住组合键"), click(KeyboardText.stop),
                      trial.state.keyboardService == .releasing, trial.state.policy.action == nil else { return 13 }
                let stopHint = "模拟组合键仍按住。请点「模拟松键」完成交接。"
                guard host.rootView.connectedHint == stopHint else {
                    print("trial: unexpected stop hint", host.rootView.connectedHint ?? "nil")
                    return 15
                }
                let limit = Date().addingTimeInterval(8)
                while trial.state.keyboardService == .releasing, Date() < limit {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                }
                guard trial.state.keyboardService == .releaseUnknown, !trial.state.helperClosed,
                      trial.state.keyboardResult == "模拟松键未确认", host.rootView.connectedHint == stopHint,
                      click("关闭副屏"), host.rootView.connectedHint == stopHint,
                      click("模拟松键"), trial.state.helperClosed, trial.state.keyboardService == .disconnected,
                      host.rootView.connectedHint == "副屏已关闭，主屏仍在传输。",
                      click(KeyboardText.enable), click(KeyboardText.stop), trial.state.helperClosed else { return 14 }
                print("trial: stop while held, 6s unconfirmed, release, conditional re-enable passed")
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
