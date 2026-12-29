import AppKit
import SwiftUI
import ControllerCore
import ControllerPanelKit

@MainActor
final class Tray: NSObject, NSApplicationDelegate {
    typealias T = ControllerText
    let monitor: Monitor
    private var item: NSStatusItem?
    private var timer: Timer?
    private var quitting = false
    private var last = ""
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 344, height: 394),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)

    enum Mode { case standard, trial, menuTest, pilot }
    private let mode: Mode

    init(mode: Mode) {
        self.mode = mode
        monitor = Monitor(live: mode == .pilot)
        super.init()
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        monitor.onChange = { [weak self] in self?.update(force: true) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.yuukias.uuflow.controller").count <= 1
        else { exit(3) }
        let entry = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = entry
        entry.button?.target = self
        entry.button?.action = #selector(toggle)
        entry.button?.toolTip = T.title
        if let url = Bundle.main.url(forResource: "I1-host", withExtension: "svg"), let logo = NSImage(contentsOf: url) {
            logo.size = NSSize(width: 17, height: 17)
            logo.isTemplate = true
            entry.button?.image = logo
            entry.button?.imagePosition = .imageLeading
        }
        monitor.start()
        update(force: true)
        if mode == .menuTest {
            DispatchQueue.main.async { self.checkMenu() }
            return
        }
        if mode == .trial { showPanel() }
        guard !monitor.isolated else { return }
        let clock = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.quitting {
                    if self.monitor.finish() { NSApp.reply(toApplicationShouldTerminate: true) }
                    return
                }
                self?.monitor.refresh()
                self?.update()
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !monitor.finish() else { return .terminateNow }
        quitting = true
        panel.orderOut(nil)
        return .terminateLater
    }

    @objc private func toggle() {
        if panel.isVisible { panel.orderOut(nil); return }
        showPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if item != nil { showPanel() }
        return false
    }

    private func showPanel() {
        monitor.refresh()
        update()
        if let parent = item?.button?.window, let screen = parent.screen,
           parent.frame.intersects(screen.frame) {
            let bounds = screen.visibleFrame
            let x = min(bounds.maxX - panel.frame.width, max(bounds.minX, parent.frame.midX - panel.frame.width / 2))
            let top = min(bounds.maxY, max(bounds.minY + panel.frame.height, parent.frame.minY - 3))
            panel.setFrameTopLeftPoint(NSPoint(x: x, y: top))
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
    }

    // 在自己的应用内走真实菜单按钮的 target/action，不生成全局鼠标或键盘事件。
    private func checkMenu() -> Never {
        guard monitor.isolated, let button = item?.button, !panel.isVisible else { exit(4) }
        for visible in [true, false, true, false] {
            button.performClick(nil)
            guard panel.isVisible == visible else { exit(5) }
        }
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        guard panel.isVisible, let screen = panel.screen,
              screen.visibleFrame.contains(panel.frame), monitor.pilot.router.destination == .local,
              !monitor.pilot.router.ready, button.title == T.local else { exit(6) }
        panel.orderOut(nil)
        print("isolated status item: open, hide, reopen, hide, application reopen; local")
        exit(0)
    }

    private func update(force: Bool = false) {
        let router = monitor.pilot.router
        let text = monitor.message
        let key = "\(router.generation) \(monitor.sample) \(text ?? "")"
        guard force || key != last else { return }
        last = key
        item?.button?.title = monitor.sample ? T.trial : (router.destination == .local ? T.local : T.remote)
        let sample = monitor.sample
        panel.contentView = NSHostingView(rootView: VStack(spacing: 0) {
            ControllerPanel(router: router, device: self.monitor.isolated ? T.macDevice : (Host.current().localizedName ?? T.local),
                            display: nil, mapping: nil, reasonText: text, trial: sample, isolated: monitor.isolated,
                            needsRestart: monitor.needsRestart,
                            actionHandler: { [weak self] in
                                guard let self, self.panel.isVisible else { return }
                                self.monitor.action(router)
                            })
                .frame(width: 344, height: 350)
            Divider()
            HStack {
                if monitor.isolated {
                    Button(sample ? T.stop : T.start) { [weak self] in self?.monitor.toggleSample() }
                }
                Spacer()
                Button(T.quit) { NSApp.terminate(nil) }
            }.buttonStyle(.plain).foregroundStyle(.primary).padding(.horizontal, 16).frame(height: 43)
        }.frame(width: 344, height: 394).background(Color(nsColor: .controlBackgroundColor)))
    }

    func exercise(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        update(force: true)
        for name in ["idle", "local", "remote", "back", "exit"] {
            switch name {
            case "local", "exit": monitor.toggleSample()
            case "remote", "back": monitor.action(monitor.pilot.router)
            default: break
            }
            guard monitor.pilot.router.ready == !["idle","exit"].contains(name),
                  monitor.pilot.router.target == (monitor.sample ? T.sample : nil),
                  (monitor.pilot.router.destination == .remote) == (name == "remote"),
                  let view = panel.contentView else { throw CocoaError(.validationMissingMandatoryProperty) }
            for (mode, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")] {
                view.appearance = NSAppearance(named: mode)
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: directory.appendingPathComponent(name + suffix + ".png"))
            }
        }
        print("mac tray: 5 states, 2 appearances, isolated")
    }
}

let app = NSApplication.shared
let args = CommandLine.arguments
if args.count == 3, args[1] == "--self-test" {
    app.setActivationPolicy(.prohibited)
    try Tray(mode: .standard).exercise(URL(fileURLWithPath: args[2]))
    exit(0)
}
let mode: Tray.Mode
switch Array(args.dropFirst()) {
case ["--trial"]: mode = .trial
case ["--trial", "--self-test"]: mode = .menuTest
case ["--pilot"]: mode = .pilot
case let rest where rest.allSatisfy({ $0.hasPrefix("-psn_") }): mode = .standard
default: exit(2)
}
let tray = Tray(mode: mode)
if mode == .pilot && tray.monitor.isolated {
    FileHandle.standardError.write(Data((ControllerText.invalidProfile + "\n").utf8))
    exit(11)
}
app.setActivationPolicy(.accessory)
app.delegate = tray
app.run()
