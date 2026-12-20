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
    private var last = ""
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 344, height: 350),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)

    init(test: Bool) {
        monitor = Monitor(test: test)
        super.init()
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        monitor.onChange = { [weak self] in self?.update(force: true) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.yuukias.uuflow.controller").count <= 1
        else { NSApp.terminate(nil); return }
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
        let clock = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.monitor.refresh()
                self?.update()
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    @objc private func toggle() {
        if panel.isVisible { panel.orderOut(nil); return }
        guard let button = item?.button, let parent = button.window, let screen = parent.screen else { return }
        let x = min(screen.visibleFrame.maxX - panel.frame.width, max(screen.visibleFrame.minX, parent.frame.midX - 172))
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: parent.frame.minY - 3))
        panel.orderFrontRegardless()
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
                            display: nil, mapping: nil, reasonText: text, trial: sample,
                            actionHandler: { [weak self] in self?.monitor.action(router) })
                .frame(width: 344, height: 306)
            Divider()
            HStack {
                if monitor.isolated {
                    Button(sample ? T.stop : T.start) { [weak self] in self?.monitor.toggleSample() }
                }
                Spacer()
                Button(T.quit) { NSApp.terminate(nil) }
            }.buttonStyle(.plain).foregroundStyle(.primary).padding(.horizontal, 16).frame(height: 43)
        }.frame(width: 344, height: 350).background(Color(nsColor: .controlBackgroundColor)))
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
    try Tray(test: true).exercise(URL(fileURLWithPath: args[2]))
    exit(0)
}
guard args.dropFirst().allSatisfy({ $0.hasPrefix("-psn_") }) else { exit(2) }
let tray = Tray(test: false)
app.setActivationPolicy(.accessory)
app.delegate = tray
app.run()
